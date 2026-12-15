%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT

-module(anthropic_message_thread).

-moduledoc """
Immutable conversation views for beta Messages. A successful buffered turn
returns the next view. A streaming turn uses the ordinary Messages cursor,
and a continuation records the finished turn when explicitly invoked.
A thread borrows the Client context.
""".

-export([new/3, append/2, update/2, fork/1, send/3, parse/3, stream/3, state/1]).
-export([replace_params/2]).
-export_type([thread/0, thread_options/0, turn_input/0, turn_overrides/0, empty_params/0]).

-define(THREAD_BETA, <<"message-threads-2026-08-12">>).

-type message() :: anthropic_client_messages:message_param().
-type reply() :: anthropic_structured_output:message().
-type parsed() :: anthropic_structured_output:parsed_message().
-type request_options() :: anthropic_resource_request:messages_stream_options().
-type empty_params() :: #{model := binary(), max_tokens := non_neg_integer()}.
-type reason() ::
    invalid_thread_options
    | invalid_turn
    | invalid_reply
    | timeout
    | {thread_fields_changed, [system | tools]}.
-type failure() :: {error, reason() | {thread_request, term()}}.
-type finished(Value) :: {ok, Value, thread()} | failure().
-type behavior() :: error | continue_unthreaded.
-type thread_options() :: #{
    unsupported_request_behavior => behavior(), request => request_options()
}.
-type position() ::
    #{phase := new, replaced := boolean()}
    | #{phase := continuing, previous := binary(), fixed := fixed_fields(), replaced := boolean()}
    | #{phase := unthreaded}.
-type fixed_fields() :: #{
    system => binary() | [json_object()] | omit, tools => [json_object()] | omit
}.
-type json_object() :: #{binary() | atom() => json:encode_value() | omit}.
-type turn_overrides() :: #{
    max_tokens => non_neg_integer() | omit,
    model => binary() | omit,
    billing_policy => json_object() | null | omit,
    cache_control => json_object() | null | omit,
    compaction => json_object() | null | omit,
    context_management => json_object() | null | omit,
    container => json_object() | binary() | null | omit,
    diagnostics => json_object() | null | omit,
    fallback_credit_token => json_object() | null | omit,
    fallbacks => json_object() | null | omit,
    inference_geo => binary() | null | omit,
    metadata => json_object() | omit,
    service_tier => binary() | omit,
    speed => binary() | null | omit,
    stop_sequences => [binary()] | omit,
    system => binary() | [json_object()] | omit,
    thinking => json_object() | omit,
    tool_choice => json_object() | omit,
    tools => [json_object()] | omit,
    betas => [binary()] | omit,
    mcp_servers => [anthropic_client_beta_messages:mcp_server()] | omit,
    headers => [anthropic_client:header()],
    query => anthropic_http:query(),
    extra_json => #{binary() => json:encode_value() | omit},
    timeout => anthropic_http:timeouts(),
    user_profile_id => binary() | omit,
    workspace_id => binary() | omit
}.
-type turn_input() :: #{messages := [message()], overrides => turn_overrides()}.
-type public_state() :: #{
    messages := [message()], previous_message_id := binary() | undefined, threading := boolean()
}.
-opaque thread() :: #{
    client := anthropic_client:client(),
    params := anthropic_client_beta_messages:create_params(),
    request := request_options(),
    behavior := behavior(),
    position := position(),
    history := [message()],
    pending := [message()]
}.
-type turn() :: #{
    thread := thread(),
    params := anthropic_client_beta_messages:create_params(),
    options := request_options(),
    staged := [message()],
    deadline := integer() | infinity,
    effect := send | parse | stream
}.
-type stream_turn() :: #{
    stream := anthropic_message_stream:stream(),
    finish := fun((anthropic_message_stream:stream()) -> finished(parsed()))
}.

-doc "Create a conversation view without issuing a request. Start with the supplied pending messages.".
-spec new(
    anthropic_client:client(),
    anthropic_client_beta_messages:create_params() | empty_params(),
    thread_options()
) ->
    {ok, thread()} | {error, invalid_thread_options}.
new(Client, #{model := _, max_tokens := _} = Params, Options) when
    not is_map_key(messages, Params)
->
    new(Client, Params#{messages => []}, Options);
new(Client, #{model := _, max_tokens := _, messages := Messages} = Params, Options) when
    is_list(Messages), is_map(Options)
->
    Behavior = maps:get(unsupported_request_behavior, Options, error),
    Request = maps:get(request, Options, #{}),
    case
        (Behavior =:= error orelse Behavior =:= continue_unthreaded) andalso
            is_map(Request) andalso
            maps:keys(Options) -- [unsupported_request_behavior, request] =:= [] andalso
            not maps:is_key(stream, Params) andalso not maps:is_key(thread, Params)
    of
        true ->
            {ok, #{
                client => Client,
                params => Params#{messages := []},
                request => Request,
                behavior => Behavior,
                position => #{phase => new, replaced => false},
                history => [],
                pending => Messages
            }};
        false ->
            {error, invalid_thread_options}
    end;
new(_, _, _) ->
    {error, invalid_thread_options}.

-doc "Return a new view that stages additional input without changing the original conversation.".
-spec append(thread(), [message()]) -> thread().
append(#{pending := Pending, history := History} = Thread, Messages) ->
    Queued =
        case {Pending, lists:reverse(History), Messages} of
            {[], [#{role := <<"assistant">>} = Last | _], [Last | Rest]} -> Rest;
            _ -> Messages
        end,
    Thread#{pending := Pending ++ Queued}.

-doc "Replace specified per-thread settings for subsequent turns, preserving all omitted settings.".
-spec update(thread(), turn_overrides()) -> {ok, thread()} | failure().
update(#{params := Params, request := Options} = Thread, Overrides) ->
    case split_overrides(Overrides) of
        {ok, Fields, PerRequest} ->
            {ok, Thread#{
                params := maps:merge(Params, Fields), request := maps:merge(Options, PerRequest)
            }};
        {error, _} = Error ->
            Error
    end.

-doc "Return an independent immutable view of the current history and continuation.".
-spec fork(thread()) -> thread().
fork(Thread) ->
    Thread.

-doc "Inspect staged and stored messages and the continuation without exposing request configuration.".
-spec state(thread()) -> public_state().
state(#{history := History, pending := Pending, position := Position}) ->
    #{
        messages => History ++ Pending,
        previous_message_id => maps:get(previous, Position, undefined),
        threading => maps:get(phase, Position) =/= unthreaded
    }.

-doc false.
-spec replace_params(thread(), anthropic_client_beta_messages:create_params()) -> thread().
replace_params(
    #{history := History, pending := Pending, position := Position} = Thread,
    #{messages := Messages} = Params
) ->
    Base = Thread#{params := Params#{messages := []}},
    case History ++ Pending of
        Messages ->
            Base;
        _ ->
            Reset =
                case Position of
                    #{phase := unthreaded} -> Position;
                    _ -> #{phase => new, replaced => false}
                end,
            Base#{history := [], pending := Messages, position := Reset}
    end.

-doc "Send a buffered turn, returning the observed Message together with its next immutable thread.".
-spec send(thread(), turn_input(), request_options()) -> finished(reply()).
send(Thread, Input, Options) ->
    dispatch(send, Thread, Input, Options).

-doc "Parse a turn with the selected output descriptor and commit the observed Message to the next view.".
-spec parse(thread(), turn_input(), request_options()) -> finished(parsed()).
parse(Thread, Input, Options) ->
    dispatch(parse, Thread, Input, Options).

-doc "Open the turn's stream and return a finalizer that consumes the supplied cursor to terminal completion.".
-spec stream(thread(), turn_input(), request_options()) -> {ok, stream_turn()} | failure().
stream(Thread, Input, Options) ->
    dispatch(stream, Thread, Input, Options).

-doc "Prepare per-turn request overrides and assign one absolute deadline to recovery attempts.".
-spec dispatch(send | parse | stream, thread(), turn_input(), request_options()) ->
    finished(reply() | parsed()) | {ok, stream_turn()}.
dispatch(
    Effect,
    #{client := Client, params := Params, request := Base} = Thread,
    #{messages := Messages} = Input,
    Options
) when is_list(Messages), is_map(Options) ->
    case split_overrides(maps:get(overrides, Input, #{})) of
        {ok, Fields, PerTurn} ->
            #{pending := Staged} = append(Thread, Messages),
            Resolved = maps:merge(maps:merge(Base, PerTurn), Options),
            request(#{
                thread => Thread,
                params => maps:merge(Params, Fields),
                staged => Staged,
                options => Resolved#{mode => parsed},
                effect => Effect,
                deadline => anthropic_resource_request:deadline(Client, Resolved)
            });
        {error, _} = Error ->
            Error
    end;
dispatch(_, _, _, _) ->
    {error, invalid_turn}.

-doc "Split pinned turn fields from whole-value HTTP overrides and ignore explicitly omitted entries.".
-spec split_overrides(term()) -> {ok, turn_overrides(), request_options()} | {error, invalid_turn}.
split_overrides(Overrides) when is_map(Overrides) ->
    Fields = [
        max_tokens,
        model,
        billing_policy,
        cache_control,
        compaction,
        context_management,
        container,
        diagnostics,
        fallback_credit_token,
        fallbacks,
        inference_geo,
        metadata,
        service_tier,
        speed,
        stop_sequences,
        system,
        thinking,
        tool_choice,
        tools,
        betas,
        mcp_servers
    ],
    Request = [headers, query, extra_json, timeout, user_profile_id, workspace_id],
    case maps:keys(Overrides) -- (Fields ++ Request) of
        [] ->
            Given = maps:filter(fun(_, Value) -> Value =/= omit end, Overrides),
            {ok, maps:with(Fields, Given), maps:with(Request, Given)};
        _ ->
            {error, invalid_turn}
    end;
split_overrides(_) ->
    {error, invalid_turn}.

-doc "Fetch the next turn, replaying only recognized thread recovery errors within the request budget.".
-spec request(turn()) -> finished(reply() | parsed()) | {ok, stream_turn()}.
request(
    #{
        thread := #{client := Client} = Thread,
        params := Params,
        effect := Effect,
        options := Options,
        deadline := Deadline
    } = Turn
) ->
    case wire(Turn) of
        {ok, Wire} ->
            Remaining = anthropic_resource_request:remaining(
                Deadline, maps:get(timeout, Options, #{})
            ),
            case maps:get(total_ms, Remaining, infinity) of
                0 ->
                    {error, timeout};
                _ ->
                    Result = exchange(
                        Effect, Client, Wire, thread_headers(Thread, Options#{timeout => Remaining})
                    ),
                    resolve_result(Result, Params, Turn)
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Submit the chosen public Messages operation while retaining the configured local descriptor.".
-spec exchange(
    send | parse | stream,
    anthropic_client:client(),
    anthropic_client_beta_messages:create_params(),
    request_options()
) -> anthropic_client_messages:result().
exchange(send, Client, Wire, Options) ->
    Format = maps:get(output_format, Options, omit),
    Named = maps:get(output_config, Wire, omit),
    case prepare_output(Format, Named) of
        {ok, Config} ->
            anthropic_client_beta_messages:create(
                Client, Wire#{output_config => Config}, maps:remove(output_format, Options)
            );
        {error, _} = Error ->
            Error
    end;
exchange(parse, Client, Wire, Options) ->
    anthropic_client_beta_messages:parse(Client, Wire, Options);
exchange(stream, Client, Wire, Options) ->
    anthropic_client_beta_messages:stream(Client, Wire, Options).

-doc "Send the selected output format on ordinary turns without applying a local projection.".
-spec prepare_output(anthropic_structured_output:format(), json_object() | omit) ->
    {ok, json_object() | omit} | {error, term()}.
prepare_output(Format, Named) when Format =:= omit; Format =:= null ->
    {ok, Named};
prepare_output(Format, Named) ->
    Fields =
        case Named of
            omit -> #{};
            _ -> #{<<"output_config">> => Named}
        end,
    case anthropic_structured_output:prepare(Format, Fields) of
        {ok, #{<<"output_config">> := Config}} -> {ok, Config};
        {error, _} = Error -> Error
    end.

-doc "Keep an explicitly supplied beta header and append the threads flag when it would replace generated headers.".
-spec thread_headers(thread(), request_options()) -> request_options().
thread_headers(#{position := #{phase := unthreaded}}, Options) ->
    Options;
thread_headers(_, Options) ->
    Headers = maps:get(headers, Options, []),
    Options#{headers => [append_beta(Header) || Header <- Headers]}.

-doc "Preserve the user beta header's existing values and append the threads flag at most once.".
-spec append_beta(anthropic_client:header()) -> anthropic_client:header().
append_beta(#{name := Name, value := Value} = Header) when is_binary(Value) ->
    case {string:lowercase(Name), binary:match(Value, ?THREAD_BETA)} of
        {<<"anthropic-beta">>, nomatch} ->
            Header#{value := <<Value/binary, ",", ?THREAD_BETA/binary>>};
        _ ->
            Header
    end;
append_beta(Header) ->
    Header.

-doc "Send the full history only on a new thread or after threading was relinquished.".
-spec wire(turn()) -> {ok, anthropic_client_beta_messages:create_params()} | failure().
wire(#{
    thread := #{history := History, position := #{phase := unthreaded}},
    params := Params,
    staged := Staged
}) ->
    {ok, Params#{messages := replay_history(History) ++ Staged, stream => false}};
wire(#{
    thread := #{history := History, position := #{phase := new}}, params := Params, staged := Staged
}) ->
    {ok, (thread_params(Params))#{
        messages := replay_history(History) ++ Staged,
        thread => #{<<"type">> => <<"create">>}
    }};
wire(#{
    thread := #{position := #{previous := Previous, fixed := Fixed}},
    params := Params,
    staged := Staged
}) ->
    case
        [Key || Key <- [system, tools], maps:get(Key, Fixed, omit) =/= maps:get(Key, Params, omit)]
    of
        [] ->
            {ok, (maps:without([system, tools], thread_params(Params)))#{
                messages := Staged,
                thread => #{<<"type">> => <<"continue">>, <<"previous_message_id">> => Previous}
            }};
        Changed ->
            {error, {thread_fields_changed, Changed}}
    end.

-doc "Set the thread beta and explicit buffered default. Stream changes the wire flag when invoked.".
-spec thread_params(anthropic_client_beta_messages:create_params()) ->
    anthropic_client_beta_messages:create_params().
thread_params(Params) ->
    Betas =
        case maps:get(betas, Params, omit) of
            omit -> [];
            Values -> Values
        end,
    List =
        case lists:member(?THREAD_BETA, Betas) of
            true -> Betas;
            false -> Betas ++ [?THREAD_BETA]
        end,
    Params#{betas => List, stream => false}.

-doc "Remove former cache markers when replaying stored message blocks outside free-form tool inputs.".
-spec replay_history([message()]) -> [message()].
replay_history(History) ->
    [strip_cache(Message) || Message <- History].

-doc "Remove cache keys through block containers without visiting arbitrary JSON fields.".
-spec strip_cache(Item) -> Item.
strip_cache(Map) when is_map(Map) ->
    maps:map(
        fun(Key, Value) ->
            case
                lists:member(Key, [
                    content,
                    source,
                    tool,
                    definition,
                    tool_references,
                    <<"content">>,
                    <<"source">>,
                    <<"tool">>,
                    <<"definition">>,
                    <<"tool_references">>
                ])
            of
                true -> strip_cache(Value);
                false -> Value
            end
        end,
        maps:without([cache_control, <<"cache_control">>], Map)
    );
strip_cache(List) when is_list(List) ->
    [strip_cache(Value) || Value <- List];
strip_cache(Value) ->
    Value.

-doc "Advance the view only for a recorded reply or provide a streamed finalizer for that turn.".
-spec resolve_result(
    anthropic_client_messages:result(), anthropic_client_beta_messages:create_params(), turn()
) ->
    finished(reply() | parsed()) | {ok, stream_turn()}.
resolve_result({ok, #{message := Message} = Projection}, Params, #{effect := parse} = Turn) ->
    commit_result(Message, Projection, Params, Turn);
resolve_result({ok, #{<<"id">> := _} = Message}, Params, #{effect := send} = Turn) ->
    commit_result(Message, Message, Params, Turn);
resolve_result({ok, Cursor}, Params, #{effect := stream} = Turn) ->
    Finalize = fun(LastCursor) ->
        case anthropic_message_stream:get_final_parsed_message(LastCursor) of
            {ok, #{message := Message} = Projection} ->
                commit_result(Message, Projection, Params, Turn);
            {error, Reason} ->
                {error, {thread_request, Reason}}
        end
    end,
    {ok, #{stream => Cursor, finish => Finalize}};
resolve_result({error, Reason}, _, #{thread := Thread} = Turn) ->
    case recover(Reason, Thread) of
        {ok, Next} -> request(Turn#{thread := Next});
        stop -> {error, {thread_request, Reason}}
    end;
resolve_result(_, _, _) ->
    {error, invalid_reply}.

-doc "Store a successful reply and keep server-remembered fields fixed for future continuation requests.".
-spec commit_result(reply(), Value, anthropic_client_beta_messages:create_params(), turn()) ->
    finished(Value).
commit_result(
    #{<<"id">> := Id, <<"content">> := Content} = Message,
    Value,
    Params,
    #{thread := #{history := History, position := Position} = Thread, staged := Staged}
) when
    is_binary(Id), (is_binary(Content) orelse is_list(Content))
->
    case maps:get(<<"stop_reason">>, Message, null) of
        <<"refusal">> ->
            {ok, Value, Thread#{position := #{phase => new, replaced => false}}};
        _ ->
            NewPosition = after_reply(Id, Message, Params, Position),
            Stored = History ++ Staged ++ [#{role => <<"assistant">>, content => Content}],
            {ok, Value, Thread#{
                history := Stored,
                pending := [],
                position := NewPosition,
                params := adopt_container(Message, maps:get(params, Thread), Params, Position)
            }}
    end;
commit_result(_, _, _, _) ->
    {error, invalid_reply}.

-doc "Return a fresh thread after a fallback reply and otherwise continue from the recorded server ID.".
-spec after_reply(binary(), reply(), anthropic_client_beta_messages:create_params(), position()) ->
    position().
after_reply(_, _, _, #{phase := unthreaded} = Position) ->
    Position;
after_reply(Id, Message, Params, Position) ->
    Iterations =
        case Message of
            #{<<"usage">> := #{<<"iterations">> := List}} when is_list(List) -> List;
            _ -> []
        end,
    case
        lists:any(
            fun
                (#{<<"type">> := <<"fallback_message">>}) -> true;
                (_) -> false
            end,
            Iterations
        )
    of
        true ->
            #{phase => new, replaced => false};
        false ->
            #{
                phase => continuing,
                previous => Id,
                fixed => maps:with([system, tools], Params),
                replaced => maps:get(phase, Position) =:= new andalso maps:get(replaced, Position)
            }
    end.

-doc "Remember create-only overrides and retain a container issued by the service when no ID was supplied.".
-spec adopt_container(
    reply(),
    anthropic_client_beta_messages:create_params(),
    anthropic_client_beta_messages:create_params(),
    position()
) -> anthropic_client_beta_messages:create_params().
adopt_container(Message, Original, Params, Position) ->
    Updated =
        case maps:get(phase, Position) of
            new -> maps:merge(Original, maps:with([system, tools], Params));
            _ -> Original
        end,
    case {maps:get(container, Updated, null), maps:get(<<"container">>, Message, null)} of
        {Absent, #{<<"id">> := Id}} when (Absent =:= null orelse Absent =:= omit), is_binary(Id) ->
            Updated#{container => Id};
        {Container, #{<<"id">> := Id}} when is_map(Container), is_binary(Id) ->
            case maps:is_key(id, Container) orelse maps:is_key(<<"id">>, Container) of
                true -> Updated;
                false -> Updated#{container => Container#{id => Id}}
            end;
        _ ->
            Updated
    end.

-doc "Replay only explicit thread-state rejections and preserve the original error for all other outcomes.".
-spec recover(term(), thread()) -> {ok, thread()} | stop.
recover(
    {http_error, #{body := #{<<"error">> := #{<<"details">> := #{<<"error_code">> := Code}}}}},
    #{position := Position, behavior := Behavior} = Thread
) ->
    case {Code, Position, Behavior} of
        {<<"thread_unsupported_request">>, #{phase := Phase}, continue_unthreaded} when
            Phase =/= unthreaded
        ->
            {ok, Thread#{position := #{phase => unthreaded}}};
        {<<"thread_not_found">>, #{phase := continuing, replaced := true}, continue_unthreaded} ->
            {ok, Thread#{position := #{phase => unthreaded}}};
        {Reason, #{phase := continuing}, _} when
            Reason =:= <<"thread_not_found">>;
            Reason =:= <<"thread_already_continued">>;
            Reason =:= <<"thread_continue_in_flight">>
        ->
            {ok, Thread#{
                position := #{phase => new, replaced => Reason =:= <<"thread_not_found">>}
            }};
        _ ->
            stop
    end;
recover(_, _) ->
    stop.
