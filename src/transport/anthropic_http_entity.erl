%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_http_entity).

-moduledoc "Admit bounded Gun entity data and project completed HTTP response modes.".

-export([
    version/1,
    entity_encoding/1,
    entity_limits/2,
    observed_metadata/3,
    finish_attempt/5,
    finish_upload/3,
    discard_body/1,
    start_relay/3,
    retire_if_closing/3,
    start_stream/5,
    drive_upload/2,
    remember_upload_outcome/2,
    preserve_early_response/2,
    fail_entity/2,
    read_failure/2,
    entity_cleanup/1
]).

-export_type([entity_reason/0, upload_outcome/0]).

-type stream_handle() :: anthropic_http:stream_handle().
-type header_fields() :: [{string(), string()}].
-type metadata() :: anthropic_http:metadata().
-type attempt_response() :: anthropic_http:attempt_response().
-type dispatch_result() :: anthropic_http:dispatch_result().
-type api_request() :: anthropic_http:api_request().
-type deadline() :: integer() | infinity.
-type upload_budget() :: #{
    deadline := deadline(), plan := anthropic_multipart:plan(), attempt := non_neg_integer()
}.
-type relay_state() :: #{owner := reference(), gun := reference(), delivery := reference()}.
-type connection_lease() :: #{
    protocol := http | http2,
    identity := #{coordinator := pid(), context := reference()},
    lease := reference()
}.
-type upload_target() :: #{
    gun := pid(),
    stream := gun:stream_ref(),
    relay := pid(),
    operation := reference(),
    connection := connection_lease()
}.
-type upload_head() :: {headers, fin | nofin, integer(), header_fields()}.
-type upload_worker() :: #{pid := pid(), monitor := reference(), ref := reference()}.
-type upload_outcome() ::
    sent
    | {early, upload_head(), confirmed | unconfirmed}
    | {error, anthropic_multipart:producer_error() | cancelled | timeout | connection_failed}.
-type submit_options() :: #{
    sent := atomics:atomics_ref(),
    relay := pid(),
    entity := iodata(),
    gate => atomics:atomics_ref(),
    upload => boolean()
}.
-type method() :: get | delete | post | put | patch.

-doc "Build response metadata from the header block; protocol exists only if observed.".
-spec observed_metadata(integer(), header_fields(), http | http2 | undefined) -> metadata().
observed_metadata(Status, Headers, Protocol) ->
    Meta = #{
        status => Status,
        headers => [
            #{name => list_to_binary(Name), value => list_to_binary(Value)}
         || {Name, Value} <- Headers
        ]
    },
    Fields = [{"request-id", request_id}, {"anthropic-workspace-id", workspace_id}],
    WithIds = lists:foldl(
        fun({Wire, Key}, Acc) ->
            case proplists:get_value(Wire, Headers) of
                undefined -> Acc;
                Value -> Acc#{Key => list_to_binary(Value)}
            end
        end,
        Meta,
        Fields
    ),
    case Protocol of
        undefined -> WithIds;
        _ -> WithIds#{protocol => Protocol}
    end.

-doc "Release any entity superseded by middleware before producing the final mode result.".
-spec finish_attempt(
    attempt_response(),
    parsed | with_metadata | raw | lazy | internal_raw,
    reference(),
    anthropic_body:resolved_limits(),
    deadline()
) -> dispatch_result() | {ok, binary()}.
finish_attempt(MiddlewareResult, Mode, Ref, Limits, Deadline) ->
    Raw =
        case erase({upload_terminal, Ref}) of
            undefined -> MiddlewareResult;
            Terminal -> Terminal
        end,
    Open = erase({http_body, Ref}),
    case {Raw, Open} of
        {{ok, {{_, Status, _}, _, {body, Body}}}, Body} when
            Status >= 200, Status < 300, Body =/= undefined
        ->
            case Mode of
                raw -> anthropic_body:buffer(Body, Deadline);
                lazy -> {ok, Body}
            end;
        _ ->
            case Open of
                undefined ->
                    finish_value(Raw, Mode, Limits);
                _ ->
                    case anthropic_body:close(Open) of
                        ok -> finish_value(Raw, Mode, Limits);
                        {error, _} = Error -> Error
                    end
            end
    end.

-doc "Keep an upload cleanup failure authoritative for both return value and retry policy.".
-spec remember_upload_outcome(reference(), attempt_response()) -> attempt_response().
remember_upload_outcome(Ref, {error, {http_error, #{upload_cleanup := unconfirmed}}} = Result) ->
    _ = put({upload_terminal, Ref}, Result),
    Result;
remember_upload_outcome(
    Ref, {error, {http_error, #{entity_failure := #{cleanup := unconfirmed}}}} = Result
) ->
    _ = put({upload_terminal, Ref}, Result),
    Result;
remember_upload_outcome(Ref, {error, {producer_error, #{cleanup := unconfirmed}}} = Result) ->
    _ = put({upload_terminal, Ref}, Result),
    Result;
remember_upload_outcome(_, Result) ->
    Result.

-doc "Decode buffered values or create a bounded finite cursor for a middleware short circuit.".
-spec finish_value(
    attempt_response(),
    parsed | with_metadata | raw | lazy | internal_raw,
    anthropic_body:resolved_limits()
) -> dispatch_result() | {ok, binary()}.
finish_value({ok, {{_, Status, _}, Headers, Bytes}}, Mode, Limits) when
    is_binary(Bytes), Status >= 200, Status < 300, (Mode =:= raw orelse Mode =:= lazy)
->
    Meta = observed_metadata(Status, Headers, undefined),
    case byte_size(Bytes) =< maps:get(max_buffer_bytes, Limits) of
        false ->
            {error,
                {body_error, #{
                    reason => body_limit,
                    partial => <<>>,
                    bytes_consumed => 0,
                    cleanup => confirmed,
                    metadata => Meta
                }}};
        true when Mode =:= raw ->
            {ok, anthropic_response:from_wire(Meta, Bytes, maps:get(max_cache_bytes, Limits))};
        true ->
            {ok, anthropic_body:from_bytes(Bytes, Meta, Limits)}
    end;
finish_value({ok, {_, _, Tuple}}, _, _) when is_tuple(Tuple) ->
    {error, {callback_failed, middleware}};
finish_value(Result, Mode, _) when Mode =:= raw; Mode =:= lazy ->
    anthropic_http:buffered_result(Result, with_metadata);
finish_value(Result, Mode, _) ->
    anthropic_http:buffered_result(Result, Mode).

-doc "Close an opened Body rejected before delivery to its caller.".
-spec discard_body(dispatch_result()) -> ok.
discard_body({ok, Body}) ->
    _ = anthropic_body:close(Body),
    ok;
discard_body({error, _}) ->
    ok.

-doc "Release owned sources and close any unpublished lazy result if source cleanup fails.".
-spec finish_upload(
    anthropic_multipart:plan(),
    parsed | with_metadata | raw | lazy | internal_raw,
    dispatch_result()
) -> dispatch_result().
finish_upload(Upload, Mode, Result) ->
    case {Mode, anthropic_multipart:finish(Upload, make_ref(), Result)} of
        {lazy, {error, _} = Error} ->
            ok = discard_body(Result),
            Error;
        {_, Final} ->
            Final
    end.

-doc "Reserve SDK queue capacity before sending a Gun data message or an observed header block.".
-spec relay_entity(tuple(), anthropic_wire, pid(), atomics:atomics_ref(), atomics:atomics_ref()) ->
    ok.
relay_entity({gun_data, Gun, Stream, Fin, Bytes}, anthropic_wire, Relay, _, Gate) ->
    case reserve_entity(Gate, byte_size(Bytes)) of
        true ->
            Stable =
                case binary:referenced_byte_size(Bytes) > byte_size(Bytes) of
                    true -> binary:copy(Bytes);
                    false -> Bytes
                end,
            Relay ! {wire, {gun_data, Gun, Stream, Fin, Stable}},
            ok;
        false ->
            signal_overflow(Relay, Gun, Stream, Gate)
    end;
relay_entity({gun_response, Gun, Stream, _, _, Headers} = Reply, anthropic_wire, Relay, Sent, Gate) ->
    Size = lists:sum([byte_size(K) + byte_size(V) || {K, V} <- Headers]),
    case Size =< 65536 andalso length(Headers) =< 128 of
        true -> forward(Reply, Relay, Sent);
        false -> signal_overflow(Relay, Gun, Stream, Gate)
    end;
relay_entity(Reply, anthropic_wire, Relay, Sent, _) ->
    forward(Reply, Relay, Sent).

-doc "Count bytes and messages together so capacity is never overcommitted between threads.".
-spec reserve_entity(atomics:atomics_ref(), non_neg_integer()) -> boolean().
reserve_entity(Gate, Bytes) ->
    Used = atomics:get(Gate, 1),
    case
        atomics:get(Gate, 2) =:= 0 andalso Used rem 64 < 32 andalso (Used div 64) + Bytes =< 262144
    of
        false ->
            false;
        true ->
            case atomics:compare_exchange(Gate, 1, Used, Used + Bytes * 64 + 1) of
                ok -> true;
                _ -> reserve_entity(Gate, Bytes)
            end
    end.

-doc "Send one overflow terminal marker without retaining the rejected data.".
-spec signal_overflow(pid(), pid(), gun:stream_ref(), atomics:atomics_ref()) -> ok.
signal_overflow(Relay, Gun, Stream, Gate) ->
    case atomics:compare_exchange(Gate, 2, 0, 1) of
        ok ->
            Relay ! {wire, {gun_error, Gun, Stream, sdk_buffer_overflow}},
            ok;
        _ ->
            ok
    end.

-doc "Forward the admitted event to the existing per-lease relay.".
-spec forward(tuple(), pid(), atomics:atomics_ref()) -> ok.
forward(Reply, Relay, _) ->
    Relay ! {wire, Reply},
    ok.

-doc "Monitor Gun in the relay so its terminal notification cannot overtake its response data.".
-spec start_relay(pid(), pid(), reference()) -> pid().
start_relay(Owner, Gun, Delivery) ->
    spawn(fun() ->
        wire_relay(#{
            owner => monitor(process, Owner),
            gun => monitor(process, Gun),
            delivery => Delivery
        })
    end).

-doc "Relay response head and control events, holding at most the flow-controlled current chunk.".
-spec wire_relay(relay_state()) -> ok.
wire_relay(#{owner := Owner, gun := Gun, delivery := Delivery} = State) ->
    receive
        {wire, {gun_data, _, _, _, _} = Data} ->
            wire_relay_body(Data, State);
        {wire, {gun_trailers, _, _, _} = Trailers} ->
            wire_relay_body(Trailers, State);
        {wire, Message} ->
            Delivery ! Message,
            wire_relay(State);
        {'DOWN', Owner, process, _, _} ->
            ok;
        {'DOWN', Gun, process, _, _} ->
            Delivery ! {anthropic_wire_down, self()},
            ok
    end.

-doc "Deliver the pending body item before handling Gun exit once the reader requests it.".
-spec wire_relay_body(
    {gun_data, pid(), gun:stream_ref(), fin | nofin, binary()}
    | {gun_trailers, pid(), gun:stream_ref(), [{binary(), binary()}]},
    relay_state()
) -> ok.
wire_relay_body(Data, #{owner := Monitor, delivery := Delivery} = State) ->
    receive
        pull ->
            Delivery ! Data,
            wire_relay(State);
        {'DOWN', Monitor, process, _, _} ->
            ok
    end.

-doc "Keep a closing HTTP/1.1 connection out of the idle pool while the current body drains.".
-spec retire_if_closing(connection_lease(), [{binary(), binary()}], deadline()) -> ok.
retire_if_closing(#{protocol := http, identity := Identity, lease := Lease}, Headers, Deadline) ->
    case
        lists:any(
            fun
                ({<<"connection">>, Value}) ->
                    lists:any(
                        fun(Token) -> string:lowercase(string:trim(Token)) =:= <<"close">> end,
                        binary:split(Value, <<",">>, [global])
                    );
                (_) ->
                    false
            end,
            Headers
        )
    of
        true ->
            _ = anthropic_client:control(Identity, {draining, Lease}, Deadline),
            ok;
        false ->
            ok
    end;
retire_if_closing(_, _, _) ->
    ok.

-doc "Deliver a Gun message to the private relay; the callback tag also identifies wire accounting.".
-spec relay_reply(tuple(), anthropic_wire, pid(), atomics:atomics_ref()) -> ok.
relay_reply(Reply, anthropic_wire, Relay, _) ->
    Relay ! {wire, Reply},
    ok.

-doc "Choose the ordinary or bounded relay callback without editing Gun internals.".
-spec relay_callback(pid(), atomics:atomics_ref(), submit_options()) -> {function(), list()}.
relay_callback(Relay, Sent, #{gate := Gate}) ->
    {fun relay_entity/5, [anthropic_wire, Relay, Sent, Gate]};
relay_callback(Relay, Sent, _) ->
    {fun relay_reply/4, [anthropic_wire, Relay, Sent]}.

-doc "Choose regular buffered submission or streaming upload headers on the same Gun lease.".
-spec start_stream(
    pid(), method(), binary(), [{binary(), binary()}], submit_options()
) ->
    gun:stream_ref().
start_stream(Gun, Method, Target, Fields, #{sent := Sent, entity := Body, relay := Relay} = Budget) ->
    WireMethod = string:uppercase(atom_to_binary(Method)),
    Options = #{flow => 1, reply_to => relay_callback(Relay, Sent, Budget)},
    case maps:get(upload, Budget, false) of
        true -> gun:headers(Gun, WireMethod, Target, Fields, Options);
        false -> gun:request(Gun, WireMethod, Target, Fields, Body, Options)
    end.

-doc "Run multipart source effects independently while the lease owner receives the response.".
-spec drive_upload(upload_target(), upload_budget()) -> upload_outcome().
drive_upload(#{gun := Gun, stream := Stream, operation := Ref} = Target, #{
    deadline := Deadline, plan := Plan, attempt := Attempt
}) ->
    Owner = self(),
    Operation = get(anthropic_operation),
    {Worker, Monitor} = spawn_monitor(fun() ->
        Watch = monitor(process, Owner),
        receive
            start_upload -> _ = demonitor(Watch, [flush]);
            {'DOWN', Watch, process, Owner, _} -> exit(normal)
        end,
        _ = put(anthropic_operation, Operation),
        Write = fun(Bytes) -> send_upload_chunk(Gun, Stream, Bytes, Ref, Deadline) end,
        Result = anthropic_multipart:send(Plan, Write, Ref, #{
            deadline => Deadline, number => Attempt
        }),
        ok = anthropic_multipart:writer_finished(Plan, Result),
        Owner ! {upload_result, self(), Ref, Result},
        ok
    end),
    case anthropic_multipart:start_writer(Plan, Worker, Ref) of
        ok ->
            _ = spawn(fun() -> watch_upload(Owner, Worker, Ref) end),
            wait_upload(Target, Deadline, #{pid => Worker, monitor => Monitor, ref => Ref});
        {error, _} = Error ->
            exit(Worker, kill),
            _ = demonitor(Monitor, [flush]),
            Error
    end.

-doc "Propagate caller death to the source worker without bypassing producer cleanup.".
-spec watch_upload(pid(), pid(), reference()) -> ok.
watch_upload(Owner, Worker, Ref) ->
    OwnerMonitor = monitor(process, Owner),
    WorkerMonitor = monitor(process, Worker),
    receive
        {'DOWN', OwnerMonitor, process, Owner, _} ->
            Worker ! {anthropic_cancel, Ref},
            ok;
        {'DOWN', WorkerMonitor, process, Worker, _} ->
            ok
    end.

-doc "Observe response headers or upload completion and stop a producer on early response.".
-spec wait_upload(upload_target(), deadline(), upload_worker()) -> upload_outcome().
wait_upload(
    #{gun := Gun, stream := Stream, relay := Relay, operation := Ref, connection := Lease},
    Deadline,
    #{pid := Worker, monitor := Monitor} = Source
) ->
    Wait = anthropic_retry:remaining(Deadline),
    receive
        {gun_response, Gun, Stream, Fin, Status, Headers} ->
            ok = retire_if_closing(Lease, Headers, Deadline),
            {early,
                {headers, Fin, Status, [
                    {binary_to_list(K), binary_to_list(V)}
                 || {K, V} <- Headers
                ]},
                stop_upload(Source)};
        {upload_result, Worker, Ref, {ok, _}} ->
            case await_upload_down(Source) of
                confirmed -> sent;
                unconfirmed -> {error, connection_failed}
            end;
        {upload_result, Worker, Ref, {error, Error}} ->
            _ = await_upload_down(Source),
            {error, Error};
        {'DOWN', Monitor, process, Worker, _} ->
            {error, connection_failed};
        {anthropic_cancel, Ref} ->
            interrupted_source(Source, cancelled);
        {anthropic_wire_down, Relay} ->
            interrupted_source(Source, connection_failed);
        {gun_error, Gun, Stream, _} ->
            interrupted_source(Source, connection_failed)
    after Wait ->
        interrupted_source(Source, timeout)
    end.

-doc "Keep an unconfirmed source interruption out of the retry classifier.".
-spec interrupted_source(upload_worker(), cancelled | connection_failed | timeout) ->
    {error, cancelled | connection_failed | timeout | anthropic_multipart:producer_error()}.
interrupted_source(Source, Reason) ->
    case stop_upload(Source) of
        confirmed ->
            {error, Reason};
        unconfirmed ->
            {error,
                {producer_error, #{
                    phase => cancel,
                    reason => Reason,
                    cleanup => unconfirmed,
                    partial => #{bytes_sent => 0}
                }}}
    end.

-doc "Request cancellation and wait for the worker and its producer cleanup acknowledgement.".
-spec stop_upload(upload_worker()) -> confirmed | unconfirmed.
stop_upload(#{pid := Worker, monitor := Monitor, ref := Ref}) ->
    Worker ! {anthropic_cancel, Ref},
    receive
        {upload_result, Worker, Ref, {ok, _}} ->
            await_upload_down(#{pid => Worker, monitor => Monitor});
        {upload_result, Worker, Ref, {error, {producer_error, Details}}} ->
            case
                {
                    await_upload_down(#{pid => Worker, monitor => Monitor}),
                    maps:get(cleanup, Details)
                }
            of
                {confirmed, confirmed} -> confirmed;
                _ -> unconfirmed
            end;
        {'DOWN', Monitor, process, Worker, _} ->
            unconfirmed
    after 5000 ->
        exit(Worker, kill),
        _ = demonitor(Monitor, [flush]),
        unconfirmed
    end.

-doc "Verify source worker termination after its terminal result has been received.".
-spec await_upload_down(#{pid := pid(), monitor := reference(), ref => reference()}) ->
    confirmed | unconfirmed.
await_upload_down(#{pid := Worker, monitor := Monitor}) ->
    receive
        {'DOWN', Monitor, process, Worker, normal} -> confirmed;
        {'DOWN', Monitor, process, Worker, _} -> unconfirmed
    after 5000 ->
        exit(Worker, kill),
        _ = demonitor(Monitor, [flush]),
        unconfirmed
    end.

-doc "Preserve an observed rejection independently of source or transport cleanup.".
-spec preserve_early_response(attempt_response(), #{
    status := integer(), headers := header_fields(), cleanup := confirmed | unconfirmed
}) -> attempt_response().
preserve_early_response(Result, #{status := Status, cleanup := confirmed}) when
    Status >= 200, Status < 300
->
    Result;
preserve_early_response(Result, #{status := Status, cleanup := unconfirmed}) when
    Status >= 200, Status < 300
->
    case Result of
        {ok, {_, _, {body, Body}}} -> discard_body({ok, Body});
        _ -> ok
    end,
    {error, cleanup_timeout};
preserve_early_response(Result, #{status := Status, headers := Headers, cleanup := Cleanup}) ->
    Encoded =
        case Result of
            {ok, {_, _, Bytes}} when is_binary(Bytes) ->
                anthropic_http:buffered_result(Result, with_metadata);
            _ ->
                Result
        end,
    case Encoded of
        {error, {http_error, Details}} ->
            {error, {http_error, Details#{upload_cleanup => Cleanup}}};
        {error, Reason} ->
            {error,
                {http_error, #{
                    status => Status,
                    headers => Headers,
                    response_failure => Reason,
                    upload_cleanup => Cleanup
                }}}
    end.

-doc "Synchronize each accepted upload chunk with Gun before requesting the next source chunk.".
-spec send_upload_chunk(pid(), gun:stream_ref(), binary(), reference(), deadline()) ->
    ok | {error, atom()}.
send_upload_chunk(Gun, Stream, Bytes, Ref, Deadline) ->
    case anthropic_callback:check(Ref, Deadline) of
        ok ->
            ok = gun:data(Gun, Stream, nofin, Bytes),
            Request = gen_statem:send_request(Gun, {stream_info, Stream}),
            await_upload_submission(Request, Ref, Deadline);
        {error, _} = Error ->
            Error
    end.

-doc "Wait for Gun command processing while preserving the source worker cancellation path.".
-spec await_upload_submission(gen_statem:request_id(), reference(), deadline()) ->
    ok | {error, cancelled | timeout | connection_failed}.
await_upload_submission(Request, Ref, Deadline) ->
    Wait = call_budget(Deadline),
    receive
        {anthropic_cancel, Ref} ->
            _ = gen_statem:receive_response(Request, 0),
            {error, cancelled};
        Message ->
            case gen_statem:check_response(Message, Request) of
                {reply, {ok, State}} when is_map(State) ->
                    anthropic_callback:check(Ref, Deadline);
                _ ->
                    {error, connection_failed}
            end
    after Wait ->
        _ = gen_statem:receive_response(Request, 0),
        {error, timeout}
    end.

-doc "Cap the internal Gun synchronization call by the user deadline.".
-spec call_budget(deadline()) -> 0..5000.
call_budget(infinity) -> 5000;
call_budget(Deadline) -> min(5000, max(0, Deadline - erlang:monotonic_time(millisecond))).

-doc "Resolve local mode limits with request keys over Client keys over the defaults.".
-spec entity_limits(anthropic_client:config(), api_request()) -> anthropic_body:resolved_limits().
entity_limits(Client, Request) ->
    maps:merge(
        maps:merge(anthropic_body:defaults(), maps:get(body_limits, Client, #{})),
        maps:get(limits, Request, #{})
    ).

-doc "Accept identity entity encoding only and reject compressed content explicitly in new modes.".
-spec entity_encoding(header_fields()) -> ok | {error, unsupported_encoding}.
entity_encoding(Headers) ->
    case string:lowercase(proplists:get_value("content-encoding", Headers, "identity")) of
        "identity" -> ok;
        _ -> {error, unsupported_encoding}
    end.

-doc "Return the HTTP wire version from the actual Gun protocol.".
-spec version(http | http2) -> [46 | 47 | 49 | 50 | 72 | 80 | 84, ...].
version(http) -> "HTTP/1.1";
version(http2) -> "HTTP/2".

-type read_error() ::
    buffer_overflow
    | cancelled
    | connection_failed
    | invalid_response
    | socket_closed_remotely
    | timeout.
-type entity_error() :: read_error() | unsupported_encoding.
-type entity_reason() ::
    buffer_overflow
    | cancelled
    | timeout
    | unsupported_encoding
    | {transport, entity_error()}.
-doc "Return a primary entity read error plus an independent release result.".
-spec read_failure(stream_handle(), read_error()) ->
    {error, entity_reason(), <<>>, confirmed | unconfirmed}.
read_failure(Handle, Reason) ->
    {error, entity_reason(Reason), <<>>, entity_cleanup(Handle)}.

-doc "Map transport failures without exposing Gun exception payloads.".
-spec entity_reason(entity_error()) -> entity_reason().
entity_reason(Reason) when
    Reason =:= timeout;
    Reason =:= cancelled;
    Reason =:= buffer_overflow;
    Reason =:= unsupported_encoding
->
    Reason;
entity_reason(Reason) ->
    {transport, Reason}.

-doc "Preserve an entity-opening failure while confirming or reporting failed cleanup.".
-spec fail_entity(stream_handle(), entity_error()) -> {error, anthropic_body:body_error()}.
fail_entity(Handle, Reason) ->
    {error,
        {body_error, #{
            reason => entity_reason(Reason),
            partial => <<>>,
            bytes_consumed => 0,
            cleanup => entity_cleanup(Handle)
        }}}.

-doc "Confirm release without discarding the original failure.".
-spec entity_cleanup(stream_handle()) -> confirmed | unconfirmed.
entity_cleanup(Handle) ->
    case anthropic_http:close_stream(Handle) of
        ok -> confirmed;
        _ -> unconfirmed
    end.
