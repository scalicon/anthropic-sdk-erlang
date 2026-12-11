%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT

-module(anthropic_http).

-moduledoc "Build and dispatch Anthropic HTTP requests using supervised Gun connection leases.".

-export([
    resolve_url/2,
    resolve_target/2,
    read_stream/2,
    close_stream/1,
    read_entity/2,
    ack_entity/2,
    stream_operation/1
]).
-export([
    dispatch/2,
    dispatch_raw/2,
    open_stream/3,
    buffered_result/2,
    validate_request/1,
    valid_timeout/1,
    valid_query/1,
    valid_headers/1,
    valid_middleware/1
]).
-export_type([
    api_request/0,
    method_options/0,
    request_overrides/0,
    dispatch_result/0,
    timeouts/0,
    query/0,
    tracing/0,
    trace_event/0,
    middleware/0,
    middleware_result/0,
    middleware_request/0,
    metadata/0,
    wire_response/0,
    attempt_response/0,
    stream_handle/0
]).

-type trace_event() ::
    stream_trace_event()
    | #{
        event := operation_start | attempt_start | attempt_stop | operation_stop,
        request_id := reference(),
        attempt => non_neg_integer(),
        method := method(),
        outcome => ok | error,
        elapsed_ms => non_neg_integer(),
        wire => boolean()
    }.
-type stream_trace_event() :: #{
    event := stream_start | stream_item | stream_stop,
    request_id := reference(),
    method := post,
    outcome => read | failed | closed
}.
-type tracing() :: disabled | fun((trace_event()) -> ok).
-type middleware_result() ::
    {ok, #{
        status := 100..599,
        headers := [anthropic_transport_adapter:field()],
        body := binary() | {stream, anthropic_stream:stream()} | {body, anthropic_body:body()}
    }}
    | {error, term()}.
-type middleware() :: fun(
    (middleware_request(), fun((middleware_request()) -> middleware_result())) ->
        middleware_result()
).

-type milliseconds() :: 0..4294967295.
-type timeouts() :: #{
    connect_ms => milliseconds(),
    receive_ms => milliseconds(),
    total_ms => milliseconds() | undefined
}.
-type query() :: [#{name := binary(), value := binary() | omit}].
-type method() :: get | delete | post | put | patch.
-type body() ::
    none
    | #{json := json:encode_value()}
    | #{bytes := binary()}
    | #{multipart := [anthropic_multipart:part(), ...]}.
-type header_fields() :: [{string(), string()}].
-type http_options() :: #{
    connect := timeout(), receive_ms := timeout(), tls := [ssl:tls_client_option()]
}.
-type deadline() :: integer() | infinity.
-type identity() :: #{coordinator := pid(), context := reference()}.
-opaque stream_handle() :: #{
    identity := identity(),
    lease := reference(),
    gun := pid(),
    stream := gun:stream_ref(),
    protocol := http | http2,
    owner := pid(),
    operation := reference(),
    relay := pid(),
    delivery := reference(),
    interrupted_upload => true,
    gate => atomics:atomics_ref()
}.
-type wire_success() :: {ok, {{string(), integer(), string()}, header_fields(), binary()}}.
-type wire_response() :: wire_success() | {error, term()}.
-type attempt_response() ::
    wire_response()
    | {ok, {
        {string(), integer(), string()},
        header_fields(),
        {stream, anthropic_stream:stream()} | {body, anthropic_body:body()}
    }}.
-define(NO_DEADLINE, 9223372036854775807).
-type metadata() :: #{
    status := pos_integer(),
    headers := [#{name := binary(), value := binary()}],
    request_id => binary(),
    workspace_id => binary(),
    protocol => http | http2
}.
-type decoded_object() :: #{binary() => json:decode_value()}.
-type dispatch_result() ::
    {ok,
        decoded_object()
        | #{value := decoded_object(), metadata := metadata()}
        | anthropic_response:response()
        | anthropic_body:body()}
    | {error, term()}.
-type api_request() :: #{
    method := method(),
    path := binary(),
    query => query(),
    headers => [anthropic_client:header()],
    body => body(),
    timeout => timeouts(),
    max_retries => non_neg_integer(),
    mode => parsed | with_metadata | raw | lazy,
    limits => anthropic_body:limits(),
    extra_json => #{binary() => json:decode_value()},
    idempotency_key => binary(),
    follow_redirects => boolean()
}.

-type method_options() :: #{
    path := binary(),
    query => query(),
    headers => [anthropic_client:header()],
    body => body(),
    timeout => timeouts(),
    max_retries => non_neg_integer(),
    mode => parsed | with_metadata | raw | lazy,
    limits => anthropic_body:limits(),
    extra_json => #{binary() => json:decode_value()},
    idempotency_key => binary(),
    follow_redirects => boolean()
}.

-type middleware_request() :: #{
    retries_taken := non_neg_integer(),
    method := method(),
    path := binary(),
    query => query(),
    headers => [anthropic_client:header()],
    body => body(),
    timeout => timeouts(),
    max_retries => non_neg_integer(),
    mode => parsed | with_metadata | raw | lazy,
    limits => anthropic_body:limits(),
    extra_json => #{binary() => json:decode_value()},
    idempotency_key => binary(),
    follow_redirects => boolean()
}.

-type request_overrides() :: #{
    method => method(),
    path => binary(),
    query => query(),
    headers => [anthropic_client:header()],
    body => body(),
    timeout => timeouts(),
    max_retries => non_neg_integer(),
    mode => parsed | with_metadata | raw | lazy,
    limits => anthropic_body:limits(),
    extra_json => #{binary() => json:decode_value()},
    idempotency_key => binary(),
    follow_redirects => boolean()
}.

-doc "Validate a buffered request without resolving credentials or performing I/O.".
-spec validate_request(term()) -> {ok, api_request()} | {error, {invalid_option, atom()}}.
validate_request(#{method := Method, path := Path} = Request) when is_binary(Path), Path =/= <<>> ->
    Body = maps:get(body, Request, none),
    Mode = maps:get(mode, Request, parsed),
    Checks = [
        {method, lists:member(Method, [get, delete, post, put, patch])},
        {body, valid_body(Method, Body)},
        {query, valid_pairs(maps:get(query, Request, []), query)},
        {headers, valid_pairs(maps:get(headers, Request, []), header)},
        {mode, lists:member(Mode, [parsed, with_metadata, raw, lazy])},
        {limits,
            anthropic_body:valid_limits(maps:get(limits, Request, #{})) andalso
                (not maps:is_key(limits, Request) orelse Mode =:= raw orelse Mode =:= lazy orelse
                    (is_map(Body) andalso is_map_key(multipart, Body)))},
        {follow_redirects, maps:get(follow_redirects, Request, false) =:= false},
        {idempotency_key, valid_idempotency(Request)},
        {extra_json, valid_extra_json(Request, Body)},
        {timeout, valid_timeout(maps:get(timeout, Request, #{}))},
        {max_retries, valid_ms(maps:get(max_retries, Request, 0))}
    ],
    case [Field || {Field, false} <- Checks] of
        [] -> {ok, merge_extra_json(Request)};
        [Field | _] -> {error, {invalid_option, Field}}
    end;
validate_request(_) ->
    {error, {invalid_option, path}}.

-doc "Validate the deprecated compatibility option without emitting an idempotency header.".
-spec valid_idempotency(api_request()) -> boolean().
valid_idempotency(Request) ->
    case maps:find(idempotency_key, Request) of
        error -> true;
        {ok, Value} -> is_binary(Value) andalso byte_size(Value) > 0
    end.

-doc "Allow extras only when the eventual entity is a JSON object.".
-spec valid_extra_json(api_request(), body()) -> boolean().
valid_extra_json(Request, Body) ->
    case maps:find(extra_json, Request) of
        error ->
            true;
        {ok, Value} when is_map(Value) ->
            lists:all(fun is_binary/1, maps:keys(Value)) andalso
                (Body =:= none orelse
                    (is_map(Body) andalso is_map(maps:get(json, Body, undefined)))) andalso
                maps:get(method, Request) =/= get andalso
                valid_body(post, #{json => Value});
        _ ->
            false
    end.

-doc "Merge explicit extras after the given JSON object, then remove the consumed option.".
-spec merge_extra_json(api_request()) -> api_request().
merge_extra_json(#{extra_json := Extra} = Request) ->
    Base =
        case maps:get(body, Request, none) of
            #{json := Json} -> Json;
            none -> #{}
        end,
    (maps:remove(extra_json, Request))#{body => #{json => maps:merge(Base, Extra)}};
merge_extra_json(Request) ->
    Request.

-doc "Check the body shape and reject GET bodies before I/O.".

-spec valid_body(term(), term()) -> boolean().
valid_body(_, none) ->
    true;
valid_body(get, _) ->
    false;
valid_body(_, #{multipart := [_ | _] = Parts} = Body) ->
    is_list(Parts) andalso map_size(Body) =:= 1;
valid_body(_, #{bytes := Bytes} = Body) ->
    map_size(Body) =:= 1 andalso is_binary(Bytes);
valid_body(_, #{json := Value} = Body) when map_size(Body) =:= 1 ->
    try json:encode(Value) of
        _ -> true
    catch
        error:_ -> false
    end;
valid_body(_, _) ->
    false.

-doc "Validate every query or header entry in the supplied list.".
-spec valid_pairs(term(), query | header) -> boolean().
valid_pairs(Pairs, Kind) when is_list(Pairs) ->
    try
        lists:all(fun(Pair) -> valid_pair(Pair, Kind) end, Pairs)
    catch
        error:function_clause -> false
    end;
valid_pairs(_, _) ->
    false.

-doc "Check UTF-8 query values or HTTP header token and field-value syntax.".
-spec valid_pair(term(), query | header) -> boolean().
valid_pair(#{name := Name, value := Value}, query) ->
    utf8(Name) andalso (Value =:= omit orelse utf8(Value));
valid_pair(#{name := Name, value := Value}, header) when is_binary(Name) ->
    re:run(Name, <<"^[!#$%&'*+.^_`|~0-9A-Za-z-]+\\z">>, [{capture, none}]) =:= match andalso
        not lists:member(string:lowercase(Name), [
            <<"authorization">>,
            <<"x-api-key">>,
            <<"proxy-authorization">>,
            <<"host">>,
            <<"content-length">>,
            <<"transfer-encoding">>
        ]) andalso
        (Value =:= omit orelse
            (is_binary(Value) andalso
                re:run(Value, <<"^[\\x09\\x20-\\x7e]*\\z">>, [{capture, none}]) =:= match));
valid_pair(_, _) ->
    false.

-doc "Check that a binary contains valid UTF-8.".
-spec utf8(term()) -> boolean().
utf8(Value) when is_binary(Value) -> is_list(unicode:characters_to_list(Value));
utf8(_) -> false.

-spec valid_query(term()) -> boolean().
valid_query(Params) -> valid_pairs(Params, query).

-doc "Validate header names and values before merging custom options.".
-spec valid_headers(term()) -> boolean().
valid_headers(Headers) -> valid_pairs(Headers, header).

-doc "Validate arbitrary user input for the ordered list of unary-continuation middleware hooks.".
-spec valid_middleware(term()) -> boolean().
valid_middleware(Hooks) when is_list(Hooks) ->
    try
        lists:all(fun(Hook) -> is_function(Hook, 2) end, Hooks)
    catch
        error:function_clause -> false
    end;
valid_middleware(_) ->
    false.

-doc "Allow only known millisecond timeout fields and undefined total timeout.".
-spec valid_timeout(term()) -> boolean().
valid_timeout(Timeout) when is_map(Timeout) ->
    maps:fold(
        fun
            (total_ms, undefined, Valid) ->
                Valid;
            (Key, Value, Valid) ->
                Valid andalso lists:member(Key, [connect_ms, receive_ms, total_ms]) andalso
                    valid_ms(Value)
        end,
        true,
        Timeout
    );
valid_timeout(_) ->
    false.

-doc "Check the supported range of an Erlang timer value.".
-spec valid_ms(term()) -> boolean().
valid_ms(Value) -> is_integer(Value) andalso Value >= 0 andalso Value =< 4294967295.

-doc "Send a validated buffered request through the shared HTTP transport.".
-spec dispatch(anthropic_client:client(), api_request()) -> dispatch_result().
dispatch(Client, Request) ->
    case validate_request(Request) of
        {ok, Valid} ->
            Requested = anthropic_client:request_total(Client, maps:get(timeout, Valid, #{})),
            with_settings(Client, deadline(Requested), fun(Config) ->
                resolve_dispatch(Config, Valid)
            end);
        {error, _} = Error ->
            Error
    end.

-doc "Fetch a buffered raw body for an internal resource decoder, using the same cancellation and origin checks.".
-spec dispatch_raw(anthropic_client:client(), binary()) -> {ok, binary()} | {error, term()}.
dispatch_raw(Handle, Path) ->
    with_settings(Handle, deadline(anthropic_client:request_total(Handle, #{})), fun(Client) ->
        dispatch_raw_config(Client, Path)
    end).

-doc "Resolve the raw target and reuse the buffered transport path.".
-spec dispatch_raw_config(anthropic_client:config(), binary()) -> {ok, binary()} | {error, term()}.
dispatch_raw_config(Client, Path) ->
    Request = #{
        method => get,
        path => Path,
        max_retries => 0,
        headers => [#{name => <<"accept">>, value => <<"application/binary">>}]
    },
    case resolve_url(maps:get(base_url, Client), binary_to_list(Path)) of
        {ok, Url} ->
            run_dispatch(
                Client#{default_query := []}, Request#{path := list_to_binary(Url)}, internal_raw
            );
        {error, _} = Error ->
            Error
    end.

-doc "Authorize and open an SSE stream within the Client deadline. Stream reads have their own timeout.".
-spec open_stream(anthropic_client:client(), string(), #{atom() | binary() => json:encode_value()}) ->
    {ok, anthropic_stream:stream()} | {error, term()}.
open_stream(Handle, Path, Body) ->
    with_settings(Handle, deadline(anthropic_client:request_total(Handle, #{})), fun(Client) ->
        open_stream_config(Client, Path, Body)
    end).

-doc "Read the verified view and keep settings acquisition within the request budget.".
-spec with_settings(anthropic_client:client(), deadline(), fun(
    (anthropic_client:config()) -> Result
)) ->
    Result | {error, client_closed | timeout}.
with_settings(Handle, Deadline, Use) ->
    Started = erlang:monotonic_time(millisecond),
    case anthropic_client:snapshot(Handle, Deadline) of
        {ok, Config} -> Use(Config#{request_started => Started});
        {error, _} = Error -> Error
    end.

-doc "Compute an absolute monotonic deadline for a duration in milliseconds.".
-spec deadline(undefined | timeout()) -> deadline().
deadline(undefined) -> infinity;
deadline(infinity) -> infinity;
deadline(Ms) -> erlang:monotonic_time(millisecond) + Ms.

-doc "Open a stream using the built-in transport; buffered adapters cannot supply SSE.".
-spec open_stream_config(anthropic_client:config(), string(), #{
    atom() | binary() => json:encode_value()
}) -> {ok, anthropic_stream:stream()} | {error, term()}.
open_stream_config(#{transport := _}, _, _) ->
    {error, {invalid_option, transport}};
open_stream_config(Client, Path, Body) ->
    case resolve_url(maps:get(base_url, Client), Path) of
        {ok, Url} -> open_stream_valid(Client, Url, Body);
        {error, _} = Error -> Error
    end.

-doc "Register an SSE opener so Client close can interrupt credential resolution and stream handoff.".
-spec open_stream_valid(anthropic_client:config(), string(), #{
    atom() | binary() => json:encode_value()
}) ->
    {ok, anthropic_stream:stream()} | {error, term()}.
open_stream_valid(Client, Url, Body) ->
    Timeout = maps:get(timeout, Client, #{}),
    Deadline =
        case maps:get(total_ms, Timeout, undefined) of
            undefined -> infinity;
            Total -> maps:get(request_started, Client) + Total
        end,
    Run = fun(Ref) ->
        Clock = deadline_clock(Deadline),
        Rejected = atomics:new(1, []),
        Request = #{method => post, path => list_to_binary(Url), body => #{json => Body}},
        Retries = maps:get(max_retries, Client),
        Event = #{method => post, request_id => Ref},
        trace(Client, Event#{event => operation_start}, Deadline),
        Outcome = anthropic_retry:run(
            retry_options(Retries, Rejected, Clock),
            Deadline,
            Ref,
            fun(_, Attempt) ->
                ok = atomics:put(Rejected, 1, 0),
                trace(
                    Client,
                    Event#{event => attempt_start, attempt => Attempt},
                    clock_deadline(Clock)
                ),
                Context = #{
                    ref => Ref,
                    clock => Clock,
                    timeout => Timeout,
                    attempt => Attempt,
                    sent => atomics:new(1, []),
                    rejected => Rejected,
                    stream => true,
                    retry_limit => Retries,
                    started => maps:get(request_started, Client)
                },
                Result = run_middleware(maps:get(middleware, Client, []), Client, Request, Context),
                Finish = finish_sse_attempt(Result, Client, Ref),
                trace(
                    Client,
                    Event#{
                        event => attempt_stop,
                        attempt => Attempt,
                        outcome => element(1, Finish),
                        wire => atomics:get(maps:get(sent, Context), 1) =:= 1
                    },
                    clock_deadline(Clock)
                ),
                Finish
            end,
            fun discard_stream/1
        ),
        trace(
            Client,
            Event#{event => operation_stop, outcome => element(1, Outcome)},
            clock_deadline(Clock)
        ),
        Outcome
    end,
    anthropic_client:run(maps:get(client_context, Client), Deadline, Run, fun discard_stream/1).

-doc "Close a stream that opened successfully but was cancelled before being handed to the caller.".
-spec discard_stream({ok, anthropic_stream:stream()} | {error, term()}) -> ok.
discard_stream({ok, Stream}) ->
    _ = anthropic_stream:close(Stream),
    ok;
discard_stream({error, _}) ->
    ok.

-doc "Apply the connect and handoff budgets without reducing the post-handoff read timeout.".
-spec open_sse_attempt(anthropic_client:config(), api_request(), attempt_context()) ->
    attempt_response().
open_sse_attempt(Client, #{method := Method, path := Path} = Request, #{
    ref := Ref, deadline := Deadline, timeout := Timeout, sent := Sent
}) ->
    Headers = apply_request_headers(
        client_headers(Client, [{"accept", "text/event-stream"}]), maps:get(headers, Request, [])
    ),
    Wire = wire_body(binary_to_list(Path), Headers, Method, maps:get(body, Request, none)),
    Connect = maps:get(connect_ms, Timeout, maps:get(connect_timeout, Client)),
    Read = maps:get(receive_ms, Timeout, maps:get(recv_timeout, Client)),
    Remaining = remaining_budget(Deadline),
    Options = #{
        connect => min(Connect, Remaining),
        receive_ms => min(Read, Remaining),
        tls => ssl_opts(Client)
    },
    open_sse_wire(Client, Method, Wire, Options, #{
        ref => Ref, deadline => Deadline, read => Read, sent => Sent
    }).

-doc "Close any discarded wire reader before a retry or middleware short-circuit.".
-spec finish_sse_attempt(attempt_response(), anthropic_client:config(), reference()) ->
    {ok, anthropic_stream:stream()} | {error, term()}.
finish_sse_attempt(Result, Client, Ref) ->
    Opened = erase({sse_reader, Ref}),
    case {Result, Opened} of
        {{ok, {{_, 200, _}, _, {stream, Stream}}}, Stream} when Stream =/= undefined ->
            {ok, Stream};
        _ ->
            case Opened of
                undefined ->
                    sse_fallback(Result, Client, Ref);
                _ ->
                    case anthropic_stream:close(Opened) of
                        ok -> sse_fallback(Result, Client, Ref);
                        {error, _} = Error -> Error
                    end
            end
    end.

-doc "Decode synthetic SSE bytes or normalize an observed opening error.".
-spec sse_fallback(attempt_response(), anthropic_client:config(), reference()) ->
    {ok, anthropic_stream:stream()} | {error, term()}.
sse_fallback({ok, {{_, 200, _}, Headers, Bytes}}, Client, Ref) when is_binary(Bytes) ->
    case proplists:get_value("content-type", Headers) of
        undefined ->
            not_a_stream(Bytes);
        Type ->
            case sse_content_type(Type) of
                ok ->
                    {ok,
                        anthropic_stream:from_bytes(Bytes, #{
                            hook => maps:get(tracing, Client, disabled), ref => Ref
                        })};
                _ ->
                    not_a_stream(Bytes)
            end
    end;
sse_fallback({ok, {{_, _, _}, _, {stream, _}}}, _, _) ->
    {error, {callback_failed, middleware}};
sse_fallback(Result, _, _) ->
    case process_response(Result) of
        {ok, Body} -> {error, {not_a_stream, Body}};
        {error, {invalid_response, Body}} -> {error, {not_a_stream, Body}};
        {error, _} = Error -> Error
    end.

-doc "Preserve the prior result shape when an opening response is not SSE.".
-spec not_a_stream(binary()) -> {error, {not_a_stream, decoded_object() | binary()}}.
not_a_stream(Bytes) ->
    case decode_response_body(Bytes) of
        Value when is_map(Value) -> {error, {not_a_stream, Value}};
        _ -> {error, {not_a_stream, Bytes}}
    end.

-doc "Compute the effective paging target with the same URI and query rules as dispatch.".
-spec resolve_target(anthropic_client:config(), api_request()) ->
    {ok, api_request()} | {error, {invalid_option, atom()}}.
resolve_target(Client, Request) ->
    case validate_request(Request) of
        {ok, #{path := Path} = Valid} ->
            case resolve_url(maps:get(base_url, Client), binary_to_list(Path)) of
                {ok, Url} ->
                    case
                        request_query(
                            Url, maps:get(default_query, Client), maps:get(query, Valid, [])
                        )
                    of
                        {ok, Target} -> {ok, Valid#{path := list_to_binary(Target)}};
                        {error, _} = Error -> Error
                    end;
                {error, _} = Error ->
                    Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Resolve the validated path before applying the ordered query layers.".
-spec resolve_dispatch(anthropic_client:config(), api_request()) -> dispatch_result().
resolve_dispatch(Client, #{path := Path} = Request) ->
    case resolve_url(maps:get(base_url, Client), binary_to_list(Path)) of
        {ok, Target} -> dispatch_query(Client, Request, Target);
        {error, _} = Error -> Error
    end.

-doc "Check query encoding before dispatch while retaining independent layers for middleware.".
-spec dispatch_query(anthropic_client:config(), api_request(), string()) -> dispatch_result().
dispatch_query(Client, Request, Target) ->
    case request_query(Target, maps:get(default_query, Client), maps:get(query, Request, [])) of
        {ok, _} ->
            run_dispatch(
                Client, Request#{path := list_to_binary(Target)}, maps:get(mode, Request, parsed)
            );
        {error, _} = Error ->
            Error
    end.

-doc "Encode the combined URL, default and per-call query while retaining repeated keys.".
-spec request_query(string(), query(), query()) ->
    {ok, string()} | {error, {invalid_option, query}}.
request_query(Target, [], []) ->
    {ok, Target};
request_query(Target, Defaults, Params) ->
    Url = uri_string:parse(Target),
    case uri_string:dissect_query(maps:get(query, Url, "")) of
        Existing when is_list(Existing) ->
            Query = merge_query(merge_query(Existing, Defaults), Params),
            case uri_string:compose_query(Query) of
                Encoded when is_list(Encoded) -> {ok, uri_string:recompose(Url#{query => Encoded})};
                _ -> {error, {invalid_option, query}}
            end;
        _ ->
            {error, {invalid_option, query}}
    end.

-doc "Replace all inherited values for each mentioned key and retain other entries in order.".
-spec merge_query([{string(), string() | true}], query()) -> [{string(), string() | true}].
merge_query(Base, Overlay) ->
    Keys = [unicode:characters_to_list(Name) || #{name := Name} <- Overlay],
    Values = lists:foldl(
        fun
            (#{name := Name, value := omit}, Acc) ->
                Key = unicode:characters_to_list(Name),
                [{K, V} || {K, V} <- Acc, K =/= Key];
            (#{name := Name, value := Value}, Acc) ->
                [{unicode:characters_to_list(Name), unicode:characters_to_list(Value)} | Acc]
        end,
        [],
        Overlay
    ),
    [{K, V} || {K, V} <- Base, not lists:member(K, Keys)] ++ lists:reverse(Values).

-doc "Share retries, credentials, hooks and transport between JSON and buffered raw consumers.".
-spec run_dispatch(
    anthropic_client:config(), api_request(), parsed | with_metadata | raw | lazy | internal_raw
) ->
    dispatch_result() | {ok, binary()}.
run_dispatch(#{transport := _}, _, lazy) ->
    {error, {invalid_option, mode}};
run_dispatch(#{transport := _}, #{body := #{multipart := _}}, _) ->
    {error, {invalid_option, body}};
run_dispatch(Client, #{body := #{multipart := Parts}} = Request, Mode) ->
    Limits = anthropic_http_entity:entity_limits(Client, Request),
    case anthropic_multipart:prepare(Parts, maps:get(max_multipart_bytes, Limits)) of
        {ok, Plan} ->
            anthropic_multipart:with_owner(Plan, fun(Owned) ->
                run_prepared(Client, Request, Mode, Owned)
            end);
        {error, _} = Error ->
            Error
    end;
run_dispatch(Client, Request, Mode) ->
    run_prepared(Client, Request, Mode, undefined).

-doc "Run the validated request with one coordinator and one retry budget.".
-spec run_prepared(
    anthropic_client:config(),
    api_request(),
    parsed | with_metadata | raw | lazy | internal_raw,
    anthropic_multipart:plan() | undefined
) -> dispatch_result() | {ok, binary()}.
run_prepared(Client, #{method := Method, path := Path} = Request, Mode, Upload) ->
    Timeout = maps:merge(maps:get(timeout, Client, #{}), maps:get(timeout, Request, #{})),
    Deadline =
        case maps:get(total_ms, Timeout, undefined) of
            undefined -> infinity;
            Total -> maps:get(request_started, Client) + Total
        end,
    RequestedRetries = maps:get(max_retries, Request, maps:get(max_retries, Client, 2)),
    Retries =
        case Upload =:= undefined orelse anthropic_multipart:replayable(Upload) of
            true -> RequestedRetries;
            false -> 0
        end,
    Run = fun(Ref) ->
        ok = anthropic_multipart:bind_owner(Upload),
        Started = erlang:monotonic_time(millisecond),
        Event = #{method => Method, request_id => Ref},
        trace(Client, Event#{event => operation_start}, Deadline),
        Rejected = atomics:new(1, []),
        Clock = deadline_clock(Deadline),
        RetryOptions = retry_options(Retries, Rejected, Clock),
        Result0 = anthropic_retry:run(
            RetryOptions,
            Deadline,
            Ref,
            fun(_, Attempt) ->
                ok = atomics:put(Rejected, 1, 0),
                trace(Client, Event#{event => attempt_start, attempt => Attempt}, Deadline),
                Sent = atomics:new(1, []),
                Context = #{
                    ref => Ref,
                    clock => Clock,
                    timeout => Timeout,
                    attempt => Attempt,
                    sent => Sent,
                    rejected => Rejected,
                    stream => false,
                    entity_mode => Mode,
                    upload => Upload,
                    upload_body => maps:get(body, Request, none),
                    retry_limit => Retries,
                    started => maps:get(request_started, Client)
                },
                Raw = run_middleware(
                    maps:get(middleware, Client, []),
                    Client,
                    Request#{method := Method, path := Path},
                    Context
                ),
                Outcome = anthropic_http_entity:finish_attempt(
                    Raw,
                    Mode,
                    Ref,
                    anthropic_http_entity:entity_limits(Client, Request),
                    clock_deadline(Clock)
                ),
                trace(
                    Client,
                    Event#{
                        event => attempt_stop,
                        attempt => Attempt,
                        outcome => element(1, Outcome),
                        wire => atomics:get(Sent, 1) =:= 1
                    },
                    Deadline
                ),
                Outcome
            end,
            fun(ResultToDrop) ->
                case Mode of
                    lazy -> anthropic_http_entity:discard_body(ResultToDrop);
                    _ -> ok
                end
            end
        ),
        Result =
            case Upload of
                undefined -> Result0;
                _ -> anthropic_http_entity:finish_upload(Upload, Mode, Result0)
            end,
        trace(
            Client,
            Event#{
                event => operation_stop,
                outcome => element(1, Result),
                elapsed_ms => max(0, erlang:monotonic_time(millisecond) - Started)
            },
            Deadline
        ),
        Result
    end,
    Identity = maps:get(client_context, Client),
    case Mode of
        lazy ->
            anthropic_client:run(Identity, Deadline, Run, fun anthropic_http_entity:discard_body/1);
        _ ->
            anthropic_client:run_buffered(Identity, Deadline, Run)
    end.

-type attempt_context() :: #{
    ref := reference(),
    deadline => deadline(),
    clock := atomics:atomics_ref(),
    stream := boolean(),
    entity_mode => parsed | with_metadata | raw | lazy | internal_raw,
    upload => anthropic_multipart:plan() | undefined,
    upload_body => body(),
    retry_limit := non_neg_integer(),
    started := integer(),
    timeout := timeouts(),
    attempt := non_neg_integer(),
    sent := atomics:atomics_ref(),
    rejected := atomics:atomics_ref()
}.

-doc "Share one mutable deadline between middleware, transport and retry decisions.".
-spec deadline_clock(deadline()) -> atomics:atomics_ref().
deadline_clock(Deadline) ->
    Clock = atomics:new(1, []),
    ok = atomics:put(Clock, 1, min(Deadline, ?NO_DEADLINE)),
    Clock.

-doc "Read the current absolute operation deadline.".
-spec clock_deadline(atomics:atomics_ref()) -> deadline().
clock_deadline(Clock) ->
    case atomics:get(Clock, 1) of
        ?NO_DEADLINE -> infinity;
        Limit -> Limit
    end.

-doc "Read both the mutable deadline and provider rejection flag in the retry loop.".
-spec retry_options(non_neg_integer(), atomics:atomics_ref(), atomics:atomics_ref()) ->
    #{
        max_retries := non_neg_integer(),
        retry_first_401 := fun(() -> boolean()),
        read_deadline := fun(() -> deadline())
    }.
retry_options(Retries, Rejected, Clock) ->
    #{
        max_retries => Retries,
        retry_first_401 => fun() -> atomics:get(Rejected, 1) =:= 1 end,
        read_deadline => fun() -> clock_deadline(Clock) end
    }.

-doc "Compute the remaining budget from one monotonic clock.".
-spec remaining_budget(deadline()) -> timeout().
remaining_budget(infinity) -> infinity;
remaining_budget(Limit) -> max(0, Limit - erlang:monotonic_time(millisecond)).

-doc "Run one middleware continuation per attempt and revalidate every changed request before I/O.".
-spec run_middleware([middleware()], anthropic_client:config(), api_request(), attempt_context()) ->
    attempt_response().
run_middleware([], Client, #{path := Path} = Request, #{clock := Clock} = Context) ->
    case
        request_query(
            binary_to_list(Path), maps:get(default_query, Client), maps:get(query, Request, [])
        )
    of
        {ok, Url} ->
            authorized_attempt(Client, Request#{path := list_to_binary(Url)}, Context#{
                deadline => clock_deadline(Clock)
            });
        {error, _} = Error ->
            Error
    end;
run_middleware(
    [Hook | Rest], Client, Request, #{ref := Ref, clock := Clock, attempt := Attempt} = Context
) ->
    View = Request#{retries_taken => Attempt},
    Next = fun(Changed) -> middleware_result(middleware_next(Rest, Client, Changed, Context)) end,
    case
        anthropic_callback:run_next(
            Ref, fun() -> clock_deadline(Clock) end, fun(CallNext) -> Hook(View, CallNext) end, Next
        )
    of
        {ok, {ok, #{status := Status, headers := Headers, body := Body}}} when
            is_integer(Status),
            Status >= 100,
            Status =< 599,
            is_list(Headers),
            (is_binary(Body) orelse
                (tuple_size(Body) =:= 2 andalso
                    (element(1, Body) =:= stream orelse element(1, Body) =:= body)))
        ->
            middleware_wire(Status, Headers, Body);
        {ok, {error, _} = Error} ->
            Error;
        {error, Reason} = Error when Reason =:= cancelled; Reason =:= timeout ->
            Error;
        _ ->
            {error, {callback_failed, middleware}}
    end.

-doc "Resolve credentials only after query encoding and observe real provider-token rejection.".
-spec authorized_attempt(anthropic_client:config(), api_request(), attempt_context()) ->
    attempt_response().
authorized_attempt(Client, Request, #{ref := Ref, deadline := Deadline} = Context) ->
    case anthropic_client:authorize(Client, Ref, Deadline) of
        {ok, Authorized} ->
            case authorized_wire(Authorized, Request, Context) of
                {ok, {{_, 401, _}, _, _}} = Response ->
                    reject_credential(Authorized, Context),
                    Response;
                Response ->
                    Response
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Select the buffered or streaming transport after request preparation.".
-spec authorized_wire(anthropic_client:config(), api_request(), attempt_context()) ->
    attempt_response().
authorized_wire(Client, Request, #{stream := true} = Context) ->
    open_sse_attempt(Client, Request, Context);
authorized_wire(Client, Request, Context) ->
    buffered_attempt(Client, Request, Context).

-doc "Record a real provider-token rejection before middleware or retry policy sees the result.".
-spec reject_credential(anthropic_client:config(), attempt_context()) -> ok.
reject_credential(Client, #{ref := Ref, deadline := Deadline, rejected := Rejected}) ->
    case anthropic_client:reject_token(Client, Ref, Deadline) of
        true -> atomics:put(Rejected, 1, 1);
        false -> ok
    end.

-doc "Expose status, repeated headers and bytes to middleware in a typed map.".
-spec middleware_result(attempt_response()) -> middleware_result().
middleware_result({ok, {{_, Status, _}, Headers, Body}}) ->
    {ok, #{
        status => Status,
        headers => [
            #{name => list_to_binary(Name), value => list_to_binary(Value)}
         || {Name, Value} <- Headers
        ],
        body => Body
    }};
middleware_result({error, _} = Error) ->
    Error.

-doc "Reject malformed callback response headers before converting to the HTTP decoder input.".
-spec middleware_wire(
    100..599,
    [anthropic_transport_adapter:field()],
    binary() | {stream, anthropic_stream:stream()} | {body, anthropic_body:body()}
) ->
    attempt_response().
middleware_wire(Status, Headers, Body) ->
    case
        lists:all(
            fun
                (#{name := Name, value := Value}) -> is_binary(Name) andalso is_binary(Value);
                (_) -> false
            end,
            Headers
        )
    of
        true ->
            {ok, {
                {"HTTP/1.1", Status, ""},
                [
                    {binary_to_list(string:lowercase(Name)), binary_to_list(Value)}
                 || #{name := Name, value := Value} <- Headers
                ],
                Body
            }};
        false ->
            {error, {callback_failed, middleware}}
    end.

-doc "Resolve a rewritten URI against the original client before continuing to another hook or wire.".
-spec middleware_next([middleware()], anthropic_client:config(), term(), attempt_context()) ->
    attempt_response().
middleware_next(Rest, Client, Changed, #{retry_limit := Limit} = Context) ->
    case validate_request(Changed) of
        {ok, #{path := Path} = Valid} ->
            case resolve_url(maps:get(base_url, Client), binary_to_list(Path)) of
                {ok, Url} ->
                    case
                        request_query(
                            Url, maps:get(default_query, Client), maps:get(query, Valid, [])
                        )
                    of
                        {ok, _} ->
                            case maps:get(max_retries, Valid, Limit) =:= Limit of
                                true ->
                                    Updated = middleware_timeout(Valid, Context),
                                    run_middleware(
                                        Rest, Client, Valid#{path := list_to_binary(Url)}, Updated
                                    );
                                false ->
                                    {error, {invalid_option, max_retries}}
                            end;
                        {error, _} = Error ->
                            Error
                    end;
                {error, _} = Error ->
                    Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Apply changed phases and shorten the shared total from the original operation start.".
-spec middleware_timeout(api_request(), attempt_context()) -> attempt_context().
middleware_timeout(Request, #{timeout := Old, clock := Clock, started := Started} = Context) ->
    New = maps:get(timeout, Request, #{}),
    case maps:get(total_ms, New, undefined) of
        undefined -> ok;
        Total -> ok = atomics:put(Clock, 1, min(atomics:get(Clock, 1), Started + Total))
    end,
    Context#{timeout := maps:merge(Old, New)}.

-doc "Call the optional trace hook with only SDK operation metadata, ignoring callback exceptions.".
-spec trace(anthropic_client:config(), trace_event(), deadline()) -> ok.
trace(#{tracing := Hook}, #{request_id := Ref} = Event, Deadline) when is_function(Hook, 1) ->
    case anthropic_callback:run(Ref, min(Deadline, deadline(100)), fun() -> Hook(Event) end) of
        {error, cancelled} ->
            self() ! {anthropic_cancel, Ref},
            ok;
        _ ->
            ok
    end;
trace(_, _, _) ->
    ok.

-doc "Recheck deadline and cancellation after resolving credentials and before dispatching bytes.".
-spec buffered_attempt(anthropic_client:config(), api_request(), attempt_context()) ->
    attempt_response().
buffered_attempt(
    Client,
    #{method := Method, path := Path} = Request,
    #{ref := Ref, deadline := Deadline, timeout := Timeout, sent := Sent} = Context
) ->
    case anthropic_callback:check(Ref, Deadline) of
        ok ->
            Initial = apply_request_headers(
                client_headers(Client, []), maps:get(headers, Request, [])
            ),
            Headers =
                case maps:get(entity_mode, Context, parsed) of
                    Mode when Mode =:= raw; Mode =:= lazy ->
                        [
                            {"accept-encoding", "identity"}
                            | proplists:delete("accept-encoding", Initial)
                        ];
                    _ ->
                        Initial
                end,
            Wire = attempt_wire(Path, Headers, Method, Request, Context),
            Remaining =
                case Deadline of
                    infinity -> infinity;
                    _ -> max(0, Deadline - erlang:monotonic_time(millisecond))
                end,
            Connect = maps:get(connect_ms, Timeout, maps:get(connect_timeout, Client)),
            Receive = maps:get(receive_ms, Timeout, maps:get(recv_timeout, Client)),
            Options = #{
                connect => min(Connect, Remaining),
                receive_ms => min(Receive, Remaining),
                tls => ssl_opts(Client)
            },
            case Wire of
                {error, _} = Error ->
                    Error;
                _ ->
                    send_selected(Client, Method, Wire, Context#{sent := Sent}, #{
                        options => Options, request => Request
                    })
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Prepare a multipart head while preventing middleware from replacing acquired resources.".
-spec attempt_wire(binary(), header_fields(), method(), api_request(), attempt_context()) ->
    request() | {error, {invalid_option, body}}.
attempt_wire(Path, Headers, _, #{body := Body}, #{upload := Plan, upload_body := Body}) when
    Plan =/= undefined
->
    Clean = proplists:delete(
        "content-length",
        proplists:delete(
            "transfer-encoding",
            proplists:delete("content-type", Headers)
        )
    ),
    {binary_to_list(Path), Clean, binary_to_list(anthropic_multipart:content_type(Plan)), <<>>};
attempt_wire(_, _, _, #{body := #{multipart := _}}, _) ->
    {error, {invalid_option, body}};
attempt_wire(_, _, _, _, #{upload := Plan}) when Plan =/= undefined ->
    {error, {invalid_option, body}};
attempt_wire(Path, Headers, Method, Request, _) ->
    wire_body(binary_to_list(Path), Headers, Method, maps:get(body, Request, none)).

-type wire_exchange() :: #{options := http_options(), request := api_request()}.

-doc "Choose the native transport path for this request and response mode.".
-spec send_selected(
    anthropic_client:config(), method(), request(), attempt_context(), wire_exchange()
) ->
    attempt_response().
send_selected(Client, Method, Wire, #{upload := Plan} = Context, Exchange) when
    Plan =/= undefined
->
    send_upload(Client, Method, Wire, Context, Exchange);
send_selected(#{transport := _}, _, _, #{entity_mode := lazy}, _) ->
    {error, {invalid_option, mode}};
send_selected(#{transport := _} = Client, Method, Wire, Context, #{options := Options}) ->
    send_attempt(Client, Method, Wire, Options, Context);
send_selected(Client, Method, Wire, #{entity_mode := Mode} = Context, Exchange) when
    Mode =:= raw; Mode =:= lazy
->
    open_entity(Client, Method, Wire, Context, Exchange);
send_selected(Client, Method, Wire, Context, #{options := Options}) ->
    send_attempt(Client, Method, Wire, Options, Context).

-doc "Send through the selected adapter or the leased Gun connection.".
-spec send_attempt(
    anthropic_client:config(), method(), request(), http_options(), attempt_context()
) -> wire_response().
send_attempt(#{transport := Adapter}, Method, Wire, _, #{
    deadline := Deadline, ref := Ref, attempt := Number, sent := Sent
}) ->
    {Url, Headers, Body} =
        case Wire of
            {Target, Fields} ->
                {Target, Fields, <<>>};
            {Target, Fields, Type, Data} ->
                {Target, [{"content-type", Type} | Fields], iolist_to_binary(Data)}
        end,
    Request = #{
        method => Method,
        url => list_to_binary(Url),
        body => Body,
        owner => self(),
        ref => Ref,
        headers => [#{name => list_to_binary(K), value => list_to_binary(V)} || {K, V} <- Headers],
        attempt => Number,
        deadline_ms =>
            case Deadline of
                infinity -> undefined;
                _ -> Deadline
            end
    },
    ok = atomics:put(Sent, 1, 1),
    case anthropic_transport_adapter:request(Adapter, Request, Ref, Deadline) of
        {ok, #{status := Status, headers := Repeated, body := Bytes}} ->
            {ok, {
                {"HTTP/1.1", Status, ""},
                [
                    {binary_to_list(string:lowercase(K)), binary_to_list(V)}
                 || #{name := K, value := V} <- Repeated
                ],
                Bytes
            }};
        {error, _} = Error ->
            Error
    end;
send_attempt(Client, Method, Wire, Options, #{ref := Ref, deadline := Deadline, sent := Sent}) ->
    case
        start_wire(Client, Method, Wire, Options, #{ref => Ref, deadline => Deadline, sent => Sent})
    of
        {ok, Handle} ->
            collect_response(Handle, min(deadline(maps:get(receive_ms, Options)), Deadline));
        {error, _} = Error ->
            Error
    end.

-doc "Replace case-insensitive inherited fields and retain repeated surviving call values.".
-spec apply_request_headers([{string(), string()}], [anthropic_client:header()]) ->
    [{string(), string()}].
apply_request_headers(Base, Headers) ->
    Keys = [binary_to_list(string:lowercase(Name)) || #{name := Name} <- Headers],
    Existing = [
        {Name, Value}
     || {Name, Value} <- Base, not lists:member(string:lowercase(Name), Keys)
    ],
    Effective = lists:foldl(
        fun
            (#{name := Name, value := omit}, Acc) ->
                Lower = binary_to_list(string:lowercase(Name)),
                [{Key, Value} || {Key, Value} <- Acc, Key =/= Lower];
            (#{name := Name, value := Value}, Acc) ->
                [{binary_to_list(string:lowercase(Name)), binary_to_list(Value)} | Acc]
        end,
        [],
        Headers
    ),
    Existing ++ lists:reverse(Effective).

-doc "Encode a body and move Content-Type into the HTTP client tuple.".
-spec wire_body(string(), header_fields(), method(), body()) -> request().
wire_body(Url, Headers, Method, none) when Method =:= get; Method =:= delete ->
    {Url, Headers};
wire_body(Url, Headers, _, Body) ->
    {Type, Content} =
        case Body of
            none -> {"application/octet-stream", <<>>};
            #{bytes := Bytes} -> {"application/octet-stream", Bytes};
            #{json := Json} -> {"application/json", json:encode(Json)}
        end,
    {Url, proplists:delete("content-type", Headers),
        proplists:get_value("content-type", Headers, Type), Content}.

-doc "Preserve parsed results, optionally attaching observed status and repeated headers.".
-spec buffered_result(wire_response(), parsed | with_metadata | internal_raw) ->
    dispatch_result() | {ok, binary()}.
buffered_result({ok, {{_, Status, _}, _, Body}}, internal_raw) when Status >= 200, Status =< 299 ->
    {ok, Body};
buffered_result({ok, {{_, Status, _}, Headers, _}} = Result, with_metadata) ->
    case process_response(Result) of
        {ok, Value} ->
            Fields = [
                #{name => list_to_binary(Name), value => list_to_binary(Header)}
             || {Name, Header} <- Headers
            ],
            Meta = #{status => Status, headers => Fields},
            Metadata =
                case proplists:get_value("request-id", Headers) of
                    undefined -> Meta;
                    Id -> Meta#{request_id => list_to_binary(Id)}
                end,
            {ok, #{value => Value, metadata => Metadata}};
        {error, {http_error, Details}} ->
            {error, {http_error, Details#{class => status_class(Status)}}};
        {error, _} = Error ->
            Error
    end;
buffered_result(Result, _) ->
    process_response(Result).

-doc "Map the pinned SDK's generic status classes while retaining the service error body.".
-spec status_class(integer()) -> atom().
status_class(400) -> bad_request;
status_class(401) -> authentication;
status_class(402) -> payment_required;
status_class(403) -> permission_denied;
status_class(404) -> not_found;
status_class(408) -> request_timeout;
status_class(409) -> conflict;
status_class(412) -> precondition_failed;
status_class(413) -> content_too_large;
status_class(422) -> unprocessable_entity;
status_class(429) -> rate_limit;
status_class(431) -> request_header_fields_too_large;
status_class(499) -> client_closed_request;
status_class(501) -> http_not_implemented;
status_class(503) -> service_unavailable;
status_class(504) -> gateway_timeout;
status_class(529) -> overloaded;
status_class(Status) when Status >= 500 -> internal_server;
status_class(_) -> api_status.

-doc "The normalized request tuple; without `ContentType` and `Body` for `get` and `delete`.".
-type request() ::
    {Url :: string(), Headers :: [{string(), string()}]}
    | {
        Url :: string(),
        Headers :: [{string(), string()}],
        ContentType :: string(),
        Body :: iodata()
    }.

-doc "Build default headers and append the selected authentication header.".
-spec client_headers(anthropic_client:config(), header_fields()) -> header_fields().
client_headers(#{version := Version} = Client, ExtraHeaders) ->
    Platform = [
        {binary_to_list(K), binary_to_list(V)}
     || #{name := K, value := V} <- anthropic_client:platform_headers(Client)
    ],
    merge_headers(
        [{"anthropic-version", Version} | optional_headers(Client)] ++ Platform,
        anthropic_client:default_headers(Client),
        ExtraHeaders
    ) ++ [anthropic_client:auth_header(Client)].

-doc "Apply per-call headers over client defaults, preserving explicit omissions.".
-spec merge_headers([{string(), string()}], [anthropic_client:header()], [{string(), string()}]) ->
    [{string(), string()}].
merge_headers(Builtin, Defaults, Extra) ->
    ExtraNames = [string:lowercase(Name) || {Name, _} <- Extra],
    DefaultNames = [binary_to_list(Name) || #{name := Name} <- Defaults],
    [
        {Name, Value}
     || {Name, Value} <- Builtin,
        not lists:member(Name, DefaultNames ++ ExtraNames)
    ] ++
        [
            {binary_to_list(Name), binary_to_list(Value)}
         || #{name := Name, value := Value} <- Defaults,
            is_binary(Value),
            not lists:member(binary_to_list(Name), ExtraNames)
        ] ++ Extra.

-doc "Resolve a request target under the base path and reject a different origin or unsafe URI.".
-spec resolve_url(string(), string()) -> {ok, string()} | {error, {invalid_option, path}}.
resolve_url(Base, Endpoint) ->
    BaseParts = uri_string:parse(Base),
    case uri_string:parse(Endpoint) of
        #{scheme := _, host := _} = Target ->
            case safe_target(Target) andalso origin(BaseParts) =:= origin(Target) of
                true -> {ok, Endpoint};
                false -> {error, {invalid_option, path}}
            end;
        Target when is_map(Target) ->
            case
                safe_target(Target) andalso not maps:is_key(host, Target) andalso
                    not maps:is_key(scheme, Target)
            of
                true ->
                    {ok,
                        string:trim(Base, trailing, "/") ++ "/" ++
                            string:trim(Endpoint, leading, "/")};
                false ->
                    {error, {invalid_option, path}}
            end;
        _ ->
            {error, {invalid_option, path}}
    end.

-doc "Reject URI user info and fragments before building an authenticated request.".
-spec safe_target(uri_string:uri_map()) -> boolean().
safe_target(Target) ->
    not maps:is_key(userinfo, Target) andalso not maps:is_key(fragment, Target).

-doc "Compare origins by lower-case scheme and host and effective port.".
-spec origin(#{scheme := string(), host := string(), port => inet:port_number()}) ->
    {string(), string(), integer()}.
origin(#{scheme := Scheme, host := Host} = Url) ->
    Protocol = string:lowercase(Scheme),
    DefaultPort =
        case Protocol of
            "https" -> 443;
            _ -> 80
        end,
    {Protocol, string:lowercase(Host), maps:get(port, Url, DefaultPort)}.

-doc "Load trust only for Gun HTTPS. Injected adapters manage their own TLS.".
-spec ssl_opts(anthropic_client:config()) -> [ssl:tls_client_option()].
ssl_opts(#{transport := _}) ->
    [];
ssl_opts(#{base_url := "http://" ++ _}) ->
    [];
ssl_opts(Client) ->
    Trust =
        case maps:get(cacertfile, Client, undefined) of
            [_ | _] = File -> {cacertfile, File};
            _ -> {cacerts, public_key:cacerts_get()}
        end,
    [
        Trust,
        {customize_hostname_check, [{match_fun, public_key:pkix_verify_hostname_match_fun(https)}]}
    ].

-doc "Headers set from client keys; a key that is missing or `\"\"` adds no header.".
-spec optional_headers(Client :: anthropic_client:config()) -> [{string(), string()}].
optional_headers(Client) ->
    [
        {Header, Value}
     || {Key, Header} <- [
            {anthropic_user_profile_id, "anthropic-user-profile-id"},
            {anthropic_workspace_id, "anthropic-workspace-id"}
        ],
        Value <- [maps:get(Key, Client, "")],
        Value =/= ""
    ].

-doc """
Decodes the body of a wire response.

Takes the `{ok, {{HttpVersion, Code, Reason}, Headers, Body}}` result of
the wire response and returns:

  * `{ok, DecodedBody}` for a 2xx status code whose body is a JSON object;
  * `{error, {invalid_response, Body}}` for a 2xx status code whose body is
    empty, is not JSON or is JSON other than an object, for example the HTML
    page of a proxy. `Body` is the raw binary;
  * `{error, {http_error, #{status, request_id, headers, body}}}` for any other
    status. `request_id` is the `request-id` response header (or `undefined`);
    `headers` are all the response headers, names in lowercase; `body` is
    the decoded JSON error, or the raw binary when it is not JSON;
  * `{error, Reason}` when the transport failed.
""".
-spec process_response(
    {ok, {
        {HttpVersion :: string(), Code :: integer(), Reason :: string()},
        Headers :: [{string(), string()}],
        Body :: binary()
    }}
    | {error, term()}
) ->
    {ok, map()}
    | {error, {invalid_response, binary()}}
    | {error,
        {http_error, #{
            status := integer(),
            request_id := string() | undefined,
            headers := [{string(), string()}],
            body := json:decode_value() | binary()
        }}}
    | {error, term()}.
process_response({ok, {{_, Code, _}, _, Body}}) when Code >= 200, Code =< 299 ->
    case decode_response_body(Body) of
        Decoded when is_map(Decoded) -> {ok, Decoded};
        _ -> {error, {invalid_response, Body}}
    end;
process_response({ok, {{_, Code, _}, Headers, Body}}) ->
    {error,
        {http_error, #{
            status => Code,
            request_id => proplists:get_value("request-id", Headers),
            headers => Headers,
            body => decode_response_body(Body)
        }}};
process_response({error, Reason}) ->
    {error, Reason}.

%% ===================
%% Internal functions
%% ===================

-doc "Decodes a response body; a body that is not JSON is returned as is.".
-spec decode_response_body(binary()) -> json:decode_value() | binary().
decode_response_body(Body) ->
    try
        json:decode(Body)
    catch
        error:_ -> Body
    end.

-type wire_budget() :: #{
    ref := reference(),
    deadline := deadline(),
    sent := atomics:atomics_ref(),
    gate => atomics:atomics_ref(),
    upload => boolean()
}.
-type wire_headers() :: {headers, fin | nofin, integer(), header_fields()}.
-type wire_event() :: wire_headers() | {data, fin | nofin, binary()} | {error, term()}.

-doc "Acquire a route lease, send one request, and register its Gun stream for cancellation.".
-spec start_wire(anthropic_client:config(), method(), request(), http_options(), wire_budget()) ->
    {ok, stream_handle()} | {error, term()}.
start_wire(
    #{client_context := Identity} = Client,
    Method,
    Wire,
    Options,
    #{ref := Operation, deadline := Deadline} = Budget
) ->
    {Url, Fields, Body} = outbound(Wire),
    #{scheme := Scheme, host := Host} = Parsed = uri_string:parse(Url),
    DefaultPort =
        case Scheme of
            <<"https">> -> 443;
            <<"http">> -> 80
        end,
    Port = maps:get(port, Parsed, DefaultPort),
    Origin = uri_string:recompose(#{
        scheme => Scheme, host => string:lowercase(Host), port => Port, path => <<>>
    }),
    Ref = make_ref(),
    Route = #{
        url => Origin,
        protocols => maps:get(protocols, Client, [http]),
        tls_opts => maps:get(tls, Options),
        connect_ms => maps:get(connect, Options)
    },
    case anthropic_client:control(Identity, {acquire, Ref, Operation, Route, Deadline}, Deadline) of
        {ok, #{gun := Gun, protocol := Protocol}} ->
            case anthropic_callback:check(Operation, Deadline) of
                ok ->
                    Target = uri_string:recompose(maps:with([path, query], Parsed)),
                    Owner = self(),
                    Delivery = alias(),
                    Relay = spawn(fun() -> wire_relay(monitor(process, Owner), Delivery) end),
                    Stream = anthropic_http_entity:start_stream(
                        Gun,
                        Method,
                        Target,
                        Fields,
                        (maps:with([sent, gate, upload], Budget))#{entity => Body, relay => Relay}
                    ),
                    Handle = #{
                        identity => Identity,
                        lease => Ref,
                        gun => Gun,
                        stream => Stream,
                        protocol => Protocol,
                        owner => self(),
                        operation => Operation,
                        relay => Relay,
                        delivery => Delivery
                    },
                    Guarded = maps:merge(Handle, maps:with([gate], Budget)),
                    case anthropic_client:control(Identity, {stream, Ref, Stream}, Deadline) of
                        ok ->
                            {ok, Guarded};
                        {error, _} = Error ->
                            _ = close_stream(Guarded),
                            Error
                    end;
                {error, _} = Error ->
                    _ = anthropic_client:control(Identity, {checkin, Ref, false}, infinity),
                    Error
            end;
        {error, _} = Error ->
            #{coordinator := Coordinator, context := Context} = Identity,
            gen_server:cast(Coordinator, {Context, {abandon_lease, Ref}}),
            Error
    end.

-doc "Separate the absolute target, request headers and buffered bytes.".
-spec outbound(request()) -> {binary(), [{binary(), binary()}], iodata()}.
outbound({Url, Headers}) ->
    {list_to_binary(Url), [{list_to_binary(K), list_to_binary(V)} || {K, V} <- Headers], <<>>};
outbound({Url, Headers, Type, Body}) ->
    {Target, Fields, _} = outbound({Url, [{"content-type", Type} | Headers]}),
    {Target, Fields, Body}.

-doc "Wait for the initial response, then collect its body while retaining duplicate headers.".
-spec collect_response(stream_handle(), deadline()) -> wire_response().
collect_response(Handle, Deadline) ->
    finish_response(Handle, Deadline, wire_event(Handle, Deadline)).

-doc "Collect a buffered body from already-observed response headers.".
-spec finish_response(stream_handle(), deadline(), wire_event()) -> wire_response().
finish_response(Handle, _, {headers, fin, Code, Headers}) ->
    complete(Handle, Code, Headers, <<>>);
finish_response(Handle, Deadline, {headers, nofin, Code, Headers}) ->
    collect_body(Handle, Deadline, Code, Headers, []);
finish_response(Handle, _, {error, _} = Error) ->
    failed_wire(Handle, Error);
finish_response(Handle, _, _) ->
    failed_wire(Handle, {error, invalid_response}).

-doc "Drain one flow-controlled Gun body and release its lease at the terminal event.".
-spec collect_body(stream_handle(), deadline(), integer(), header_fields(), [binary()]) ->
    wire_response().
collect_body(Handle, Deadline, Code, Headers, Acc) ->
    pull_wire(Handle),
    case wire_event(Handle, Deadline) of
        {data, fin, Chunk} ->
            complete(Handle, Code, Headers, iolist_to_binary(lists:reverse([Chunk | Acc])));
        {data, nofin, Chunk} ->
            more(Handle),
            collect_body(Handle, Deadline, Code, Headers, [Chunk | Acc]);
        {error, _} = Error ->
            failed_wire(Handle, Error);
        _ ->
            failed_wire(Handle, {error, invalid_response})
    end.

-doc "Read one Gun event tagged with the current connection and stream identities.".
-spec wire_event(stream_handle(), deadline()) -> wire_event().
wire_event(
    #{gun := Gun, stream := Stream, lease := Lease, operation := Operation} = Handle, Deadline
) ->
    Wait =
        case Deadline of
            infinity -> infinity;
            _ -> max(0, Deadline - erlang:monotonic_time(millisecond))
        end,
    receive
        {gun_response, Gun, Stream, Fin, Status, Headers} ->
            {headers, Fin, Status, [{binary_to_list(K), binary_to_list(V)} || {K, V} <- Headers]};
        {gun_data, Gun, Stream, Fin, Data} ->
            {data, Fin, Data};
        {gun_trailers, Gun, Stream, _} ->
            {data, fin, <<>>};
        {gun_error, Gun, Stream, Reason} when Reason =:= closing; element(1, Reason) =:= goaway ->
            _ = anthropic_client:control(maps:get(identity, Handle), {draining, Lease}, infinity),
            {error, connection_failed};
        {gun_error, Gun, Stream, Closed} when Closed =:= closed; element(1, Closed) =:= closed ->
            {error, socket_closed_remotely};
        {gun_error, Gun, Stream, sdk_buffer_overflow} ->
            {error, buffer_overflow};
        {gun_error, Gun, Stream, _} ->
            {error, connection_failed};
        {gun_error, Gun, _} ->
            {error, connection_failed};
        {anthropic_connection_down, Lease} ->
            {error, socket_closed_remotely};
        {anthropic_cancel, Operation} ->
            {error, cancelled}
    after Wait ->
        {error, timeout}
    end.

-doc "Allow Gun to deliver the next data item only after consumption of the preceding one.".
-spec more(stream_handle()) -> ok.
more(#{gun := Gun, stream := Stream}) -> gun:update_flow(Gun, Stream, 1).

-doc "Check in a completed lease and return the response in the existing SDK wire shape.".
-spec complete(stream_handle(), integer(), header_fields(), binary()) ->
    wire_success() | {error, cleanup_timeout}.
complete(#{protocol := Protocol} = Handle, Code, Headers, Body) ->
    case checkin(Handle, true) of
        ok -> wire_success(Protocol, Code, Headers, Body);
        {error, _} = Error -> Error
    end.

-doc "Construct the response only once its completed lease has been released.".
-spec wire_success(http | http2, integer(), header_fields(), binary()) -> wire_success().
wire_success(Protocol, Code, Headers, Body) ->
    {ok, {{anthropic_http_entity:version(Protocol), Code, ""}, Headers, Body}}.

-doc "Retire or cancel an incomplete lease without replacing the original response error.".
-type failed_reason() ::
    cancelled
    | connection_failed
    | invalid_response
    | socket_closed_remotely
    | timeout
    | {invalid_content_type, string()}.
-spec failed_wire(stream_handle(), {error, Reason}) ->
    {error, Reason | {callback_failed, transport_cleanup}}
when
    Reason :: failed_reason().
failed_wire(Handle, Error) ->
    case close_stream(Handle) of
        ok -> Error;
        {error, _} -> {error, {callback_failed, transport_cleanup}}
    end.

-doc "Open an SSE response and retain the lease after the initial request hands off.".
-spec open_sse_wire(
    anthropic_client:config(),
    method(),
    request(),
    http_options(),
    #{ref := reference(), deadline := deadline(), read := timeout(), sent := atomics:atomics_ref()}
) ->
    attempt_response().
open_sse_wire(
    Client, Method, Wire, Options, #{ref := Ref, deadline := Deadline, read := Read} = Budget
) ->
    case start_wire(Client, Method, Wire, Options, maps:remove(read, Budget)) of
        {ok, Handle} ->
            End = min(deadline(maps:get(receive_ms, Options)), Deadline),
            case wire_event(Handle, End) of
                {headers, nofin, 200, Headers} ->
                    case sse_content_type(proplists:get_value("content-type", Headers)) of
                        ok ->
                            Observer = #{hook => maps:get(tracing, Client, disabled), ref => Ref},
                            Stream = anthropic_stream:from_wire(Handle, Read, Observer),
                            _ = put({sse_reader, Ref}, Stream),
                            {ok, {{"HTTP/1.1", 200, ""}, Headers, {stream, Stream}}};
                        {error, _} = Error ->
                            failed_wire(Handle, Error)
                    end;
                Event ->
                    finish_response(Handle, End, Event)
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Accept absent SSE content type or text/event-stream with optional parameters.".
-spec sse_content_type(string() | undefined) -> ok | {error, {invalid_content_type, string()}}.
sse_content_type(undefined) ->
    ok;
sse_content_type(Value) ->
    [Type | _] = string:split(Value, ";"),
    case string:lowercase(string:trim(Type)) of
        "text/event-stream" -> ok;
        _ -> {error, {invalid_content_type, Value}}
    end.

-doc "Read available SSE bytes and keep the connection lease until EOF or explicit close.".
-spec read_stream(stream_handle(), timeout()) -> {chunk | final, binary()} | {error, term()}.
read_stream(#{owner := Owner} = Handle, Timeout) when Owner =:= self() ->
    pull_wire(Handle),
    case wire_event(Handle, deadline(Timeout)) of
        {data, fin, Bytes} ->
            case checkin(Handle, true) of
                ok -> {final, Bytes};
                {error, _} = Error -> Error
            end;
        {data, nofin, Bytes} ->
            more(Handle),
            {chunk, Bytes};
        {error, _} = Error ->
            failed_wire(Handle, Error);
        _ ->
            failed_wire(Handle, {error, invalid_response})
    end;
read_stream(_, _) ->
    {error, invalid_stream_owner}.

-doc "Cancel an owned SSE lease and confirm its release through the coordinator.".
-spec close_stream(stream_handle()) -> ok | {error, cleanup_timeout | invalid_stream_owner}.
close_stream(#{owner := Owner} = Handle) when Owner =:= self() ->
    case checkin(Handle, false) of
        ok -> ok;
        _ -> {error, cleanup_timeout}
    end;
close_stream(_) ->
    {error, invalid_stream_owner}.

-doc "Send the lease's terminal status and flush already-delivered matching stream messages.".
-spec checkin(stream_handle(), boolean()) -> ok | {error, cleanup_timeout}.
checkin(
    #{
        identity := Identity,
        lease := Lease,
        gun := Gun,
        stream := Stream,
        relay := Relay,
        delivery := Delivery
    } = Handle,
    ResponseComplete
) ->
    _ = unalias(Delivery),
    Monitor = monitor(process, Relay),
    exit(Relay, kill),
    Deadline = deadline(5000),
    Reuse = ResponseComplete andalso not maps:is_key(interrupted_upload, Handle),
    Result = anthropic_client:control(Identity, {checkin, Lease, Reuse}, Deadline),
    RelayResult =
        receive
            {'DOWN', Monitor, process, Relay, _} -> ok
        after max(0, Deadline - erlang:monotonic_time(millisecond)) ->
            _ = demonitor(Monitor, [flush]),
            {error, cleanup_timeout}
        end,
    flush_wire(Gun, Stream, Lease),
    case {Result, RelayResult} of
        {ok, ok} -> ok;
        _ -> {error, cleanup_timeout}
    end.

-doc "Discard only late events for this lease, leaving neighboring streams untouched.".
-spec flush_wire(pid(), gun:stream_ref(), reference()) -> ok.
flush_wire(Gun, Stream, Lease) ->
    receive
        {gun_response, Gun, Stream, _, _, _} -> flush_wire(Gun, Stream, Lease);
        {gun_data, Gun, Stream, _, _} -> flush_wire(Gun, Stream, Lease);
        {gun_error, Gun, Stream, _} -> flush_wire(Gun, Stream, Lease);
        {gun_trailers, Gun, Stream, _} -> flush_wire(Gun, Stream, Lease);
        {anthropic_connection_down, Lease} -> flush_wire(Gun, Stream, Lease)
    after 0 -> ok
    end.

-doc "Ask the private relay for one body chunk; no Gun body messages reach an idle SDK caller.".
-spec pull_wire(stream_handle()) -> ok.
pull_wire(#{relay := Relay}) ->
    Relay ! pull,
    ok.

-doc "Relay response head and control events, holding at most the flow-controlled current chunk.".
-spec wire_relay(reference(), reference()) -> ok.
wire_relay(Monitor, Delivery) ->
    receive
        {wire, {gun_data, _, _, _, _} = Data} ->
            wire_relay_body(Data, Monitor, Delivery);
        {wire, {gun_trailers, _, _, _} = Trailers} ->
            wire_relay_body(Trailers, Monitor, Delivery);
        {wire, Message} ->
            Delivery ! Message,
            wire_relay(Monitor, Delivery);
        {'DOWN', Monitor, process, _, _} ->
            ok
    end.

-doc "Forward one body item only after its reader requests it.".
-spec wire_relay_body(
    {gun_data, pid(), gun:stream_ref(), fin | nofin, binary()}
    | {gun_trailers, pid(), gun:stream_ref(), [{binary(), binary()}]},
    reference(),
    reference()
) -> ok.
wire_relay_body(Data, Monitor, Delivery) ->
    receive
        pull ->
            Delivery ! Data,
            wire_relay(Monitor, Delivery);
        {'DOWN', Monitor, process, _, _} ->
            ok
    end.

-doc "Open a bounded HTTP entity through the current leased Gun connection.".
-spec open_entity(
    anthropic_client:config(), method(), request(), attempt_context(), wire_exchange()
) ->
    attempt_response().
open_entity(
    Client,
    Method,
    Wire,
    #{ref := Ref, deadline := Deadline, sent := Sent, timeout := Phases},
    #{options := Options, request := Request}
) ->
    Limits = anthropic_http_entity:entity_limits(Client, Request),
    Gate = atomics:new(2, []),
    case
        start_wire(Client, Method, Wire, Options, #{
            ref => Ref, deadline => Deadline, sent => Sent, gate => Gate
        })
    of
        {ok, Handle} ->
            Wait = min(deadline(maps:get(receive_ms, Options)), Deadline),
            Receive = maps:get(receive_ms, Phases, maps:get(recv_timeout, Client)),
            case wire_event(Handle, Wait) of
                {headers, Fin, Status, Headers} ->
                    entity_head(
                        Handle,
                        Fin,
                        Status,
                        Headers,
                        #{ref => Ref, limits => Limits, timeout => Receive, deadline => Deadline}
                    );
                {error, Reason} ->
                    anthropic_http_entity:fail_entity(Handle, Reason);
                _ ->
                    anthropic_http_entity:fail_entity(Handle, invalid_response)
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Validate the observed head and retain a provisional entity until middleware completes.".
-spec entity_head(stream_handle(), fin | nofin, integer(), header_fields(), #{
    ref := reference(),
    limits := anthropic_body:resolved_limits(),
    timeout := timeout(),
    deadline := deadline()
}) -> attempt_response().
entity_head(
    #{protocol := Protocol} = Handle,
    Fin,
    Status,
    Headers,
    #{ref := Ref, limits := Limits, timeout := Receive, deadline := Deadline}
) ->
    Meta = anthropic_http_entity:observed_metadata(Status, Headers, Protocol),
    case anthropic_http_entity:entity_encoding(Headers) of
        ok ->
            case create_body(Handle, Fin, Meta, Receive, Limits) of
                {ok, Body} when Status >= 200, Status < 300 ->
                    _ = put({http_body, Ref}, Body),
                    {ok, {
                        {anthropic_http_entity:version(Protocol), Status, ""}, Headers, {body, Body}
                    }};
                {ok, Body} ->
                    case anthropic_body:buffer(Body, Deadline) of
                        {ok, Response} ->
                            wire_success(
                                Protocol, Status, Headers, anthropic_response:body(Response)
                            );
                        {error, {body_error, Details}} ->
                            {error,
                                {http_error, #{
                                    status => Status,
                                    headers => Headers,
                                    body => maps:get(partial, Details),
                                    entity_failure => Details
                                }}}
                    end;
                {error, _} = Error ->
                    Error
            end;
        {error, Reason} ->
            anthropic_http_entity:fail_entity(Handle, Reason)
    end.

-doc "Release an already finished lease, or build an owned cursor for a live lease.".
-spec create_body(
    stream_handle(), fin | nofin, metadata(), timeout(), anthropic_body:resolved_limits()
) ->
    {ok, anthropic_body:body()} | {error, cleanup_timeout}.
create_body(Handle, fin, Meta, _, Limits) ->
    case checkin(Handle, true) of
        ok -> {ok, anthropic_body:from_bytes(<<>>, Meta, Limits)};
        {error, _} = Error -> Error
    end;
create_body(Handle, nofin, Meta, Receive, Limits) ->
    {ok, anthropic_body:from_wire(Handle, Meta, Receive, Limits)}.

-doc "Return the cancellation token of an admitted transport stream.".
-spec stream_operation(stream_handle()) -> reference().
stream_operation(#{operation := Ref}) -> Ref.

-doc "Pull one bounded entity item with no implicit extra credit before the owner consumes it.".
-spec read_entity(stream_handle(), timeout()) ->
    {chunk | final, binary()}
    | {error, anthropic_http_entity:entity_reason() | cleanup_timeout, binary(),
        confirmed | unconfirmed}.
read_entity(Handle, Timeout) ->
    pull_wire(Handle),
    case wire_event(Handle, deadline(Timeout)) of
        {data, nofin, Bytes} ->
            {chunk, Bytes};
        {data, fin, Bytes} ->
            case checkin(Handle, true) of
                ok -> {final, Bytes};
                {error, _} -> {error, cleanup_timeout, Bytes, unconfirmed}
            end;
        {error, Reason} ->
            anthropic_http_entity:read_failure(Handle, Reason);
        _ ->
            anthropic_http_entity:read_failure(Handle, invalid_response)
    end.

-doc "Give the next Gun credit only once the previous entity chunk has been consumed.".
-spec ack_entity(stream_handle(), non_neg_integer()) -> ok.
ack_entity(#{gate := Gate} = Handle, Bytes) ->
    _ = atomics:sub_get(Gate, 1, Bytes * 64 + 1),
    more(Handle).

-doc "Submit headers, then run a monitored source worker while observing the response.".
-spec send_upload(
    anthropic_client:config(), method(), request(), attempt_context(), wire_exchange()
) ->
    attempt_response().
send_upload(
    Client,
    Method,
    Wire,
    #{
        ref := Ref,
        deadline := Deadline,
        sent := Sent,
        attempt := Attempt,
        upload := Plan,
        entity_mode := Mode
    },
    #{options := Options, request := Request}
) ->
    Budget = #{ref => Ref, deadline => Deadline, sent => Sent, upload => true},
    Guarded =
        case Mode =:= raw orelse Mode =:= lazy of
            true -> Budget#{gate => atomics:new(2, [])};
            false -> Budget
        end,
    case start_wire(Client, Method, Wire, Options, Guarded) of
        {ok, #{gun := Gun, stream := Stream, lease := Lease} = Handle} ->
            Read = #{
                ref => Ref,
                limits => anthropic_http_entity:entity_limits(Client, Request),
                timeout => maps:get(
                    receive_ms, maps:get(timeout, Request, #{}), maps:get(recv_timeout, Client)
                ),
                deadline => Deadline,
                mode => Mode,
                receive_ms => maps:get(receive_ms, Options)
            },
            Outcome = upload_result(
                Handle,
                Read,
                anthropic_http_entity:drive_upload(
                    #{gun => Gun, stream => Stream, lease => Lease, ref => Ref}, #{
                        deadline => Deadline, plan => Plan, attempt => Attempt
                    }
                )
            ),
            anthropic_http_entity:remember_upload_outcome(Ref, Outcome);
        {error, _} = Error ->
            Error
    end.

-type upload_read() :: #{
    ref := reference(),
    deadline := deadline(),
    limits := anthropic_body:resolved_limits(),
    timeout := timeout(),
    receive_ms := timeout(),
    mode := parsed | with_metadata | raw | lazy | internal_raw
}.

-doc "Collect the observed response or release an interrupted upload lease.".
-spec upload_result(stream_handle(), upload_read(), anthropic_http_entity:upload_outcome()) ->
    attempt_response().
upload_result(#{gun := Gun, stream := Stream} = Handle, Read, sent) ->
    ok = gun:data(Gun, Stream, fin, <<>>),
    Wait = min(deadline(maps:get(receive_ms, Read)), maps:get(deadline, Read)),
    upload_response(Handle, Read, wire_event(Handle, Wait));
upload_result(Handle, Read, {early, {headers, _, Status, Headers} = Head, Cleanup}) ->
    Result = upload_response(Handle#{interrupted_upload => true}, Read, Head),
    anthropic_http_entity:preserve_early_response(Result, #{
        status => Status, headers => Headers, cleanup => Cleanup
    });
upload_result(Handle, _, {error, {producer_error, Details}}) ->
    Release = anthropic_http_entity:entity_cleanup(Handle),
    Cleanup =
        case {maps:get(cleanup, Details), Release} of
            {confirmed, confirmed} -> confirmed;
            _ -> unconfirmed
        end,
    {error, {producer_error, Details#{cleanup := Cleanup}}};
upload_result(Handle, _, {error, _} = Error) ->
    failed_wire(Handle, Error).

-doc "Use the observed upload response head for the selected representation.".
-spec upload_response(stream_handle(), upload_read(), wire_event()) -> attempt_response().
upload_response(Handle, #{mode := Mode, deadline := Deadline} = Read, Event) ->
    Wait = min(deadline(maps:get(receive_ms, Read)), Deadline),
    case {Mode =:= raw orelse Mode =:= lazy, Event} of
        {true, {headers, Fin, Status, Headers}} ->
            entity_head(
                Handle, Fin, Status, Headers, maps:with([ref, limits, timeout, deadline], Read)
            );
        {true, {error, Reason}} ->
            anthropic_http_entity:fail_entity(Handle, Reason);
        {true, _} ->
            anthropic_http_entity:fail_entity(Handle, invalid_response);
        {false, _} ->
            finish_response(Handle, Wait, Event)
    end.
