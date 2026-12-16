%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_https_fixture_SUITE).

-moduledoc "Qualify the local Cowboy fixture and pinned Gun dependency before running SDK tests.".

-export([
    all/0, concurrent_streams/1, coordinator_down/1, registration_cancel/1, long_connect_budget/1
]).

-doc "Run the HTTP/2 fixture qualification without Anthropic requests.".
-spec all() ->
    [concurrent_streams | coordinator_down | registration_cancel | long_connect_budget, ...].
all() -> [concurrent_streams, coordinator_down, registration_cancel, long_connect_budget].

-doc "Retiring a worker while Gun registration is unacknowledged stops both processes before I/O.".
-spec registration_cancel(list()) -> ok.
registration_cancel(_) ->
    {ok, _} = application:ensure_all_started(gun),
    {ok, Listener} = gen_tcp:listen(0, [binary, {active, false}, {ip, {127, 0, 0, 1}}]),
    try
        {ok, {_, Port}} = inet:sockname(Listener),
        Ref = make_ref(),
        {ok, Worker} = anthropic_connection_worker:start_link(#{
            coordinator_pid => self(),
            attempt_ref => Ref,
            lease_ref => Ref,
            url => iolist_to_binary(["http://127.0.0.1:", integer_to_list(Port)]),
            connect_ms => 7000,
            protocols => [http],
            tls_opts => []
        }),
        WorkerMonitor = monitor(process, Worker),
        receive
            {'$gen_call', _, {connection_started, Ref, Ref, Worker, Gun}} ->
                GunMonitor = monitor(process, Gun),
                Worker ! stop,
                await_down(WorkerMonitor, Worker),
                await_down(GunMonitor, Gun),
                {error, timeout} = gen_tcp:accept(Listener, 0),
                ok
        after 2000 -> error(no_registration)
        end
    after
        gen_tcp:close(Listener)
    end.

-doc "Observe two held requests on one HTTP/2 connection and complete them independently.".
-spec concurrent_streams(list()) -> ok.
concurrent_streams(_) ->
    {ok, _} = application:ensure_all_started(cowboy),
    {ok, _} = application:ensure_all_started(gun),
    #{url := Url, cacerts := CA} = Fixture = anthropic_https_fixture:start(#{observer => self()}),
    try
        Attempt = make_ref(),
        Lease = make_ref(),
        {ok, Worker} = anthropic_connection_worker:start_link(#{
            coordinator_pid => self(),
            attempt_ref => Attempt,
            lease_ref => Lease,
            url => Url,
            connect_ms => 5000,
            protocols => [http2, http],
            tls_opts => [{verify, verify_peer}, {cacerts, CA}]
        }),
        Monitor = monitor(process, Worker),
        try
            Connection = ready(Worker, Attempt, Lease),
            First = gun:get(Connection, <<"/v1/hold?a=first">>),
            Second = gun:get(Connection, <<"/v1/hold?a=second">>),
            {Handler1, Server} = observed(<<"a=first">>),
            {Handler2, Server} = observed(<<"a=second">>),
            true = Handler1 =/= Handler2,
            Handler2 ! release,
            {response, nofin, 200, _} = gun:await(Connection, Second, 5000),
            {ok, <<"released">>} = gun:await_body(Connection, Second, 5000),
            Handler1 ! release,
            {response, nofin, 200, _} = gun:await(Connection, First, 5000),
            {ok, <<"released">>} = gun:await_body(Connection, First, 5000),
            ok
        after
            Worker ! stop,
            receive
                {'DOWN', Monitor, process, Worker, normal} -> ok
            after 5000 -> error(fixture_gun_cleanup_timeout)
            end
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "A worker observes coordinator death and retires its physical Gun connection.".
-spec coordinator_down(list()) -> ok.
coordinator_down(_) ->
    {ok, _} = application:ensure_all_started(cowboy),
    {ok, _} = application:ensure_all_started(gun),
    #{url := Url, cacerts := CA} = Fixture = anthropic_https_fixture:start(#{}),
    Test = self(),
    {Coordinator, CoordinatorMonitor} = spawn_monitor(fun() ->
        Attempt = make_ref(),
        Lease = make_ref(),
        {ok, Worker} = anthropic_connection_worker:start_link(#{
            coordinator_pid => self(),
            attempt_ref => Attempt,
            lease_ref => Lease,
            url => Url,
            connect_ms => 5000,
            protocols => [http2],
            tls_opts => [{cacerts, CA}]
        }),
        Gun = ready(Worker, Attempt, Lease),
        Test ! {connection, self(), Worker, Gun},
        receive
            stop -> ok
        end
    end),
    try
        receive
            {connection, Coordinator, Worker, Gun} ->
                WorkerMonitor = monitor(process, Worker),
                GunMonitor = monitor(process, Gun),
                Coordinator ! stop,
                await_down(CoordinatorMonitor, Coordinator),
                await_down(WorkerMonitor, Worker),
                await_down(GunMonitor, Gun)
        after 5000 ->
            error(fixture_coordinator_not_ready)
        end
    after
        Coordinator ! stop,
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Observe process termination rather than a shutdown request acknowledgement.".
-spec await_down(reference(), pid()) -> ok.
await_down(Monitor, Process) ->
    receive
        {'DOWN', Monitor, process, Process, _} -> ok
    after 5000 ->
        error(fixture_process_cleanup_timeout)
    end.

-doc "Record the Gun identity before acknowledging startup; then require negotiated HTTP/2.".
-spec ready(pid(), reference(), reference()) -> pid().
ready(Worker, Attempt, Lease) ->
    receive
        {'$gen_call', From, {connection_started, Attempt, Lease, Worker, Gun}} ->
            gen_server:reply(From, ok),
            receive
                {connection_ready, Attempt, Lease, Worker, Gun, #{protocol := http2}} -> Gun
            after 5000 ->
                error(fixture_http2_not_ready)
            end
    after 5000 ->
        error(fixture_gun_not_registered)
    end.

-doc "Read the test-local observer event with protocol and connection identity.".
-spec observed(binary()) -> {pid(), pid()}.
observed(Query) ->
    receive
        {fixture_request, Handler, #{version := 'HTTP/2', connection := Server, query := Query}} ->
            {Handler, Server}
    after 5000 ->
        error(fixture_request_not_observed)
    end.

-doc "A public request can finish a TLS handshake after five seconds when its connect budget allows it.".
-spec long_connect_budget(list()) -> ok.
long_connect_budget(Config) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Fixture = anthropic_https_fixture:start(#{}),
    #{tls := TLS, cacerts := CAs} = Fixture,
    File = filename:join(proplists:get_value(priv_dir, Config), "delayed-connect-ca.pem"),
    ok = file:write_file(
        File, public_key:pem_encode([{'Certificate', Cert, not_encrypted} || Cert <- CAs])
    ),
    {ok, Listener} = ssl:listen(0, [binary, {active, false}, {ip, {127, 0, 0, 1}} | TLS]),
    {ok, {_, Port}} = ssl:sockname(Listener),
    Parent = self(),
    {Peer, Monitor} = spawn_monitor(fun() -> delayed_handshake(Listener, Parent) end),
    {ok, Client} = anthropic_client:new(#{
        api_key => "fixture",
        base_url => lists:flatten(io_lib:format("https://localhost:~B", [Port])),
        cacertfile => File,
        connect_timeout => 7500,
        max_retries => 0
    }),
    try
        {ok, #{}} = anthropic_client:get(Client, #{path => <<"/fixture">>}),
        receive
            {handshake_done, Peer} -> ok
        after 1000 -> error(handshake_not_observed)
        end,
        receive
            {'DOWN', Monitor, process, Peer, normal} -> ok
        after 2000 -> error(peer_alive)
        end
    after
        _ = anthropic_client:close(Client),
        _ = ssl:close(Listener),
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Hold the TCP connection before starting TLS, then serve one buffered JSON response.".
-spec delayed_handshake(ssl:sslsocket(), pid()) -> ok.
delayed_handshake(Listener, Parent) ->
    {ok, Transport} = ssl:transport_accept(Listener, 2000),
    timer:sleep(5200),
    {ok, Socket} = ssl:handshake(Transport, 2000),
    try
        Parent ! {handshake_done, self()},
        {ok, _} = ssl:recv(Socket, 0, 2000),
        ok = ssl:send(Socket, <<"HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\n{}">>)
    after
        ssl:close(Socket)
    end.
