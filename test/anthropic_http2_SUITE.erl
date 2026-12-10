%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT

-module(anthropic_http2_SUITE).

-moduledoc "Exercise negotiated HTTP/2 and connection leases through public Anthropic requests.".

-export([
    all/0,
    protocol_modes/1,
    concurrent_streams/1,
    owner_death_neighbor/1,
    settings_queue/1,
    goaway_draining/1
]).

-doc "Run live loopback protocol tests without external services.".
-spec all() ->
    [
        protocol_modes
        | concurrent_streams
        | owner_death_neighbor
        | settings_queue
        | goaway_draining,
        ...
    ].
all() ->
    [protocol_modes, concurrent_streams, owner_death_neighbor, settings_queue, goaway_draining].

-doc "Strict H2 sends nothing to an HTTP/1.1 TLS endpoint; both dual orders negotiate and reuse HTTP/1.1.".
-spec protocol_modes(list()) -> ok.
protocol_modes(Config) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Fixture = anthropic_https_fixture:start(#{observer => self(), http1_only => true}),
    #{url := Url, cacerts := CAs} = Fixture,
    Client = fixture_client(Config, CAs, <<Url/binary, "v1">>),
    try
        {ok, Strict} = anthropic_client:with_options(Client, #{protocols => [http2]}),
        {error, {failed_connect, [{inet, tls, {tls_alert, {no_application_protocol, _}}}]}} =
            result(request(Strict, <<"/hold">>)),
        receive
            {fixture_request, _, _} -> error(strict_sent_http1)
        after 0 -> ok
        end,
        {ok, Reversed} = anthropic_client:with_options(Client, #{protocols => [http2, http]}),
        First = request(Client, <<"/hold">>),
        {One, Connection} = observed(<<"/v1/hold">>, 'HTTP/1.1'),
        One ! release,
        {error, {invalid_response, <<"released">>}} = result(First),
        Second = request(Reversed, <<"/hold">>),
        {Two, Connection} = observed(<<"/v1/hold">>, 'HTTP/1.1'),
        Two ! release,
        {error, {invalid_response, <<"released">>}} = result(Second),
        ok
    after
        ok = anthropic_client:close(Client),
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Observe overlapping public requests on one HTTP/2 connection and its later reuse.".
-spec concurrent_streams(list()) -> ok.
concurrent_streams(Config) ->
    with_fixture(Config, fun(Client) ->
        First = request(Client, <<"/hold">>),
        {FirstPeer, Connection} = observed(<<"/v1/hold">>, 'HTTP/2'),
        Second = request(Client, <<"/hold">>),
        {SecondPeer, Connection} = observed(<<"/v1/hold">>, 'HTTP/2'),
        true = FirstPeer =/= SecondPeer,
        SecondPeer ! release,
        {error, {invalid_response, <<"released">>}} = result(Second),
        FirstPeer ! release,
        {error, {invalid_response, <<"released">>}} = result(First),
        Third = request(Client, <<"/hold">>),
        {ThirdPeer, Connection} = observed(<<"/v1/hold">>, 'HTTP/2'),
        ThirdPeer ! release,
        {error, {invalid_response, <<"released">>}} = result(Third),
        ok
    end).

-doc "Cancel a handed-off SSE stream on owner DOWN without terminating a neighbor.".
-spec owner_death_neighbor(list()) -> ok.
owner_death_neighbor(Config) ->
    with_fixture(Config, fun(Client) ->
        Parent = self(),
        #{base_url := Base} = anthropic_client:config(Client),
        {ok, StreamClient} = anthropic_client:with_options(Client, #{
            base_url => lists:sublist(Base, length(Base) - 2)
        }),
        {Owner, Monitor} = spawn_monitor(fun() ->
            {ok, _} = anthropic_client_messages:create(StreamClient, #{
                model => <<"fixture">>, max_tokens => 1, messages => [], stream => true
            }),
            Parent ! {stream_ready, self()},
            receive
                wait -> ok
            end
        end),
        {Handler, Connection} = observed(<<"/v1/messages">>, 'HTTP/2'),
        receive
            {stream_ready, Owner} -> ok
        after 3000 -> error(no_stream_handoff)
        end,
        HandlerMonitor = monitor(process, Handler),
        Neighbor = request(Client, <<"/hold">>),
        {Peer, Connection} = observed(<<"/v1/hold">>, 'HTTP/2'),
        exit(Owner, kill),
        receive
            {'DOWN', Monitor, process, Owner, killed} -> ok
        after 3000 -> error(owner_alive)
        end,
        receive
            {'DOWN', HandlerMonitor, process, Handler, _} -> ok
        after 3000 -> error(sse_handler_alive)
        end,
        true = is_process_alive(Connection),
        Peer ! release,
        {error, {invalid_response, <<"released">>}} = result(Neighbor),
        ok
    end).

-doc "Check zero peer capacity, expiry before wire dispatch, and FIFO wakeup of surviving calls.".
-spec settings_queue(list()) -> ok.
settings_queue(Config) ->
    with_peer(Config, fun(Client, Peer, Coordinator) ->
        First = request(Client, <<"/first">>),
        Stream1 = peer_headers(Peer),
        settings_ack(Peer),
        Peer ! {settings, 0},
        settings_ack(Peer),
        await_state(Coordinator, fun(#{connections := Connections}) ->
            [#{peer_limit := Limit}] = maps:values(Connections),
            Limit =:= 0
        end),
        Expiring = request_options(Client, #{path => <<"/expiring">>, timeout => #{total_ms => 400}}),
        await_state(Coordinator, fun(#{pending := Waiting}) -> length(Waiting) =:= 1 end),
        {error, timeout} = result(Expiring),
        await_state(Coordinator, fun(#{pending := Waiting}) -> Waiting =:= [] end),
        Second = request(Client, <<"/second">>),
        await_state(Coordinator, fun(#{pending := Waiting}) -> length(Waiting) =:= 1 end),
        Third = request(Client, <<"/third">>),
        await_state(Coordinator, fun(#{pending := Waiting}) -> length(Waiting) =:= 2 end),
        {error, pool_busy} = result(request(Client, <<"/overflow">>)),
        receive
            {peer_headers, Peer, _} -> error(stream_above_peer_limit)
        after 0 -> ok
        end,
        Peer ! {settings, 1},
        settings_ack(Peer),
        Peer ! {reply, Stream1},
        {ok, #{}} = result(First),
        Stream2 = peer_headers(Peer),
        Peer ! {reply, Stream2},
        {ok, #{}} = result(Second),
        Stream3 = peer_headers(Peer),
        true = Stream3 > Stream2,
        Peer ! {reply, Stream3},
        {ok, #{}} = result(Third),
        ok
    end).

-doc "Drain GOAWAY without replaying the already admitted neighboring stream.".
-spec goaway_draining(list()) -> ok.
goaway_draining(Config) ->
    with_peer(Config, fun(Client, Peer, _) ->
        First = request(Client, <<"/first">>),
        Stream = peer_headers(Peer),
        Peer ! {goaway, Stream},
        receive
            {peer_goaway, Peer} -> ok
        after 3000 -> error(no_goaway_ack)
        end,
        {error, connection_failed} = result(request(Client, <<"/after-goaway">>)),
        Peer ! {reply, Stream},
        {ok, #{}} = result(First),
        receive
            {peer_headers, Peer, _} -> error(new_stream_after_goaway)
        after 0 -> ok
        end,
        ok
    end).

-doc "Start an observer fixture and close both the public Client context and the server.".
-spec with_fixture(list(), fun((anthropic_client:client()) -> ok)) -> ok.
with_fixture(Config, Check) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Fixture = anthropic_https_fixture:start(#{observer => self()}),
    #{url := Url, cacerts := CAs} = Fixture,
    Client = fixture_client(Config, CAs, <<Url/binary, "v1">>),
    try
        Check(Client)
    after
        ok = anthropic_client:close(Client),
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Construct a public Client with one physical connection and a local test CA.".
-spec fixture_client(list(), [binary()], binary()) -> anthropic_client:client().
fixture_client(Config, CAs, Base) ->
    File = filename:join(
        proplists:get_value(priv_dir, Config),
        "h2-ca-" ++ integer_to_list(erlang:unique_integer([positive])) ++ ".pem"
    ),
    ok = file:write_file(
        File, public_key:pem_encode([{'Certificate', Cert, not_encrypted} || Cert <- CAs])
    ),
    {ok, Client} = anthropic_client:new(#{
        base_url => binary_to_list(Base),
        api_key => "fixture",
        protocols => [http, http2],
        cacertfile => File,
        max_retries => 0,
        timeout => #{total_ms => 4500},
        transport_limits => #{
            max_connections => 1, max_requests => 5, pool_wait => true, max_waiters => 2
        }
    }),
    Client.

-doc "Run a frame-level peer for GOAWAY and SETTINGS; all client traffic uses the SDK.".
-spec with_peer(list(), fun((anthropic_client:client(), pid(), pid()) -> ok)) -> ok.
with_peer(Config, Check) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Fixture = anthropic_https_fixture:start(#{}),
    #{cacerts := CA, tls := TLS} = Fixture,
    {ok, Listen} = ssl:listen(0, [
        {ip, {127, 0, 0, 1}}, binary, {active, false}, {alpn_preferred_protocols, [<<"h2">>]} | TLS
    ]),
    {ok, {_, Port}} = ssl:sockname(Listen),
    Parent = self(),
    {Peer, Monitor} = spawn_monitor(fun() ->
        {ok, Socket0} = ssl:transport_accept(Listen, 3000),
        {ok, Socket} = ssl:handshake(Socket0, 3000),
        try
            {ok, <<"PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n">>} = ssl:recv(Socket, 24, 3000),
            ok = ssl:send(Socket, cow_http2:settings(#{max_concurrent_streams => 2})),
            peer_loop(Socket, Parent, <<>>)
        after
            ssl:close(Socket)
        end
    end),
    Client = fixture_client(
        Config, CA, iolist_to_binary(["https://localhost:", integer_to_list(Port), "/v1"])
    ),
    #{client_context := #{coordinator := Coordinator}} = anthropic_client:config(Client),
    try
        Check(Client, Peer, Coordinator)
    after
        ok = anthropic_client:close(Client),
        Peer ! stop,
        ok = ssl:close(Listen),
        receive
            {'DOWN', Monitor, process, Peer, normal} -> ok
        after 3000 -> error(peer_cleanup_failed)
        end,
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Issue a public buffered request in a separate owner.".
-spec request(anthropic_client:client(), binary()) -> {pid(), reference()}.
request(Client, Path) ->
    request_options(Client, #{path => Path}).

-doc "Apply public per-request timeouts inside a separate owner.".
-spec request_options(anthropic_client:client(), anthropic_http:method_options()) ->
    {pid(), reference()}.
request_options(Client, Options) ->
    Parent = self(),
    Ref = make_ref(),
    Pid = spawn(fun() -> Parent ! {Ref, anthropic_client:get(Client, Options)} end),
    {Pid, Ref}.

-doc "Read one request result without receiving neighboring operations.".
-spec result({pid(), reference()}) -> anthropic_http:dispatch_result().
result({_, Ref}) ->
    receive
        {Ref, Result} -> Result
    after 5000 -> error(no_request_result)
    end.

-doc "Match a fixture observation against the expected negotiated protocol.".
-spec observed(binary(), 'HTTP/1.1' | 'HTTP/2') -> {pid(), pid()}.
observed(Path, Version) ->
    receive
        {fixture_request, Handler, #{path := Path, version := Version, connection := Connection}} ->
            {Handler, Connection}
    after 3000 -> error({request_not_observed, Path})
    end.

-doc "Wait for an HTTP/2 HEADERS frame from the SDK.".
-spec peer_headers(pid()) -> pos_integer().
peer_headers(Peer) ->
    receive
        {peer_headers, Peer, Stream} -> Stream
    after 3000 -> error(no_peer_headers)
    end.

-doc "Wait for peer SETTINGS acknowledgement from Gun.".
-spec settings_ack(pid()) -> ok.
settings_ack(Peer) ->
    receive
        {peer_settings_ack, Peer} -> ok
    after 3000 -> error(no_settings_ack)
    end.

-doc "Wait for coordinator state after protocol events propagate across the worker boundary.".
-spec await_state(pid(), fun((map()) -> boolean())) -> ok.
await_state(Coordinator, Match) ->
    await_state(Coordinator, Match, erlang:monotonic_time(millisecond) + 3000).

-doc "Poll an internal observation using a bounded monotonic deadline.".
-spec await_state(pid(), fun((map()) -> boolean()), integer()) -> ok.
await_state(Coordinator, Match, Deadline) ->
    case Match(sys:get_state(Coordinator)) of
        true ->
            ok;
        false ->
            true = erlang:monotonic_time(millisecond) < Deadline,
            timer:sleep(1),
            await_state(Coordinator, Match, Deadline)
    end.

-doc "Serve controllable SETTINGS, GOAWAY and response frames on the raw TLS peer.".
-spec peer_loop(ssl:sslsocket(), pid(), binary()) -> ok.
peer_loop(Socket, Parent, Buffer) ->
    ok = ssl:setopts(Socket, [{active, once}]),
    receive
        {ssl, Socket, Bytes} ->
            Rest = peer_frames(Socket, Parent, <<Buffer/binary, Bytes/binary>>),
            peer_loop(Socket, Parent, Rest);
        {settings, Limit} ->
            ok = ssl:send(Socket, cow_http2:settings(#{max_concurrent_streams => Limit})),
            peer_loop(Socket, Parent, Buffer);
        {goaway, Stream} ->
            ok = ssl:send(Socket, cow_http2:goaway(Stream, no_error, <<>>)),
            peer_loop(Socket, Parent, Buffer);
        {reply, Stream} ->
            {Headers, _} = cow_hpack:encode([{<<":status">>, <<"200">>}]),
            ok = ssl:send(Socket, [
                cow_http2:headers(Stream, nofin, Headers),
                cow_http2:data(Stream, fin, <<"{}">>)
            ]),
            peer_loop(Socket, Parent, Buffer);
        {ssl_closed, Socket} ->
            ok;
        stop ->
            ok
    after 5000 -> error(peer_deadline)
    end.

-doc "Consume complete frames and send only test metadata back to the observer.".
-spec peer_frames(ssl:sslsocket(), pid(), binary()) -> binary().
peer_frames(Socket, Parent, Buffer) ->
    case cow_http2:parse(Buffer) of
        more ->
            Buffer;
        {ok, Frame, Rest} ->
            _ =
                case Frame of
                    {settings, _} -> ok = ssl:send(Socket, cow_http2:settings_ack());
                    settings_ack -> Parent ! {peer_settings_ack, self()};
                    {headers, Stream, _, _, _} -> Parent ! {peer_headers, self(), Stream};
                    {goaway, _, _, _} -> Parent ! {peer_goaway, self()};
                    _ -> ok
                end,
            peer_frames(Socket, Parent, Rest)
    end.
