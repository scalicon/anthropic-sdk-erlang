%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_http2_SUITE).

-moduledoc "Exercise negotiated HTTP/2 and connection leases through public Anthropic requests.".

-export([
    all/0,
    protocol_modes/1,
    concurrent_streams/1,
    owner_death_neighbor/1,
    malformed_block_neighbor/1,
    lazy_owner_death_neighbor/1,
    batch_owner_death_neighbor/1,
    batch_fragmented_jsonl/1,
    bounded_entities/1,
    early_upload_neighbor/1,
    early_upload_http1/1,
    settings_queue/1,
    goaway_draining/1,
    premature_peer_close/1
]).

-doc "Run live loopback protocol tests without external services.".
-spec all() ->
    [
        protocol_modes
        | concurrent_streams
        | owner_death_neighbor
        | malformed_block_neighbor
        | lazy_owner_death_neighbor
        | batch_owner_death_neighbor
        | batch_fragmented_jsonl
        | bounded_entities
        | early_upload_neighbor
        | early_upload_http1
        | settings_queue
        | goaway_draining
        | premature_peer_close,
        ...
    ].
all() ->
    [
        protocol_modes,
        concurrent_streams,
        owner_death_neighbor,
        malformed_block_neighbor,
        lazy_owner_death_neighbor,
        batch_owner_death_neighbor,
        batch_fragmented_jsonl,
        bounded_entities,
        early_upload_neighbor,
        early_upload_http1,
        settings_queue,
        goaway_draining,
        premature_peer_close
    ].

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
    owner_death_neighbor(Config, fun(StreamClient) ->
        {ok, _} = anthropic_client_messages:create(StreamClient, #{
            model => <<"fixture">>, max_tokens => 1, messages => [], stream => true
        }),
        ok
    end).

-doc "Release malformed typed SSE on the same H2 connection as a live neighboring request.".
-spec malformed_block_neighbor(list()) -> ok.
malformed_block_neighbor(Config) ->
    with_fixture(Config, fun(Client) ->
        Neighbor = request(Client, <<"/hold">>),
        {Peer, Connection} = observed(<<"/v1/hold">>, 'HTTP/2'),
        #{base_url := Base} = anthropic_client:config(Client),
        {ok, View} = anthropic_client:copy(Client, #{
            base_url => lists:sublist(Base, length(Base) - 2)
        }),
        lists:foreach(
            fun(Block) -> malformed_h2_block(View, Connection, Block) end,
            [
                #{type => <<"text">>, text => 42},
                #{type => <<"thinking">>, thinking => null},
                #{type => <<"text">>, text => <<>>, citations => 42}
            ]
        ),
        true = is_process_alive(Connection),
        Peer ! release,
        {error, {invalid_response, <<"released">>}} = result(Neighbor),
        ok
    end).

-doc "Feed one malformed block and verify cancellation while the reader remains alive.".
-spec malformed_h2_block(anthropic_client:client(), pid(), #{atom() => json:encode_value()}) -> ok.
malformed_h2_block(Client, Connection, Block) ->
    Parent = self(),
    {Owner, Monitor} = spawn_monitor(fun() ->
        {ok, Stream} = anthropic_client_messages:stream(Client, #{
            model => <<"fixture">>, max_tokens => 1, messages => []
        }),
        Failure =
            {error,
                {stream_error, #{
                    reason := {invalid_stream_event, <<"content_block_start">>},
                    cleanup := confirmed
                }}} = anthropic_message_stream:get_final_message(Stream),
        Failure = anthropic_message_stream:next(Stream),
        Parent ! {malformed_released, self()},
        receive
            stop -> ok
        end
    end),
    try
        {Handler, Connection} = observed(<<"/v1/messages">>, 'HTTP/2'),
        HandlerMonitor = monitor(process, Handler),
        Start = #{type => <<"message_start">>, message => #{content => []}},
        Bad = #{type => <<"content_block_start">>, index => 0, content_block => Block},
        Handler !
            {chunk, [
                <<"data: ">>, json:encode(Start), <<"\n\ndata: ">>, json:encode(Bad), <<"\n\n">>
            ]},
        receive
            {malformed_released, Owner} -> ok
        after 3000 -> error(no_malformed_error)
        end,
        receive
            {'DOWN', HandlerMonitor, process, Handler, _} -> ok
        after 3000 -> error(no_release)
        end,
        Owner ! stop,
        receive
            {'DOWN', Monitor, process, Owner, normal} -> ok
        after 3000 -> error(owner_alive)
        end
    after
        exit(Owner, kill),
        _ = demonitor(Monitor, [flush])
    end.

-doc "Cancel a handed-off lazy Body on owner DOWN and preserve a neighboring H2 request.".
-spec lazy_owner_death_neighbor(list()) -> ok.
lazy_owner_death_neighbor(Config) ->
    owner_death_neighbor(Config, fun(Client) ->
        {ok, Body} = anthropic_client:post(Client, #{
            path => <<"/v1/messages">>, mode => lazy, body => #{json => #{}}
        }),
        #{status := 200, protocol := http2} = anthropic_body:metadata(Body),
        ok
    end).

-doc "Open both Batches results exchanges over H2 and cancel the download while another stream lives.".
-spec batch_owner_death_neighbor(list()) -> ok.
batch_owner_death_neighbor(Config) ->
    owner_death_neighbor(Config, <<"/v1/chunks">>, fun(Client) ->
        {ok, Body} = anthropic_client_messages_batches:results(Client, <<"b">>, #{mode => lazy}),
        #{status := 200, protocol := http2} = Metadata = anthropic_body:metadata(Body),
        false = maps:is_key(request_id, Metadata),
        ok
    end).

-doc "Fold JSONL across H2 frames, preserving split UTF-8 and the first records on malformed input.".
-spec batch_fragmented_jsonl(list()) -> ok.
batch_fragmented_jsonl(Config) ->
    with_fixture(Config, fun(Client) ->
        #{base_url := Base} = anthropic_client:config(Client),
        {ok, View} = anthropic_client:with_options(Client, #{
            base_url => lists:sublist(Base, length(Base) - 2)
        }),
        Parent = self(),
        Tag = make_ref(),
        {Owner, Monitor} = spawn_monitor(fun() ->
            {ok, Body} = anthropic_client_messages_batches:results(View, <<"b">>, #{mode => lazy}),
            Fold = fun(#{<<"custom_id">> := Id}, Acc) ->
                Parent ! {Tag, Id},
                {cont, [Id | Acc]}
            end,
            try
                Parent ! {Tag, anthropic_body:fold_jsonl(Body, Fold, [])}
            after
                ok = anthropic_body:close(Body)
            end
        end),
        try
            {_, Connection} = observed(<<"/v1/messages/batches/b">>, 'HTTP/2'),
            {Handler, Connection} = observed(<<"/v1/chunks">>, 'HTTP/2'),
            Handler ! {chunk, <<"{\"custom_id\":\"first\"}\r\n{\"custom_id\":\"", 195>>},
            receive
                {Tag, <<"first">>} -> ok
            after 3000 -> error(jsonl_first_record_not_incremental)
            end,
            Handler ! {finish, <<169, "\"}\nbroken\n">>},
            Unicode = <<195, 169>>,
            receive
                {Tag, Unicode} -> ok
            after 3000 -> error(jsonl_second_record_missing)
            end,
            receive
                {Tag,
                    {error,
                        {jsonl_error, #{
                            reason := invalid_json,
                            line := 3,
                            cleanup := confirmed,
                            partial := #{
                                acc := [Unicode, <<"first">>],
                                records_delivered := 2,
                                bytes := <<"broken">>
                            }
                        }}}} ->
                    ok
            after 3000 -> error(jsonl_partial_error_missing)
            end,
            receive
                {'DOWN', Monitor, process, Owner, normal} -> ok
            after 3000 -> error(jsonl_owner_not_released)
            end
        after
            exit(Owner, kill),
            _ = demonitor(Monitor, [flush])
        end
    end).

-doc "Check raw buffering and lazy pulls on both negotiated TLS protocols.".
-spec bounded_entities(list()) -> ok.
bounded_entities(Config) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Bytes = binary:copy(<<173>>, 98304),
    lists:foreach(
        fun(Protocol) ->
            Step = #{response => #{status => 200, headers => #{}, body => Bytes}},
            Fixture = anthropic_https_fixture:start(#{
                http1_only => Protocol =:= http,
                routes => #{<<"/v1/bounded">> => [Step, Step]}
            }),
            #{url := Url, cacerts := CAs} = Fixture,
            Client = fixture_client(Config, CAs, <<Url/binary, "v1">>),
            try
                Request = #{path => <<"/bounded">>, limits => #{max_buffer_bytes => 65536}},
                {error,
                    {body_error, #{
                        reason := body_limit,
                        partial := Prefix,
                        cleanup := confirmed,
                        metadata := #{protocol := Protocol}
                    }}} = anthropic_client:get(Client, Request#{mode => raw}),
                Prefix = binary:part(Bytes, 0, 65536),
                {ok, Body} = anthropic_client:get(Client, Request#{mode => lazy}),
                #{protocol := Protocol} = anthropic_body:metadata(Body),
                try
                    98304 = count_body(Body, 0)
                after
                    ok = anthropic_body:close(Body)
                end,
                ok = anthropic_https_fixture:assert_complete(Fixture)
            after
                ok = anthropic_client:close(Client),
                ok = anthropic_https_fixture:stop(Fixture)
            end
        end,
        [http, http2]
    ).

-doc "Consume a lazy entity in bounded reads, preserving the continuation after each pull.".
-spec count_body(anthropic_body:body(), non_neg_integer()) -> non_neg_integer().
count_body(Body, Total) ->
    case anthropic_body:read(Body, 8192) of
        {ok, Bytes, Next} when byte_size(Bytes) =< 8192 ->
            count_body(Next, Total + byte_size(Bytes));
        eof ->
            Total
    end.

-doc "Observe two requests sharing a connection and await cancellation after the stream owner exits.".
-spec owner_death_neighbor(list(), fun((anthropic_client:client()) -> ok)) -> ok.
owner_death_neighbor(Config, Open) ->
    owner_death_neighbor(Config, <<"/v1/messages">>, Open).

-doc "Wait for a selected public stream, then prove cancellation stays local to its H2 request.".
-spec owner_death_neighbor(list(), binary(), fun((anthropic_client:client()) -> ok)) -> ok.
owner_death_neighbor(Config, Path, Open) ->
    with_fixture(Config, fun(Client) ->
        Parent = self(),
        #{base_url := Base} = anthropic_client:config(Client),
        {ok, StreamClient} = anthropic_client:with_options(Client, #{
            base_url => lists:sublist(Base, length(Base) - 2)
        }),
        {Owner, Monitor} = spawn_monitor(fun() ->
            ok = Open(StreamClient),
            Parent ! {stream_ready, self()},
            receive
                wait -> ok
            end
        end),
        {Handler, Connection} = observed(Path, 'HTTP/2'),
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

-doc "Reject an upload while its producer is blocked and preserve a neighboring H2 stream.".
-spec early_upload_neighbor(list()) -> ok.
early_upload_neighbor(Config) ->
    lists:foreach(fun(Mode) -> early_upload_neighbor(Config, Mode) end, [parsed, raw, lazy]),
    ok.

-doc "Exercise an early raw rejection or a successful lazy FIN while an H2 neighbor remains active.".
-spec early_upload_neighbor(list(), parsed | raw | lazy) -> ok.
early_upload_neighbor(Config, Mode) ->
    with_peer(Config, fun(Client, Peer, _) ->
        Owner = start_upload(Client, confirmed, Mode),
        UploadStream = peer_headers(Peer),
        Worker = upload_waiting(),
        Neighbor = request(Client, <<"/neighbor">>),
        NeighborStream = peer_headers(Peer),
        true = NeighborStream > UploadStream,
        case Mode of
            lazy ->
                Peer ! {reply, UploadStream},
                receive
                    {upload_result, Owner, {ok, <<"{}">>}} -> ok
                after 3000 -> error(no_lazy_response)
                end,
                confirm_producer_release(Worker);
            _ ->
                Peer ! {reject, UploadStream},
                expect_rejection(Owner, Worker, confirmed)
        end,
        Peer ! {reply, NeighborStream},
        {ok, #{}} = result(Neighbor),
        ok
    end).

-doc "Return the early HTTP/1.1 rejection even though the producer never returns EOF.".
-spec early_upload_http1(list()) -> ok.
early_upload_http1(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, Listener} = gen_tcp:listen(0, [binary, {active, false}, {ip, {127, 0, 0, 1}}]),
    {ok, {_, Port}} = inet:sockname(Listener),
    {Peer, Monitor} = spawn_monitor(fun() -> reject_http1(Listener) end),
    {ok, Client} = anthropic_client:new(#{
        base_url => "http://127.0.0.1:" ++ integer_to_list(Port),
        api_key => "fixture",
        max_retries => 0
    }),
    try
        Owner = start_upload(Client, unconfirmed, parsed),
        Worker = upload_waiting(),
        Peer ! reject,
        expect_rejection(Owner, Worker, unconfirmed)
    after
        ok = anthropic_client:close(Client),
        Peer ! stop,
        ok = gen_tcp:close(Listener),
        receive
            {'DOWN', Monitor, process, Peer, normal} -> ok
        after 3000 -> error(peer_cleanup_failed)
        end
    end.

-doc "Serve a premature rejection on an H1 connection with an unfinished request entity.".
-spec reject_http1(gen_tcp:socket()) -> ok.
reject_http1(Listener) ->
    {ok, Socket} = gen_tcp:accept(Listener, 3000),
    try
        ok = read_request_head(Socket, <<>>),
        receive
            reject -> ok
        after 3000 -> error(no_reject_command)
        end,
        ok = gen_tcp:send(
            Socket,
            <<"HTTP/1.1 413 Payload Too Large\r\nContent-Type: application/json\r\nContent-Length: 2\r\n\r\n{}">>
        ),
        receive
            stop -> ok
        after 5000 -> error(no_stop_command)
        end
    after
        ok = gen_tcp:close(Socket)
    end.

-doc "Read until the fixture sees the end of the outbound request head.".
-spec read_request_head(gen_tcp:socket(), binary()) -> ok.
read_request_head(Socket, Acc) ->
    case binary:match(Acc, <<"\r\n\r\n">>) of
        nomatch ->
            {ok, Bytes} = gen_tcp:recv(Socket, 0, 3000),
            read_request_head(Socket, <<Acc/binary, Bytes/binary>>);
        _ ->
            ok
    end.

-doc "Expose a producer that waits until cancelled, with one cleanup notification for each callback.".
-spec start_upload(anthropic_client:client(), confirmed | unconfirmed, parsed | raw | lazy) ->
    pid().
start_upload(Client, Cleanup, Mode) ->
    Parent = self(),
    Producer = #{
        ownership => owned,
        replay => never,
        read => fun(_) ->
            Parent ! {upload_waiting, self()},
            receive
                never -> eof
            end
        end,
        cancel => fun(_) ->
            Parent ! upload_cancelled,
            ok
        end,
        close => fun(_) ->
            Parent ! upload_closed,
            case Cleanup of
                confirmed -> ok;
                unconfirmed -> {error, fixture_close}
            end
        end
    },
    spawn(fun() ->
        Result = anthropic_client:post(Client, #{
            path => <<"/upload">>,
            mode => Mode,
            body => #{multipart => [#{name => <<"p">>, source => #{producer => Producer}}]}
        }),
        Parent ! {upload_result, self(), consume_upload(Mode, Result)}
    end).

-doc "Consume a successful lazy upload response in its owning process.".
-spec consume_upload(parsed | raw | lazy, anthropic_http:dispatch_result()) ->
    anthropic_http:dispatch_result().
consume_upload(lazy, {ok, Body}) ->
    try
        {ok, Response} = anthropic_body:buffer(Body),
        {ok, anthropic_response:body(Response)}
    after
        ok = anthropic_body:close(Body)
    end;
consume_upload(_, Result) ->
    Result.

-doc "Synchronize with the actual producer invocation before the peer sends its rejection.".
-spec upload_waiting() -> reference().
upload_waiting() ->
    receive
        {upload_waiting, Pid} -> monitor(process, Pid)
    after 3000 -> error(no_producer_callback)
    end.

-doc "Assert observed HTTP status, cleanup and termination of the outstanding producer effect.".
-spec expect_rejection(pid(), reference(), confirmed | unconfirmed) -> ok.
expect_rejection(Owner, Worker, Cleanup) ->
    receive
        {upload_result, Owner,
            {error, {http_error, #{status := 413, body := #{}, upload_cleanup := Cleanup}}}} ->
            ok;
        {upload_result, Owner, Other} ->
            error({wrong_upload_outcome, Other})
    after 3000 -> error(no_early_response)
    end,
    confirm_producer_release(Worker).

-doc "Confirm that the active producer stopped and released its owned resource once.".
-spec confirm_producer_release(reference()) -> ok.
confirm_producer_release(Worker) ->
    receive
        {'DOWN', Worker, process, _, _} -> ok
    after 1000 -> error(producer_alive)
    end,
    receive
        upload_cancelled -> ok
    after 1000 -> error(no_cancel_ack)
    end,
    receive
        upload_closed -> ok
    after 1000 -> error(no_close_ack)
    end,
    receive
        upload_cancelled -> error(duplicate_cancel);
        upload_closed -> error(duplicate_close)
    after 0 -> ok
    end.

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
        Peer ! {drain_reply, Stream},
        {ok, #{}} = result(First),
        receive
            {peer_headers, Peer, _} -> error(new_stream_after_goaway)
        after 0 -> ok
        end,
        ok
    end).

-doc "Report a TLS close during an active scenario with the actual peer failure.".
-spec premature_peer_close(list()) -> ok.
premature_peer_close(Config) ->
    try
        with_peer(Config, fun(Client, Peer, _) ->
            First = request(Client, <<"/first">>),
            Stream = peer_headers(Peer),
            Peer ! {reply, Stream},
            {ok, #{}} = result(First),
            Monitor = monitor(process, Peer),
            ok = anthropic_client:close(Client),
            receive
                {'DOWN', Monitor, process, Peer, {{peer_socket_closed, _}, _}} -> ok;
                {'DOWN', Monitor, process, Peer, Reason} -> error({unexpected_peer_exit, Reason})
            after 3000 -> error(peer_did_not_observe_close)
            end
        end)
    of
        ok -> error(premature_close_accepted)
    catch
        error:{peer_cleanup_failed, {{peer_socket_closed, _}, _}} -> ok
    end.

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
    try
        #{cacerts := CA, tls := TLS} = Fixture,
        {ok, Listen} = ssl:listen(0, [
            {ip, {127, 0, 0, 1}},
            binary,
            {active, false},
            {alpn_preferred_protocols, [<<"h2">>]}
            | TLS
        ]),
        try
            {ok, {_, Port}} = ssl:sockname(Listen),
            Client = fixture_client(
                Config, CA, iolist_to_binary(["https://localhost:", integer_to_list(Port), "/v1"])
            ),
            try
                check_with_peer(Client, Listen, Check)
            after
                ok = anthropic_client:close(Client)
            end
        after
            ok = ssl:close(Listen)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Keep the Client open until the monitored peer has completed teardown.".
-spec check_with_peer(
    anthropic_client:client(), ssl:sslsocket(), fun((anthropic_client:client(), pid(), pid()) -> ok)
) -> ok.
check_with_peer(Client, Listen, Check) ->
    #{client_context := #{coordinator := Coordinator}} = anthropic_client:config(Client),
    Parent = self(),
    {Peer, Monitor} = spawn_monitor(fun() ->
        {ok, Socket0} = ssl:transport_accept(Listen, 3000),
        {ok, Socket} = ssl:handshake(Socket0, 3000),
        {ok, <<"PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n">>} = ssl:recv(Socket, 24, 3000),
        ok = ssl:send(Socket, cow_http2:settings(#{max_concurrent_streams => 2})),
        case peer_loop(Socket, Parent, <<>>, active) of
            ok -> ok;
            {error, Reason} -> error(Reason)
        end
    end),
    try
        Check(Client, Peer, Coordinator)
    after
        stop_peer(Peer, Monitor)
    end.

-doc "Wait for peer exit and report its monitored failure; force termination if it stalls.".
-spec stop_peer(pid(), reference()) -> ok.
stop_peer(Peer, Monitor) ->
    Peer ! stop,
    receive
        {'DOWN', Monitor, process, Peer, normal} -> ok;
        {'DOWN', Monitor, process, Peer, Reason} -> error({peer_cleanup_failed, Reason})
    after 3000 ->
        exit(Peer, kill),
        _ = demonitor(Monitor, [flush]),
        error({peer_cleanup_failed, timeout})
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

-type peer_phase() :: active | draining.
-type peer_operation() :: rearm | receive_frames | stop.
-type peer_result() :: ok | {error, {peer_socket_closed, peer_operation()}}.

-doc "Arm the TLS peer; remote closure is expected only after the final drain response.".
-spec peer_loop(ssl:sslsocket(), pid(), binary(), peer_phase()) -> peer_result().
peer_loop(Socket, Parent, Buffer, Phase) ->
    case ssl:setopts(Socket, [{active, once}]) of
        ok -> peer_receive(Socket, Parent, Buffer, Phase);
        {error, closed} -> peer_closed(Phase, rearm);
        {error, Reason} -> error({peer_ssl_error, rearm, Reason})
    end.

-doc "Serve controlled HTTP/2 frames and complete teardown on an explicit stop.".
-spec peer_receive(ssl:sslsocket(), pid(), binary(), peer_phase()) -> peer_result().
peer_receive(Socket, Parent, Buffer, Phase) ->
    receive
        {ssl, Socket, Bytes} ->
            Rest = peer_frames(Socket, Parent, <<Buffer/binary, Bytes/binary>>),
            peer_loop(Socket, Parent, Rest, Phase);
        {settings, Limit} ->
            ok = ssl:send(Socket, cow_http2:settings(#{max_concurrent_streams => Limit})),
            peer_loop(Socket, Parent, Buffer, Phase);
        {goaway, Stream} ->
            ok = ssl:send(Socket, cow_http2:goaway(Stream, no_error, <<>>)),
            peer_loop(Socket, Parent, Buffer, Phase);
        {reply, Stream} ->
            ok = peer_reply(Socket, Stream),
            peer_loop(Socket, Parent, Buffer, Phase);
        {drain_reply, Stream} ->
            ok = peer_reply(Socket, Stream),
            peer_loop(Socket, Parent, Buffer, draining);
        {reject, Stream} ->
            {Headers, _} = cow_hpack:encode([
                {<<":status">>, <<"413">>}, {<<"content-type">>, <<"application/json">>}
            ]),
            ok = ssl:send(Socket, [
                cow_http2:headers(Stream, nofin, Headers),
                cow_http2:data(Stream, fin, <<"{}">>)
            ]),
            peer_loop(Socket, Parent, Buffer, Phase);
        {ssl_closed, Socket} ->
            peer_closed(Phase, receive_frames);
        {ssl_error, Socket, Reason} ->
            error({peer_ssl_error, receive_frames, Reason});
        stop ->
            case ssl:close(Socket) of
                ok -> ok;
                {error, closed} -> peer_closed(Phase, stop);
                {error, Reason} -> error({peer_ssl_error, stop, Reason})
            end
    after 5000 -> error(peer_deadline)
    end.

-doc "Send the successful response and the final DATA frame for a stream.".
-spec peer_reply(ssl:sslsocket(), pos_integer()) -> ok | {error, term()}.
peer_reply(Socket, Stream) ->
    {Headers, _} = cow_hpack:encode([{<<":status">>, <<"200">>}]),
    ssl:send(Socket, [
        cow_http2:headers(Stream, nofin, Headers),
        cow_http2:data(Stream, fin, <<"{}">>)
    ]).

-doc "Fail unexpected remote closure and accept closure after the planned GOAWAY drain.".
-spec peer_closed(peer_phase(), peer_operation()) -> peer_result().
peer_closed(draining, _) -> ok;
peer_closed(active, Operation) -> {error, {peer_socket_closed, Operation}}.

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
