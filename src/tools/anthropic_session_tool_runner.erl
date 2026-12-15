%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT

-module(anthropic_session_tool_runner).

-moduledoc """
Run matching tools for a managed session. A separate reader owns the SSE
connection and retrieves session history before admitting tool calls.
Results are submitted only while the session accepts the call. The runner
borrows its Client and any externally supplied tools.
""".

-behaviour(gen_server).

-export([new/3, next/1, close/1]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2, terminate/2, format_status/1]).
-export_type([runner/0, params/0, options/0, error_reason/0, dispatch/0]).

-define(CLEANUP, 5000).
-define(TOOL_MS, 325000).
-define(IDLE_MS, 60000).

-opaque runner() :: #{pid := pid()}.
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
    | invalid_tool
    | {duplicate_tool, binary()}.
-type error_result() :: {error, error_reason()}.
-type next_result() :: {ok, dispatch()} | eof | error_result().
-type request_options() :: anthropic_resource_request:batch_id_options().
-type context() :: #{
    client := anthropic_client:client(),
    id := binary(),
    options := request_options(),
    registry := anthropic_tool:registry(),
    concurrency := pos_integer() | infinity,
    idle := timeout()
}.
-type child() :: #{pid := pid(), monitor := reference()}.
-type operation() :: #{
    worker := child(),
    ref := reference(),
    phase := tool | publish,
    choice := anthropic_session_view:choice()
}.
-type state() :: #{
    owner := pid(),
    owner_monitor := reference(),
    context := context(),
    reader := child() | undefined,
    reader_waiting := boolean(),
    view := anthropic_session_view:view(),
    operations := #{binary() => operation()},
    results := queue:queue(dispatch()),
    waiting := gen_server:from() | undefined,
    idle_timer := reference() | undefined,
    terminal := undefined | eof | error_result()
}.

-doc "Create a local session runner. It does not open SSE until the first next/1 call.".
-spec new(anthropic_client:client(), params(), options()) -> {ok, runner()} | error_result().
new(Client, #{session_id := Id, tools := Tools}, Options) when
    is_binary(Id), byte_size(Id) > 0, is_list(Tools), is_map(Options)
->
    Idle = maps:get(max_idle, Options, ?IDLE_MS),
    Concurrency = maps:get(max_concurrent_calls, Options, 1),
    case {valid_idle(Idle), valid_concurrency(Concurrency), anthropic_tool:registry(Tools)} of
        {true, true, {ok, Registry}} ->
            start(
                Client,
                #{id => Id, registry => Registry, idle => Idle, concurrency => Concurrency},
                Options
            );
        {_, _, {error, _} = Error} ->
            Error;
        _ ->
            {error, invalid_session_runner}
    end;
new(_, _, _) ->
    {error, invalid_session_runner}.

-doc "Wait for the next observed tool dispatch or the terminal session outcome.".
-spec next(runner()) -> next_result().
next(#{pid := Pid}) -> call(Pid, next).

-doc "Stop admitting tools and await reader and worker termination within the cleanup budget.".
-spec close(runner()) -> ok | error_result().
close(#{pid := Pid}) ->
    case call(Pid, close) of
        {error, closed} -> ok;
        Result -> Result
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
        concurrency := pos_integer() | infinity
    },
    options()
) -> {ok, runner()} | error_result().
start(Client, Partial, Options) ->
    case scoped(Client, maps:get(environment_key, Options, undefined)) of
        {ok, View} ->
            Tag = #{name => <<"x-stainless-helper">>, value => <<"session-tool-runner">>},
            Request = #{
                headers => [Tag | maps:get(headers, Options, [])],
                timeout => maps:get(timeout, Options, #{})
            },
            case
                gen_server:start(
                    ?MODULE, {self(), Partial#{client => View, options => Request}}, []
                )
            of
                {ok, Pid} -> {ok, #{pid => Pid}};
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
-spec init({pid(), context()}) -> {ok, state()}.
init({Owner, Context}) ->
    {ok, #{
        owner => Owner,
        owner_monitor => monitor(process, Owner),
        context => Context,
        reader => undefined,
        reader_waiting => false,
        operations => #{},
        waiting => undefined,
        results => queue:new(),
        view => anthropic_session_view:new(),
        idle_timer => undefined,
        terminal => undefined
    }}.

-doc false.
-spec handle_call(next | close, gen_server:from(), state()) ->
    {reply, next_result() | ok, state()}
    | {noreply, state()}
    | {stop, normal, ok | error_result(), state()}.
handle_call(_, {Pid, _}, #{owner := Owner} = State) when Pid =/= Owner ->
    {reply, {error, invalid_runner_owner}, State};
handle_call(close, _, State) ->
    {Outcome, Closed} = shutdown(State),
    {stop, normal, Outcome, Closed};
handle_call(next, _, #{waiting := Waiting} = State) when Waiting =/= undefined ->
    {reply, {error, busy}, State};
handle_call(next, From, State) ->
    {noreply, advance_reader(deliver(ensure_reader(State#{waiting := From})))}.

-doc false.
-spec handle_cast(term(), state()) -> {noreply, state()}.
handle_cast(_, State) -> {noreply, State}.

-doc false.
-spec handle_info(term(), state()) -> {noreply, state()} | {stop, normal, state()}.
handle_info({'DOWN', Monitor, process, _, _}, #{owner_monitor := Monitor} = State) ->
    {stop, normal, State};
handle_info({history, Reader, Status, Events}, #{reader := #{pid := Reader}} = State) ->
    Current = lists:foldl(fun anthropic_session_view:apply_event/2, maps:get(view, State), Events),
    case Status of
        <<"terminated">> -> {noreply, finish(eof, State#{view := Current})};
        <<"archived">> -> {noreply, finish(eof, State#{view := Current})};
        _ -> {noreply, observe(Current, State)}
    end;
handle_info({session_event, Reader, Event}, #{reader := #{pid := Reader}, view := View} = State) ->
    Updated = observe(anthropic_session_view:apply_event(Event, View), State#{
        reader_waiting := true
    }),
    {noreply, advance_reader(Updated)};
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
    {noreply, finish(eof, State#{idle_timer := undefined})};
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
    Reader = child(fun() -> read_connection(Runner, Context, 500) end),
    State#{reader := Reader};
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
    Updated = cancel_revoked(State#{view := View}),
    case anthropic_session_view:ended(View) of
        true -> finish(eof, Updated);
        false -> schedule_idle(admit(Updated))
    end.

-doc "Stop local workers when the session no longer accepts their result.".
-spec cancel_revoked(state()) -> state().
cancel_revoked(#{view := View, operations := Operations} = State) ->
    maps:foreach(
        fun(Id, #{worker := #{pid := Worker}, ref := Ref}) ->
            case anthropic_session_view:accepted(Id, View) of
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
        context := #{registry := Registry, concurrency := Limit},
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

-doc "Publish only results for calls the latest view still accepts.".
-spec after_tool(
    binary(),
    {ok, anthropic_tool:block()}
    | {error, #{reason := cancelled | deadline, cleanup := confirmed | unconfirmed}},
    operation(),
    state()
) -> state().
after_tool(
    Id,
    Result,
    #{worker := #{monitor := Monitor}, choice := #{call := Call} = Choice} = Op,
    #{view := View, operations := Operations} = State
) ->
    _ = demonitor(Monitor, [flush]),
    case {anthropic_session_view:accepted(Id, View), Result} of
        {true, {ok, Block}} ->
            Event = anthropic_session_view:result_event(Call, Block),
            publish(Id, Event, Op, State);
        {true, {error, #{reason := deadline}}} ->
            Content = #{
                type => tool_result,
                tool_use_id => Id,
                is_error => true,
                content => <<"Error: Tool timed out">>
            },
            publish(Id, anthropic_session_view:result_event(Call, Content), Op, State);
        _ ->
            admit(
                yield(Choice, undefined, false, State#{operations := maps:remove(Id, Operations)})
            )
    end.

-doc "Submit the tool result on the existing Events resource with its own finite request budget.".
-spec publish(binary(), anthropic_session_view:event_params(), operation(), state()) -> state().
publish(
    Id,
    Event,
    Op,
    #{
        context := #{client := Client, id := Session, options := Options},
        operations := Operations
    } = State
) ->
    Runner = self(),
    Ref = make_ref(),
    Worker = child(fun() ->
        Request = Options#{timeout => #{total_ms => 30000}, max_retries => 2},
        Posted =
            case
                anthropic_client_beta_sessions_events:send(
                    Client, #{session_id => Session, events => [Event]}, Request
                )
            of
                {ok, _} -> true;
                {error, _} -> false
            end,
        _ = Runner ! {published, Id, Ref, Event, Posted},
        ok
    end),
    State#{operations := Operations#{Id := Op#{worker := Worker, phase := publish, ref := Ref}}}.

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
            State#{waiting := undefined, results := Rest};
        {empty, _} when Terminal =/= undefined ->
            _ = gen_server:reply(From, Terminal),
            State#{waiting := undefined};
        {empty, _} ->
            State
    end.

-doc "Stop accepting work and preserve the terminal reason through bounded cleanup.".
-spec finish(eof | error_result(), state()) -> state().
finish(Terminal, State) ->
    {Cleanup, Closed} = shutdown(State),
    Outcome =
        case {Terminal, Cleanup} of
            {eof, {error, _}} -> Cleanup;
            _ -> Terminal
        end,
    deliver(Closed#{terminal := Outcome}).

-doc "Cancel owned activity and require monitored termination before reporting a confirmed local close.".
-spec shutdown(state()) -> {ok | error_result(), state()}.
shutdown(#{reader := Reader, operations := Operations, idle_timer := Timer} = State) ->
    cancel_timer(Timer),
    Children =
        case Reader of
            undefined -> [];
            _ -> [Reader]
        end,
    lists:foreach(fun(#{pid := Pid}) -> Pid ! stop end, Children),
    Workers = maps:values(Operations),
    lists:foreach(
        fun(#{worker := #{pid := Pid}, ref := Ref}) -> Pid ! {anthropic_cancel, Ref} end, Workers
    ),
    All = Children ++ [Worker || #{worker := Worker} <- Workers],
    Outcome = await_children(All, erlang:monotonic_time(millisecond) + ?CLEANUP),
    {Outcome, State#{reader := undefined, operations := #{}, idle_timer := undefined}}.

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
    {Pid, Monitor} = spawn_monitor(Run),
    #{pid => Pid, monitor => Monitor}.

-doc "Open SSE, retrieve session status and replay existing history before reading live events.".
-spec read_connection(pid(), context(), pos_integer()) -> ok.
read_connection(Runner, #{client := Client, id := Id, options := Options} = Context, Backoff) ->
    case anthropic_client_beta_sessions_events:stream(Client, #{session_id => Id}, Options) of
        {ok, Stream} ->
            Outcome =
                try
                    case history(Context) of
                        {ok, Status, Events} ->
                            _ = Runner ! {history, self(), Status, Events},
                            read_events(Runner, Stream);
                        {error, _} = Error ->
                            Error
                    end
                after
                    _ = anthropic_stream:close(Stream)
                end,
            reconnect(Outcome, Runner, Context, Backoff);
        {error, Error} ->
            reconnect({error, Error}, Runner, Context, Backoff)
    end.

-doc "Read session status and paginate through authoritative tool and lifecycle history.".
-spec history(context()) -> {ok, binary(), [anthropic_stream:event()]} | {error, term()}.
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

-doc "Deliver actual events and honor a close request between reads.".
-spec read_events(pid(), anthropic_stream:stream()) -> stopped | reconnect | {error, term()}.
read_events(Runner, Stream) ->
    receive
        stop -> stopped
    after 0 ->
        case anthropic_stream:next(Stream) of
            {ok, Event, Next} ->
                _ = Runner ! {session_event, self(), Event},
                receive
                    next_event -> read_events(Runner, Next);
                    stop -> stopped
                end;
            eos ->
                reconnect;
            {error, _} = Error ->
                Error
        end
    end.

-doc "Reconnect transient failures with capped exponential backoff and retain terminal HTTP errors.".
-spec reconnect(stopped | reconnect | {error, term()}, pid(), context(), pos_integer()) -> ok.
reconnect(stopped, _, _, _) ->
    ok;
reconnect({error, {http_error, #{status := Status}} = Error}, Runner, _, _) when
    Status >= 400, Status < 500, Status =/= 408, Status =/= 409, Status =/= 429
->
    _ = Runner ! {reader_error, self(), Error},
    ok;
reconnect(_, Runner, Context, Backoff) ->
    receive
        stop -> ok
    after Backoff ->
        read_connection(Runner, Context, min(Backoff * 2, 30000))
    end.
