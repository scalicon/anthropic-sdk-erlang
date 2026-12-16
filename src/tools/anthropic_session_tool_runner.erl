%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_session_tool_runner).

-moduledoc """
Run matching tools for a managed session. A separate reader owns the SSE
connection and retrieves session history before admitting tool calls.
Results are submitted only while the session accepts the call. The runner
borrows its Client and any externally supplied tools.
""".

-behaviour(gen_server).

-export([new/3, next/1, until_done/1, close/1]).
-export([next/3, await_closed/2, new/4, new/5]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2, terminate/2, format_status/1]).
-export_type([runner/0, params/0, options/0, error_reason/0, dispatch/0]).

-define(CLEANUP, 5000).
-define(TOOL_MS, 325000).
-define(IDLE_MS, 60000).
-define(DRAIN_MS, 30000).
-define(SEND_WINDOW_MS, 300000).
-define(FIRST_POST_MS, 15000).

-opaque runner() :: #{pid := pid(), cleanup := atomics:atomics_ref()}.
-type params() :: #{session_id := binary(), tools := [anthropic_tool:candidate()]}.
-type options() :: #{
    max_idle => non_neg_integer() | infinity,
    max_concurrent_calls => pos_integer() | infinity,
    environment_key => binary(),
    headers => [anthropic_client:header()],
    timeout => anthropic_http:timeouts()
}.
-type dispatch() :: #{
    event := anthropic_stream:event(),
    result := anthropic_session_view:event_params() | undefined,
    tool_use_id := binary(),
    name := binary(),
    is_error := boolean(),
    posted := boolean(),
    confirmation := allow | deny | undefined
}.
-type error_reason() ::
    closed
    | busy
    | invalid_session_runner
    | invalid_runner_owner
    | cleanup_timeout
    | {scoped_client, binary()}
    | {reference_stream, term()}
    | anthropic_beta_toolset:usage_error()
    | invalid_tool.
-type error_result() :: {error, error_reason()}.
-type next_result() :: {ok, dispatch()} | eof | error_result().
-type operation_request() :: next | {next, reference() | undefined} | close.
-type request_options() :: anthropic_resource_request:batch_id_options().
-type stopped_tool() :: undefined | fun((anthropic_tool:context()) -> ok).
-type close_hook() :: fun((anthropic_tool:context()) -> ok).
-type context() :: #{
    client := anthropic_client:client(),
    id := binary(),
    options := request_options(),
    registry := anthropic_tool:registry(),
    concurrency := pos_integer() | infinity,
    idle := timeout(),
    close_hooks := [close_hook()],
    send_window := fun(() -> pos_integer()),
    stopped_tool := stopped_tool()
}.
-type child() :: #{pid := pid(), monitor := reference()}.
-type reader() :: #{
    pid := pid(),
    monitor := reference(),
    history_ref := reference(),
    stream_ref => reference() | undefined
}.
-type history_result() :: {ok, binary(), [anthropic_stream:event()]} | {error, term()}.
-type idle_check() :: #{
    child := child(), ref := reference(), previous := anthropic_session_view:view()
}.
-type operation() :: #{
    worker := child(),
    ref := reference(),
    phase := tool | publish,
    stopping => atomics:atomics_ref(),
    stopped_result => true,
    choice := anthropic_session_view:choice()
}.
-type state() :: #{
    owner := pid(),
    owner_monitor := reference(),
    cleanup := atomics:atomics_ref(),
    context := context(),
    reader := reader() | undefined,
    reader_waiting := boolean(),
    view := anthropic_session_view:view(),
    operations := #{binary() => operation()},
    results := queue:queue(dispatch()),
    waiting := gen_server:from() | undefined,
    idle_notify := reference() | undefined,
    idle_timer := reference() | undefined,
    idle_check := idle_check() | undefined,
    terminal := undefined | eof | error_result()
}.

-doc "Create a local session runner. It does not open SSE until the first next/1 call.".
-spec new(anthropic_client:client(), params(), options()) -> {ok, runner()} | error_result().
new(Client, Params, Options) ->
    new(Client, Params, Options, undefined).

-doc false.
-spec new(anthropic_client:client(), params(), options(), stopped_tool()) ->
    {ok, runner()} | error_result().
new(Client, #{session_id := Id, tools := Tools}, Options, OnStopped) when
    is_binary(Id), byte_size(Id) > 0, is_list(Tools), is_map(Options)
->
    new(Client, #{session_id => Id, tools => Tools}, Options, OnStopped, fun() ->
        ?SEND_WINDOW_MS
    end);
new(_, _, _, _) ->
    {error, invalid_session_runner}.

-doc false.
-spec new(anthropic_client:client(), params(), options(), stopped_tool(), fun(() -> pos_integer())) ->
    {ok, runner()} | error_result().
new(Client, #{session_id := Id, tools := Tools}, Options, OnStopped, SendWindow) when
    is_binary(Id), byte_size(Id) > 0, is_list(Tools), is_map(Options)
->
    Idle = maps:get(max_idle, Options, ?IDLE_MS),
    Concurrency = maps:get(max_concurrent_calls, Options, 1),
    case {valid_idle(Idle), valid_concurrency(Concurrency), anthropic_tool:registry(Tools)} of
        {true, true, {ok, Registry}} ->
            start(
                Client,
                #{
                    id => Id,
                    registry => Registry,
                    idle => Idle,
                    concurrency => Concurrency,
                    send_window => SendWindow,
                    close_hooks => lists:flatmap(fun anthropic_tool:close_callback/1, Tools),
                    stopped_tool => OnStopped
                },
                Options
            );
        {_, _, {error, _} = Error} ->
            Error;
        _ ->
            {error, invalid_session_runner}
    end;
new(_, _, _, _, _) ->
    {error, invalid_session_runner}.

-doc "Wait for the next observed tool dispatch or the terminal session outcome.".
-spec next(runner()) -> next_result().
next(#{pid := Pid}) -> call(Pid, next).

-doc "Drive dispatch to verified Session completion or idle, discarding observations and propagating failures.".
-spec until_done(runner()) -> ok | error_result().
until_done(Runner) ->
    case next(Runner) of
        {ok, _} -> until_done(Runner);
        eof -> ok;
        {error, _} = Error -> Error
    end.

-doc false.
-spec next(runner(), fun((Acc) -> Acc), Acc) -> {next_result(), Acc}.
next(#{pid := Pid}, OnIdle, Acc) ->
    Notice = make_ref(),
    Request = gen_server:send_request(Pid, {next, Notice}),
    await_dispatch(Request, Notice, OnIdle, Acc).

-doc "Run worker idle side effects in the owning process while retaining the pending dispatch request.".
-spec await_dispatch(gen_server:request_id(), reference(), fun((Acc) -> Acc), Acc) ->
    {next_result(), Acc}.
await_dispatch(Request, Notice, OnIdle, Acc) ->
    receive
        {session_idle, Notice} ->
            await_dispatch(Request, Notice, OnIdle, OnIdle(Acc));
        Message ->
            case gen_server:check_response(Message, Request) of
                {reply, Result} -> {Result, Acc};
                {error, _} -> {{error, closed}, Acc};
                no_reply -> await_dispatch(Request, Notice, OnIdle, Acc)
            end
    end.

-doc "Stop admitting tools and await reader and worker termination within the cleanup budget.".
-spec close(runner()) -> ok | error_result().
close(#{pid := Pid, cleanup := Cleanup}) ->
    case call(Pid, close) of
        {error, closed} -> cleanup_result(Cleanup);
        Result -> Result
    end.

-doc false.
-spec await_closed(runner(), non_neg_integer()) -> ok | {error, cleanup_timeout}.
await_closed(#{pid := Pid, cleanup := Cleanup}, Timeout) ->
    Monitor = monitor(process, Pid),
    receive
        {'DOWN', Monitor, process, Pid, _} ->
            cleanup_result(Cleanup)
    after Timeout ->
        _ = demonitor(Monitor, [flush]),
        {error, cleanup_timeout}
    end.

-doc "Report cleanup only from a successful shutdown barrier, including when the coordinator already exited.".
-spec cleanup_result(atomics:atomics_ref()) -> ok | {error, cleanup_timeout}.
cleanup_result(Cleanup) ->
    case atomics:get(Cleanup, 1) of
        1 -> ok;
        _ -> {error, cleanup_timeout}
    end.

-doc "Bound numeric idle durations to timer-compatible milliseconds.".
-spec valid_idle(term()) -> boolean().
valid_idle(infinity) -> true;
valid_idle(Value) -> is_integer(Value) andalso Value >= 0 andalso Value =< 16#ffffffff.

-doc "Validate explicitly selected callback concurrency.".
-spec valid_concurrency(term()) -> boolean().
valid_concurrency(infinity) -> true;
valid_concurrency(Value) -> is_integer(Value) andalso Value > 0.

-doc "Use a scoped Client only when the caller supplied a non-empty environment credential.".
-spec start(
    anthropic_client:client(),
    #{
        id := binary(),
        registry := anthropic_tool:registry(),
        idle := timeout(),
        concurrency := pos_integer() | infinity,
        send_window := fun(() -> pos_integer()),
        close_hooks := [close_hook()],
        stopped_tool := stopped_tool()
    },
    options()
) -> {ok, runner()} | error_result().
start(Client, Partial, Options) ->
    case scoped(Client, maps:get(environment_key, Options, undefined)) of
        {ok, View} ->
            Cleanup = atomics:new(1, []),
            Tag = #{name => <<"x-stainless-helper">>, value => <<"session-tool-runner">>},
            Request = #{
                headers => [Tag | maps:get(headers, Options, [])],
                timeout => maps:get(timeout, Options, #{})
            },
            case
                gen_server:start(
                    ?MODULE, {self(), Cleanup, Partial#{client => View, options => Request}}, []
                )
            of
                {ok, Pid} -> {ok, #{pid => Pid, cleanup => Cleanup}};
                {error, _} -> {error, closed}
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Return the shared context view with the caller's selected authentication source.".
-spec scoped(anthropic_client:client(), binary() | undefined) ->
    {ok, anthropic_client:client()} | error_result().
scoped(Client, undefined) ->
    {ok, Client};
scoped(Client, Key) when is_binary(Key), byte_size(Key) > 0 ->
    case anthropic_credentials:scope_bearer(Client, Key) of
        {ok, _} = Result -> Result;
        {error, Error} -> {error, {scoped_client, Error}}
    end;
scoped(_, _) ->
    {error, invalid_session_runner}.

-doc "Translate an unavailable runner process into the native closed error.".
-spec call(pid(), next | close) -> next_result() | ok.
call(Pid, Action) ->
    try
        gen_server:call(Pid, Action, infinity)
    catch
        exit:{_, _} -> {error, closed}
    end.

-doc false.
-spec init({pid(), atomics:atomics_ref(), context()}) -> {ok, state()}.
init({Owner, Cleanup, Context}) ->
    {ok, #{
        owner => Owner,
        owner_monitor => monitor(process, Owner),
        cleanup => Cleanup,
        context => Context,
        reader => undefined,
        reader_waiting => false,
        operations => #{},
        waiting => undefined,
        idle_notify => undefined,
        results => queue:new(),
        view => anthropic_session_view:new(),
        idle_timer => undefined,
        idle_check => undefined,
        terminal => undefined
    }}.

-doc false.
-spec handle_call(operation_request(), gen_server:from(), state()) ->
    {reply, next_result() | ok, state()}
    | {noreply, state()}
    | {stop, normal, ok | error_result(), state()}.
handle_call(_, {Pid, _}, #{owner := Owner} = State) when Pid =/= Owner ->
    {reply, {error, invalid_runner_owner}, State};
handle_call(close, _, State) ->
    {Outcome, Closed} = shutdown(drain_publications(State)),
    {stop, normal, Outcome, Closed};
handle_call(next, _, #{waiting := Waiting} = State) when Waiting =/= undefined ->
    {reply, {error, busy}, State};
handle_call({next, _}, _, #{waiting := Waiting} = State) when Waiting =/= undefined ->
    {reply, {error, busy}, State};
handle_call(next, From, State) ->
    handle_call({next, undefined}, From, State);
handle_call({next, Notice}, From, State) ->
    New = State#{waiting := From, idle_notify := Notice},
    {noreply, advance_reader(deliver(ensure_reader(New)))}.

-doc false.
-spec handle_cast(term(), state()) -> {noreply, state()}.
handle_cast(_, State) -> {noreply, State}.

-doc false.
-spec handle_info(term(), state()) -> {noreply, state()} | {stop, normal, state()}.
handle_info({'DOWN', Monitor, process, _, _}, #{owner_monitor := Monitor} = State) ->
    {stop, normal, State};
handle_info({reader_open, Pid, Ref}, #{reader := #{pid := Pid} = Reader} = State) ->
    {noreply, State#{reader := Reader#{stream_ref => Ref}}};
handle_info({history, Reader, Status, Events}, #{reader := #{pid := Reader}} = State) ->
    Current = anthropic_session_view:rebuild(Events, maps:get(view, State)),
    case Status of
        <<"terminated">> -> {noreply, finish(eof, State#{view := Current})};
        <<"archived">> -> {noreply, finish(eof, State#{view := Current})};
        <<"idle">> -> {noreply, notify_idle(observe(Current, State))};
        _ -> {noreply, observe(anthropic_session_view:record_activity(Current), State)}
    end;
handle_info({session_event, Reader, Event}, #{reader := #{pid := Reader}, view := View} = State) ->
    Current = anthropic_session_view:apply_event(Event, View),
    Updated = observe(Current, State#{reader_waiting := true}),
    case Event of
        #{<<"type">> := <<"session.status_idle">>} when Current =/= View ->
            {noreply, advance_reader(notify_idle(Updated))};
        _ ->
            {noreply, advance_reader(Updated)}
    end;
handle_info({reader_error, Pid, Reason}, #{reader := #{pid := Pid, monitor := Monitor}} = State) ->
    _ = demonitor(Monitor, [flush]),
    {noreply, finish({error, {reference_stream, Reason}}, State#{reader := undefined})};
handle_info({tool_done, Id, Ref, Result}, #{operations := Operations} = State) ->
    case maps:find(Id, Operations) of
        {ok, #{ref := Ref, phase := tool} = Op} -> {noreply, after_tool(Id, Result, Op, State)};
        _ -> {noreply, State}
    end;
handle_info({published, Id, Ref, Event, Posted}, #{operations := Operations} = State) ->
    case maps:find(Id, Operations) of
        {ok, #{ref := Ref, phase := publish, worker := #{monitor := Monitor}, choice := Choice}} ->
            _ = demonitor(Monitor, [flush]),
            {noreply,
                admit(
                    yield(Choice, Event, Posted, State#{operations := maps:remove(Id, Operations)})
                )};
        _ ->
            {noreply, State}
    end;
handle_info({timeout, Timer, idle}, #{idle_timer := Timer} = State) ->
    {noreply, confirm_idle(State#{idle_timer := undefined})};
handle_info(
    {idle_history, Pid, Result},
    #{
        idle_check := #{child := #{pid := Pid, monitor := Monitor}, previous := Previous}
    } = State
) ->
    _ = demonitor(Monitor, [flush]),
    {noreply, accept_idle_check(Result, Previous, State#{idle_check := undefined})};
handle_info(
    {'DOWN', Monitor, process, _, _},
    #{
        idle_check := #{child := #{monitor := Monitor}}
    } = State
) ->
    {noreply, retry_idle_check(State#{idle_check := undefined})};
handle_info({'DOWN', Monitor, process, _, Reason}, #{reader := #{monitor := Monitor}} = State) ->
    {noreply, finish({error, {reference_stream, Reason}}, State#{reader := undefined})};
handle_info({'DOWN', Monitor, process, _, _}, #{operations := Operations} = State) ->
    Kept = maps:filter(fun(_, #{worker := #{monitor := Ref}}) -> Ref =/= Monitor end, Operations),
    {noreply, admit(State#{operations := Kept})};
handle_info(_, State) ->
    {noreply, State}.

-doc false.
-spec terminate(term(), state()) -> ok.
terminate(_, State) ->
    _ = shutdown(State),
    ok.

-doc false.
-spec format_status(gen_server:format_status()) -> gen_server:format_status().
format_status(Status) ->
    maps:without([message, log, reason], Status#{state => redacted}).

-doc "Open the stream owner exactly once when the user first advances the cursor.".
-spec ensure_reader(state()) -> state().
ensure_reader(#{reader := undefined, terminal := undefined, context := Context} = State) ->
    Runner = self(),
    Ref = make_ref(),
    Reader = child(fun() ->
        read_connection(Runner, Context, #{delay => 500, failures => 0, history_ref => Ref})
    end),
    State#{reader := Reader#{history_ref => Ref}};
ensure_reader(State) ->
    State.

-doc "Allow the reader to pull one more event only after queued outputs have been consumed.".
-spec advance_reader(state()) -> state().
advance_reader(
    #{
        reader := #{pid := Reader},
        reader_waiting := true,
        terminal := undefined,
        results := Results
    } = State
) ->
    case queue:is_empty(Results) of
        true ->
            _ = Reader ! next_event,
            State#{reader_waiting := false};
        false ->
            State
    end;
advance_reader(State) ->
    State.

-doc "Apply observed session state before admitting or publishing any work.".
-spec observe(anthropic_session_view:view(), state()) -> state().
observe(View, State) ->
    Updated = State#{view := View},
    case anthropic_session_view:ended(View) of
        true -> finish(eof, Updated);
        false -> schedule_idle(admit(cancel_revoked(Updated)))
    end.

-doc "Notify a pending worker only about observed idle with no locally active tool thread.".
-spec notify_idle(state()) -> state().
notify_idle(
    #{owner := Owner, idle_notify := Notice, operations := Operations, terminal := undefined} =
        State
) when is_reference(Notice), map_size(Operations) =:= 0 ->
    Owner ! {session_idle, Notice},
    State;
notify_idle(State) ->
    State.

-doc "Stop local workers when the session no longer accepts their result.".
-spec cancel_revoked(state()) -> state().
cancel_revoked(#{view := View, operations := Operations} = State) ->
    maps:foreach(
        fun(Id, #{worker := #{pid := Worker}, ref := Ref} = Op) ->
            CanPublishStopped =
                maps:get(stopped_result, Op, false) andalso
                    anthropic_session_view:accepts_stopped_result(Id, View),
            case CanPublishStopped orelse anthropic_session_view:accepted(Id, View) of
                true -> ok;
                false -> Worker ! {anthropic_cancel, Ref}
            end
        end,
        Operations
    ),
    State.

-doc "Start enabled calls in event order up to the configured concurrency, with one call per session thread.".
-spec admit(state()) -> state().
admit(#{terminal := undefined, view := View} = State) ->
    lists:foldl(fun admit_choice/2, State, anthropic_session_view:ready(View));
admit(State) ->
    State.

-doc "Distinguish a denied or unavailable tool from a runnable tool with available capacity.".
-spec admit_choice(anthropic_session_view:choice(), state()) -> state().
admit_choice(
    #{call := #{id := Id, name := Name, thread := Thread} = Call, confirmation := Confirmation} =
        Choice,
    #{
        context := #{registry := Registry, concurrency := Limit, stopped_tool := OnStopped},
        operations := Operations,
        view := View
    } = State
) ->
    case Confirmation =:= deny orelse not maps:is_key(Name, Registry) of
        true ->
            yield(Choice, undefined, false, State#{view := anthropic_session_view:handled(Id, View)});
        false ->
            Busy = lists:any(
                fun(#{choice := #{call := #{thread := Active}}}) -> Active =:= Thread end,
                maps:values(Operations)
            ),
            case not Busy andalso (Limit =:= infinity orelse map_size(Operations) < Limit) of
                true ->
                    Runner = self(),
                    Ref = make_ref(),
                    Work = child(fun() ->
                        CallContext = #{
                            ref => Ref, deadline => erlang:monotonic_time(millisecond) + ?TOOL_MS
                        },
                        Result = anthropic_tool:result(
                            Registry, maps:with([id, name, input], Call), CallContext
                        ),
                        ok = recover_interrupted_tool(Result, OnStopped, Ref),
                        _ = Runner ! {tool_done, Id, Ref, Result},
                        ok
                    end),
                    State#{
                        view := anthropic_session_view:handled(Id, View),
                        operations := Operations#{
                            Id => #{worker => Work, ref => Ref, phase => tool, choice => Choice}
                        }
                    };
                false ->
                    State
            end
    end.

-doc "Run bounded local restoration after a stopped callback before allowing the runner to publish its outcome.".
-spec recover_interrupted_tool(anthropic_tool:result(), stopped_tool(), reference()) -> ok.
recover_interrupted_tool({error, #{reason := Interrupted}}, OnStopped, Ref) when
    is_function(OnStopped, 1), (Interrupted =:= cancelled orelse Interrupted =:= deadline)
->
    Deadline = erlang:monotonic_time(millisecond) + ?CLEANUP,
    Context = #{ref => Ref, deadline => Deadline},
    _ = anthropic_callback:run(Ref, Deadline, fun() -> OnStopped(Context) end),
    ok;
recover_interrupted_tool(_, _, _) ->
    ok.

-doc "Publish only results for calls the latest view still accepts.".
-spec after_tool(
    binary(),
    anthropic_tool:result(),
    operation(),
    state()
) -> state().
after_tool(
    Id,
    Result,
    #{worker := #{monitor := Monitor}, choice := #{call := #{name := Name} = Call} = Choice} = Op,
    #{view := View, operations := Operations} = State
) ->
    _ = demonitor(Monitor, [flush]),
    case {anthropic_session_view:accepted(Id, View), Result} of
        {true, {ok, Block}} ->
            Event = anthropic_session_view:result_event(Call, Block),
            publish(Id, Event, Op, State);
        {true, {error, #{reason := deadline, cleanup := confirmed}}} ->
            Event = interrupted_event(Call, <<"tool '", Name/binary, "' timed out">>),
            publish(Id, Event, Op, State);
        {false, {error, #{reason := cancelled, cleanup := confirmed}}} ->
            Text =
                <<"tool '", Name/binary,
                    "' was stopped, and may have already done some or all of its work">>,
            Event = interrupted_event(Call, Text),
            case anthropic_session_view:accepts_stopped_result(Id, View) of
                true ->
                    publish(Id, Event, Op#{stopped_result => true}, State);
                false ->
                    admit(
                        yield(Choice, Event, false, State#{
                            operations := maps:remove(Id, Operations)
                        })
                    )
            end;
        {true, {error, {toolset_usage, _}} = Error} ->
            finish(Error, State#{operations := maps:remove(Id, Operations)});
        _ ->
            admit(
                yield(Choice, undefined, false, State#{operations := maps:remove(Id, Operations)})
            )
    end.

-doc "Build an observed error event using the original tool kind and ID.".
-spec interrupted_event(anthropic_session_view:call_event(), binary()) ->
    anthropic_session_view:event_params().
interrupted_event(#{id := Id} = Call, Text) ->
    anthropic_session_view:result_event(Call, #{
        type => tool_result, tool_use_id => Id, is_error => true, content => Text
    }).

-doc "Submit the tool result on the existing Events resource with its own finite request budget.".
-spec publish(binary(), anthropic_session_view:event_params(), operation(), state()) -> state().
publish(
    Id,
    Event,
    #{choice := #{call := #{name := Name}}} = Op,
    #{
        context := #{
            client := Client, id := Session, options := Options, send_window := SendWindow
        },
        operations := Operations
    } = State
) ->
    Runner = self(),
    Ref = make_ref(),
    Stopping = atomics:new(1, []),
    Sequence = atomics:new(1, []),
    Posting = #{
        client => Client,
        options => Options,
        stopping => Stopping,
        began_at => erlang:monotonic_time(millisecond),
        send_window => SendWindow,
        sequence => Sequence
    },
    Worker = child(fun() ->
        {Observed, Posted} =
            case
                anthropic_callback:run(Ref, infinity, fun() ->
                    post_tool_result(
                        Posting,
                        #{session_id => Session, events => [Event]},
                        Name
                    )
                end)
            of
                {ok, Result} -> Result;
                _ -> {Event, false}
            end,
        _ = Runner ! {published, Id, Ref, Observed, Posted},
        ok
    end),
    State#{
        operations := Operations#{
            Id := Op#{
                worker := Worker, phase := publish, ref := Ref, stopping => Stopping
            }
        }
    }.

-type result_post() :: #{
    session_id := binary(), events := [anthropic_session_view:event_params(), ...]
}.
-type posting_outcome() :: {anthropic_session_view:event_params(), boolean()}.
-type posting_context() :: #{
    client := anthropic_client:client(),
    options := request_options(),
    stopping := atomics:atomics_ref(),
    began_at := integer(),
    send_window := fun(() -> pos_integer()),
    sequence := atomics:atomics_ref()
}.

-doc "Report the accepted event, making one replacement when the service refuses a tool result.".
-spec post_tool_result(posting_context(), result_post(), binary()) ->
    posting_outcome().
post_tool_result(Context, #{events := [Event]} = Params, Name) ->
    case post_with_retry(Context, Params) of
        {ok, _} ->
            {Event, true};
        {error, {http_error, #{status := Status} = Failure}} when Status =:= 400; Status =:= 413 ->
            case cleanup_confirmed(Failure) of
                true ->
                    Detail = refusal_detail(Status, maps:get(body, Failure, undefined)),
                    Message =
                        <<"The API refused the result of tool '", Name/binary, "': ",
                            Detail/binary>>,
                    Refusal = Event#{
                        is_error := true, content := [#{type => <<"text">>, text => Message}]
                    },
                    case post_with_retry(Context, Params#{events := [Refusal]}) of
                        {ok, _} -> {Refusal, true};
                        _ -> {Event, false}
                    end;
                false ->
                    {Event, false}
            end;
        _ ->
            {Event, false}
    end.

-doc "Retry transient failures while active. During drain allow a final attempt at the end of the send window.".
-spec post_with_retry(posting_context(), result_post()) -> anthropic_http:dispatch_result().
post_with_retry(#{client := Client, options := Options, sequence := Seq} = Posting, Params) ->
    Attempt = atomics:add_get(Seq, 1, 1) - 1,
    Timeouts = maps:get(timeout, Options, #{}),
    Budget = min(maps:get(total_ms, Timeouts, infinity), ?FIRST_POST_MS bsl min(Attempt, 4)),
    Result = anthropic_client_beta_sessions_events:send(
        Client, Params, Options#{timeout => Timeouts#{total_ms => Budget}}
    ),
    case transient_post_failure(Result) of
        false ->
            Result;
        true ->
            Delay = min(30000, 1000 bsl min(Attempt, 5)),
            RetryAt = erlang:monotonic_time(millisecond) + Delay div 2 + rand:uniform(Delay div 2),
            case wait_to_post(Posting, RetryAt) of
                true -> post_with_retry(Posting, Params);
                false -> Result
            end
    end.

-doc "Notice drain during backoff. The owned publisher is cancelled independently on lease loss or owner death.".
-spec wait_to_post(posting_context(), integer()) -> boolean().
wait_to_post(#{stopping := Stopping, began_at := Began, send_window := Window} = Posting, RetryAt) ->
    Now = erlang:monotonic_time(millisecond),
    case atomics:get(Stopping, 1) of
        1 ->
            case Began + Window() - Now of
                Left when Left > 0 ->
                    receive
                    after Left -> true
                    end;
                _ ->
                    false
            end;
        0 when Now >= RetryAt ->
            true;
        0 ->
            receive
            after min(100, RetryAt - Now) -> wait_to_post(Posting, RetryAt)
            end
    end.

-doc "Only retry a transient service or transport failure with no pending release.".
-spec transient_post_failure(anthropic_http:dispatch_result()) -> boolean().
transient_post_failure({error, {http_error, #{status := Status} = Failure}}) ->
    cleanup_confirmed(Failure) andalso
        (Status < 400 orelse Status >= 500 orelse lists:member(Status, [408, 409, 429]));
transient_post_failure({error, timeout}) ->
    true;
transient_post_failure({error, {connection_failed, _}}) ->
    true;
transient_post_failure({error, {invalid_response, _}}) ->
    true;
transient_post_failure(_) ->
    false.

-doc "Require verified transport release before replacing a refused event.".
-spec cleanup_confirmed(#{atom() => term()}) -> boolean().
cleanup_confirmed(#{upload_cleanup := unconfirmed}) -> false;
cleanup_confirmed(#{entity_failure := #{cleanup := unconfirmed}}) -> false;
cleanup_confirmed(_) -> true.

-doc "Format the service text or JSON detail, using the HTTP status if the body is absent.".
-spec refusal_detail(400 | 413, json:decode_value() | undefined) -> binary().
refusal_detail(_, Body) when is_binary(Body), byte_size(Body) > 0 ->
    case unicode:characters_to_binary(Body) of
        Text when is_binary(Text) -> Text;
        _ -> <<"Response body is not valid UTF-8">>
    end;
refusal_detail(Status, Body) ->
    Prefix = <<"Error code: ", (integer_to_binary(Status))/binary>>,
    case Body of
        undefined -> Prefix;
        <<>> -> Prefix;
        _ -> iolist_to_binary([Prefix, <<" - ">>, json:encode(Body)])
    end.

-doc "Deliver one result containing the observed event, result publication flag and original ID.".
-spec yield(
    anthropic_session_view:choice(),
    anthropic_session_view:event_params() | undefined,
    boolean(),
    state()
) -> state().
yield(
    #{call := #{id := Id, name := Name, event := Event}, confirmation := Confirmation},
    Result,
    Posted,
    #{results := Results} = State
) ->
    IsError =
        case Result of
            #{is_error := true} -> true;
            _ -> false
        end,
    Outcome = #{
        tool_use_id => Id,
        name => Name,
        event => Event,
        result => Result,
        is_error => IsError,
        posted => Posted,
        confirmation => Confirmation
    },
    deliver(State#{results := queue:in(Outcome, Results)}).

-doc "Rearm the monotonic idle timeout only when the most recent server idle has no work remaining.".
-spec schedule_idle(state()) -> state().
schedule_idle(#{idle_check := Check} = State) when Check =/= undefined ->
    State;
schedule_idle(
    #{context := #{idle := Idle}, view := View, operations := Operations, idle_timer := Current} =
        State
) ->
    cancel_timer(Current),
    case {Idle, anthropic_session_view:idle_since(View), map_size(Operations)} of
        {Limit, Since, 0} when is_integer(Limit), is_integer(Since) ->
            Ms = max(0, Since + Limit - erlang:monotonic_time(millisecond)),
            State#{idle_timer := erlang:start_timer(Ms, self(), idle)};
        _ ->
            State#{idle_timer := undefined}
    end.

-doc "Read authoritative status and history after the idle deadline while retaining the active SSE reader.".
-spec confirm_idle(state()) -> state().
confirm_idle(#{context := #{options := Options} = Context, view := View} = State) ->
    Runner = self(),
    Ref = make_ref(),
    Request = reader_options(Options, 0),
    #{timeout := #{total_ms := Total}} = Request,
    Deadline = erlang:monotonic_time(millisecond) + Total,
    Worker = child(fun() ->
        Result =
            case
                anthropic_callback:run(Ref, Deadline, fun() ->
                    history(Context#{options := Request})
                end)
            of
                {ok, Outcome} -> Outcome;
                {error, _} = Error -> Error
            end,
        Runner ! {idle_history, self(), Result},
        ok
    end),
    State#{idle_check := #{child => Worker, ref => Ref, previous => View}}.

-doc "Ignore an idle check superseded by newer SSE events and accept only corroborated termination.".
-spec accept_idle_check(history_result(), anthropic_session_view:view(), state()) -> state().
accept_idle_check(Result, Previous, #{view := Previous, operations := Ops} = State) when
    map_size(Ops) =:= 0
->
    case Result of
        {ok, Status, Events} ->
            Replayed = anthropic_session_view:rebuild(Events, Previous),
            accept_idle_status(Status, Replayed, State);
        {error, _} ->
            retry_idle_check(State)
    end;
accept_idle_check(_, _, State) ->
    schedule_idle(State).

-doc "Apply fresh status ahead of historical idle and check for new tool work.".
-spec accept_idle_status(binary(), anthropic_session_view:view(), state()) -> state().
accept_idle_status(Status, View, State) when
    Status =:= <<"archived">>; Status =:= <<"terminated">>
->
    finish(eof, State#{view := View});
accept_idle_status(<<"idle">>, View, State) ->
    case {anthropic_session_view:idle_since(View), anthropic_session_view:ready(View)} of
        {Since, []} when is_integer(Since) -> finish(eof, State#{view := View});
        _ -> observe(View, State)
    end;
accept_idle_status(_, View, State) ->
    observe(anthropic_session_view:record_activity(View), State).

-doc "Retry an unconfirmed idle check without treating a failed read as successful termination.".
-spec retry_idle_check(state()) -> state().
retry_idle_check(#{view := View, operations := Operations} = State) ->
    case anthropic_session_view:idle_since(View) =/= undefined andalso map_size(Operations) =:= 0 of
        true -> State#{idle_timer := erlang:start_timer(500, self(), idle)};
        false -> schedule_idle(State)
    end.

-doc "Cancel a pending idle timer. Stale timer messages are ignored by handle_info/2.".
-spec cancel_timer(reference() | undefined) -> ok.
cancel_timer(undefined) ->
    ok;
cancel_timer(Timer) ->
    _ = erlang:cancel_timer(Timer),
    ok.

-doc "Reply with the next buffered tool dispatch, or report EOF after the buffer is drained.".
-spec deliver(state()) -> state().
deliver(#{waiting := undefined} = State) ->
    State;
deliver(#{waiting := From, results := Results, terminal := Terminal} = State) ->
    case queue:out(Results) of
        {{value, Result}, Rest} ->
            _ = gen_server:reply(From, {ok, Result}),
            State#{waiting := undefined, idle_notify := undefined, results := Rest};
        {empty, _} when Terminal =/= undefined ->
            _ = gen_server:reply(From, Terminal),
            State#{waiting := undefined, idle_notify := undefined};
        {empty, _} ->
            State
    end.

-doc "Stop accepting work and preserve the terminal reason through bounded cleanup.".
-spec finish(eof | error_result(), state()) -> state().
finish(Terminal, State) ->
    Stopping =
        case Terminal of
            eof -> drain_publications(State);
            _ -> State
        end,
    {Cleanup, Closed} = shutdown(Stopping),
    Outcome =
        case {Terminal, Cleanup} of
            {eof, {error, _}} -> Cleanup;
            _ -> Terminal
        end,
    deliver(Closed#{terminal := Outcome}).

-doc "Stop submitting new tools and allow already started result posts to drain within the runner shutdown window.".
-spec drain_publications(state()) -> state().
drain_publications(#{operations := Operations} = State) ->
    Publishers = [
        Id
     || {Id, #{phase := publish, stopping := Flag}} <- maps:to_list(Operations),
        atomics:put(Flag, 1, 1) =:= ok
    ],
    lists:foreach(
        fun
            (#{phase := tool, worker := #{pid := Pid}, ref := Ref}) ->
                Pid ! {anthropic_cancel, Ref};
            (_) ->
                ok
        end,
        maps:values(Operations)
    ),
    drain_publications(Publishers, erlang:monotonic_time(millisecond) + ?DRAIN_MS, State).

-doc "Keep observed outcomes and wait for monitored publisher exit without admitting another tool.".
-spec drain_publications([binary()], integer(), state()) -> state().
drain_publications([], _, State) ->
    State;
drain_publications(
    [Id | Rest],
    Deadline,
    #{
        operations := Operations, owner_monitor := OwnerMonitor
    } = State
) ->
    #{ref := Ref, worker := #{monitor := Monitor}, choice := Choice} = maps:get(Id, Operations),
    receive
        {published, Id, Ref, Event, Posted} ->
            Next = yield(Choice, Event, Posted, State),
            drain_publications([Id | Rest], Deadline, Next);
        {'DOWN', Monitor, process, _, normal} ->
            drain_publications(Rest, Deadline, State#{operations := maps:remove(Id, Operations)});
        {'DOWN', OwnerMonitor, process, _, _} ->
            State
    after anthropic_retry:remaining(Deadline) ->
        State
    end.

-doc "Cancel owned activity and require monitored termination before reporting a confirmed local close.".
-spec shutdown(state()) -> {ok | error_result(), state()}.
shutdown(
    #{
        reader := Reader,
        operations := Operations,
        idle_timer := Timer,
        idle_check := IdleCheck,
        cleanup := Confirmation,
        context := #{close_hooks := Hooks} = Context
    } = State
) ->
    cancel_timer(Timer),
    Children =
        case Reader of
            undefined ->
                [];
            #{pid := ReaderPid, monitor := ReaderMonitor} ->
                stop_reader(Reader),
                [#{pid => ReaderPid, monitor => ReaderMonitor}]
        end,
    Workers = maps:values(Operations),
    lists:foreach(
        fun(#{worker := #{pid := Pid}, ref := Ref}) -> Pid ! {anthropic_cancel, Ref} end, Workers
    ),
    IdleChildren =
        case IdleCheck of
            #{child := #{pid := Pid} = IdleChild, ref := Ref} ->
                Pid ! {anthropic_cancel, Ref},
                [IdleChild];
            undefined ->
                []
        end,
    All = IdleChildren ++ Children ++ [Worker || #{worker := Worker} <- Workers],
    Deadline = erlang:monotonic_time(millisecond) + ?CLEANUP,
    Clean =
        case await_children(All, Deadline) of
            ok ->
                close_tools(Hooks, Deadline);
            {error, _} = Error ->
                _ = close_tools(Hooks, Deadline),
                Error
        end,
    Outcome = record_cleanup(Clean, Confirmation),
    {Outcome, State#{
        reader := undefined,
        operations := #{},
        idle_timer := undefined,
        idle_check := undefined,
        context := Context#{close_hooks := []}
    }}.

-doc "Run explicitly registered hooks in order within the shared cleanup deadline.".
-spec close_tools([close_hook()], integer()) -> ok | {error, cleanup_timeout}.
close_tools([], _) ->
    ok;
close_tools([Hook | Rest], Deadline) ->
    Ref = make_ref(),
    Result = anthropic_callback:run(Ref, Deadline, fun() ->
        Hook(#{ref => Ref, deadline => Deadline})
    end),
    case Result of
        {ok, ok} ->
            close_tools(Rest, Deadline);
        {error, timeout} ->
            {error, cleanup_timeout};
        _ ->
            logger:warning("Anthropic Session tool cleanup callback failed"),
            close_tools(Rest, Deadline)
    end.

-doc "Never overwrite an earlier unconfirmed cleanup with an empty subsequent shutdown.".
-spec record_cleanup(ok | {error, cleanup_timeout}, atomics:atomics_ref()) ->
    ok | {error, cleanup_timeout}.
record_cleanup(ok, Confirmation) ->
    _ = atomics:compare_exchange(Confirmation, 1, 0, 1),
    cleanup_result(Confirmation);
record_cleanup({error, _} = Error, Confirmation) ->
    _ = atomics:put(Confirmation, 1, 2),
    Error.

-doc "Wake a blocked SSE pull using its actual HTTP operation reference, then request reader exit.".
-spec stop_reader(reader()) -> ok.
stop_reader(#{pid := Pid, stream_ref := Ref, history_ref := History}) when is_reference(Ref) ->
    Pid ! stop,
    Pid ! {anthropic_cancel, Ref},
    Pid ! {anthropic_cancel, History},
    ok;
stop_reader(#{pid := Pid, history_ref := History}) ->
    Pid ! stop,
    Pid ! {anthropic_cancel, History},
    ok.

-doc "Observe DOWN for each child, retiring unresponsive children and returning cleanup_timeout.".
-spec await_children([child()], integer()) -> ok | {error, cleanup_timeout}.
await_children([], _) ->
    ok;
await_children([#{pid := Pid, monitor := Monitor} | Rest], Deadline) ->
    receive
        {'DOWN', Monitor, process, Pid, normal} ->
            await_children(Rest, Deadline);
        {'DOWN', Monitor, process, Pid, _} ->
            _ = await_children(Rest, Deadline),
            {error, cleanup_timeout}
    after max(0, Deadline - erlang:monotonic_time(millisecond)) ->
        exit(Pid, kill),
        _ = await_children(Rest, Deadline),
        {error, cleanup_timeout}
    end.

-doc "Start one monitored child within the runner's local lifecycle.".
-spec child(fun(() -> ok)) -> child().
child(Run) ->
    Owner = self(),
    {Pid, Monitor} = spawn_monitor(Run),
    _ = spawn(fun() -> watch_child(Owner, Pid) end),
    #{pid => Pid, monitor => Monitor}.

-doc "Retire an owned child if the coordinator exits without completing its shutdown handler.".
-spec watch_child(pid(), pid()) -> ok.
watch_child(Owner, Child) ->
    Parent = monitor(process, Owner),
    Worker = monitor(process, Child),
    receive
        {'DOWN', Parent, process, Owner, _} ->
            _ = exit(Child, kill),
            receive
                {'DOWN', Worker, process, Child, _} -> ok
            end;
        {'DOWN', Worker, process, Child, _} ->
            ok
    end.

-type connection_budget() :: #{
    delay := pos_integer(), failures := non_neg_integer(), history_ref := reference()
}.

-doc "Open SSE first, then retrieve status and replay history before reading live events.".
-spec read_connection(pid(), context(), connection_budget()) -> ok.
read_connection(
    Runner,
    #{client := Client, id := Id, options := Options} = Context,
    #{delay := Backoff, failures := Failures, history_ref := History} = Budget
) ->
    Request = reader_options(Options, Failures),
    case anthropic_client_beta_sessions_events:stream(Client, #{session_id => Id}, Request) of
        {ok, Stream} ->
            Runner ! {reader_open, self(), anthropic_stream:operation_ref(Stream)},
            {Observed, NextBudget} =
                try
                    Deadline = anthropic_resource_request:deadline(Client, Request),
                    case
                        anthropic_callback:run(History, Deadline, fun() ->
                            history(Context#{options := Request})
                        end)
                    of
                        {ok, {ok, Status, Events}} ->
                            _ = Runner ! {history, self(), Status, Events},
                            {Result, NextBackoff} = read_events(Runner, Stream, Backoff),
                            {Result, Budget#{delay := NextBackoff, failures := 0}};
                        {ok, {error, _} = Error} ->
                            {Error, Budget#{failures := Failures + 1}};
                        {error, cancelled} ->
                            {stopped, Budget};
                        {error, _} = Error ->
                            {Error, Budget#{failures := Failures + 1}}
                    end
                catch
                    Class:Reason:Stack ->
                        _ = anthropic_stream:close(Stream),
                        erlang:raise(Class, Reason, Stack)
                end,
            case anthropic_stream:close(Stream) of
                ok ->
                    reconnect(Observed, Runner, Context, NextBudget);
                {error, Cleanup} ->
                    report_reader_error(Runner, #{reason => Observed, cleanup => {error, Cleanup}}),
                    exit(cleanup_timeout)
            end;
        {error, Error} ->
            reconnect({error, Error}, Runner, Context, Budget#{failures := Failures + 1})
    end.

-doc "Bound each connection handoff and history request at 15 seconds, doubling up to 240 seconds on setup failure.".
-spec reader_options(request_options(), non_neg_integer()) -> request_options().
reader_options(Options, Failures) ->
    Budget = 15000 bsl min(Failures, 4),
    Timeouts = maps:get(timeout, Options, #{}),
    Total =
        case maps:get(total_ms, Timeouts, undefined) of
            undefined -> Budget;
            Limit -> min(Limit, Budget)
        end,
    Options#{timeout => Timeouts#{total_ms => Total}}.

-doc "Read session status and paginate through authoritative tool and lifecycle history.".
-spec history(context()) -> history_result().
history(#{client := Client, id := Id, options := Options}) ->
    case anthropic_client_beta_sessions:retrieve(Client, #{session_id => Id}, Options) of
        {ok, #{<<"status">> := Status}} ->
            case
                anthropic_client_beta_sessions_events:list(
                    Client, #{session_id => Id, limit => 1000, types => history_types()}, Options#{
                        mode => page
                    }
                )
            of
                {ok, Page} ->
                    Fold = #{
                        'fun' => fun(Each, Acc) ->
                            {cont, lists:reverse(anthropic_page:items(Each), Acc)}
                        end,
                        acc => []
                    },
                    case anthropic_page:fold_pages(Page, Fold, #{}) of
                        {ok, Events} -> {ok, Status, lists:reverse(Events)};
                        {error, _} = Error -> Error
                    end;
                {error, _} = Error ->
                    Error
            end;
        {error, _} = Error ->
            Error;
        _ ->
            {error, invalid_session_runner}
    end.

-doc "Request only events used to reconstruct tool dispatch, confirmations and session status.".
-spec history_types() -> [<<_:64, _:_*8>>, ...].
history_types() ->
    [
        <<"agent.tool_use">>,
        <<"agent.custom_tool_use">>,
        <<"agent.tool_result">>,
        <<"user.tool_result">>,
        <<"user.custom_tool_result">>,
        <<"user.tool_confirmation">>,
        <<"session.status_idle">>,
        <<"session.status_running">>,
        <<"session.status_rescheduled">>,
        <<"session.status_terminated">>,
        <<"session.thread_status_running">>,
        <<"session.thread_status_rescheduled">>,
        <<"session.thread_status_idle">>,
        <<"session.thread_status_terminated">>
    ].

-type reader_result() :: stopped | reconnect | {error, term()}.
-type reader_failure() ::
    client_closed
    | cleanup_timeout
    | {http_error, #{status := integer(), atom() => term()}}
    | #{reason := reader_result(), cleanup := {error, cleanup_timeout | invalid_stream_owner}}.

-doc "Deliver live events, reset the reconnect delay on progress, and honor stop between reads.".
-spec read_events(pid(), anthropic_stream:stream(), pos_integer()) ->
    {reader_result(), pos_integer()}.
read_events(Runner, Stream, Backoff) ->
    receive
        stop -> {stopped, Backoff}
    after 0 ->
        case anthropic_stream:next(Stream) of
            {ok, Event, Next} ->
                _ = Runner ! {session_event, self(), Event},
                receive
                    next_event -> read_events(Runner, Next, 500);
                    stop -> {stopped, Backoff}
                end;
            eos ->
                {reconnect, Backoff};
            {error, _} = Error ->
                {Error, Backoff}
        end
    end.

-doc "Reconnect after a jittered delay between half and the current budget, capped at ten seconds.".
-spec reconnect(reader_result(), pid(), context(), connection_budget()) -> ok.
reconnect(stopped, _, _, _) ->
    ok;
reconnect({error, client_closed}, Runner, _, _) ->
    report_reader_error(Runner, client_closed);
reconnect({error, cleanup_timeout}, Runner, _, _) ->
    report_reader_error(Runner, cleanup_timeout);
reconnect({error, {http_error, #{status := Status}} = Error}, Runner, _, _) when
    Status >= 400, Status < 500, Status =/= 408, Status =/= 409, Status =/= 429
->
    report_reader_error(Runner, Error);
reconnect(_, Runner, Context, #{delay := Backoff} = Budget) ->
    Half = Backoff div 2,
    Delay = Half + rand:uniform(Backoff - Half + 1) - 1,
    receive
        stop -> ok
    after Delay ->
        read_connection(Runner, Context, Budget#{delay := min(Backoff * 2, 10000)})
    end.

-doc "Return a non-retryable stream failure to the runner without exposing its request state.".
-spec report_reader_error(pid(), reader_failure()) -> ok.
report_reader_error(Runner, Error) ->
    _ = Runner ! {reader_error, self(), Error},
    ok.
