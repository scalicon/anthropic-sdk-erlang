%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_environment_worker).

-moduledoc """
Run explicit local tools for work assigned to a self-hosted environment.
The worker takes over a lease with a heartbeat, services the Session and
stops the work if the lease is still held. The work credential is scoped
to a borrowed Client view for the item.
""".

-behaviour(gen_server).

-export([new/3, run/1, handle_item/2, close/1]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2, terminate/2, format_status/1]).
-export_type([worker/0, params/0, options/0, item/0, error_reason/0, tool_factory/0]).

-define(CLAIM_TTL, 300000).
-define(HEARTBEAT_MS, 30000).
-define(CLEANUP_MS, 5000).
-define(SESSION_RETRIES, 16#ffffffff).

-type params() :: #{environment_id => binary(), environment_key => binary(), worker_id => binary()}.
-type session_snapshot() :: #{binary() => json:decode_value()}.
-type tool_list() :: [anthropic_tool:candidate()].
-type tool_context() :: #{
    session := session_snapshot(),
    workdir := binary(),
    client := anthropic_client:client(),
    skill_directories := [binary()],
    memory_roots := [anthropic_session_memory:root_info()]
}.
-type tool_factory() :: fun((tool_context()) -> tool_list()).
-type options() :: #{
    tools => tool_list() | tool_factory(),
    workdir => binary(),
    max_file_bytes => 1..4294967295,
    headers => [anthropic_client:header()],
    max_idle => timeout(),
    max_concurrent_calls => pos_integer() | infinity,
    memory_sync_interval => 5000..4294967295 | null,
    memory_sync_deletions => enabled | log_only | disabled
}.
-type item() :: #{
    work_id => binary(),
    environment_id => binary(),
    session_id => binary() | undefined,
    environment_key => binary(),
    work_secret => binary()
}.
-type resolved_item() :: #{
    work_id := binary(),
    environment_id := binary(),
    session_id := binary() | undefined,
    environment_key => binary(),
    work_secret => binary()
}.
-opaque worker() :: #{pid := pid()}.
-type operation() :: #{
    pid := pid(), monitor := reference(), ref := reference(), from := gen_server:from()
}.
-type settings() :: #{
    client := anthropic_client:client(), params := params(), options := options()
}.
-type state() :: #{
    settings := settings(),
    owner := pid(),
    owner_monitor := reference(),
    operation := operation() | undefined,
    closing := boolean()
}.
-type error_reason() ::
    invalid_worker
    | invalid_item
    | invalid_worker_owner
    | closed
    | busy
    | lease_lost
    | cleanup_timeout
    | {scoped_client, binary()}
    | {worker_operation, term()}
    | #{reason := term(), cleanup := confirmed | {error, term()}}.
-type outcome() :: ok | {error, error_reason()}.
-type request() :: run | {handle_item, item()} | close.
-type work() :: #{
    client := anthropic_client:client(),
    item := resolved_item(),
    options := options(),
    ref := reference()
}.
-type skill_installation() :: anthropic_session_skills:installation().
-type memory_setup() :: #{
    handle := anthropic_session_memory:mount(),
    roots := [anthropic_session_memory:root_info()],
    interval := pos_integer()
}.
-type session_setup() :: #{
    parent := pid(),
    work := work(),
    skills := [binary()],
    memory => memory_setup(),
    lease_window := atomics:atomics_ref()
}.
-type drain_context() :: #{
    client := anthropic_client:client(), memory => memory_setup(), next_sync => integer()
}.
-type lease() :: #{
    expected := binary(), due := integer(), expires := integer(), ttl := pos_integer()
}.

-doc "Create a worker with an explicit tool list or workdir-backed factory, without filesystem or network I/O.".
-spec new(anthropic_client:client(), params(), options()) ->
    {ok, worker()} | {error, invalid_worker | closed}.
new(Client, Params, Options) when is_map(Params), is_map(Options) ->
    case valid_configuration(Params, Options) of
        true ->
            case
                gen_server:start(
                    ?MODULE, {self(), #{client => Client, params => Params, options => Options}}, []
                )
            of
                {ok, Pid} -> {ok, #{pid => Pid}};
                {error, _} -> {error, closed}
            end;
        false ->
            {error, invalid_worker}
    end;
new(_, _, _) ->
    {error, invalid_worker}.

-doc "Validate the supported options before claiming any item or starting a Session.".
-spec valid_configuration(params(), options()) -> boolean().
valid_configuration(Params, Options) ->
    Concurrency = maps:get(max_concurrent_calls, Options, 1),
    Idle = maps:get(max_idle, Options, 60000),
    Workdir = maps:get(workdir, Options, undefined),
    Limit = maps:get(max_file_bytes, Options, undefined),
    MemoryInterval = maps:get(memory_sync_interval, Options, null),
    maps:keys(Params) -- [environment_id, environment_key, worker_id] =:= [] andalso
        lists:all(
            fun(Value) -> is_binary(Value) andalso byte_size(Value) > 0 end, maps:values(Params)
        ) andalso
        maps:keys(Options) --
            [
                tools,
                workdir,
                max_file_bytes,
                headers,
                max_idle,
                max_concurrent_calls,
                memory_sync_interval,
                memory_sync_deletions
            ] =:=
            [] andalso
        valid_memory_options(
            MemoryInterval, Workdir, maps:get(memory_sync_deletions, Options, enabled)
        ) andalso
        is_list(maps:get(headers, Options, [])) andalso
        valid_tools(maps:get(tools, Options, undefined), Workdir) andalso
        (Limit =:= undefined orelse
            (is_integer(Limit) andalso Limit > 0 andalso Limit =< 16#ffffffff)) andalso
        (Concurrency =:= infinity orelse (is_integer(Concurrency) andalso Concurrency > 0)) andalso
        (Idle =:= infinity orelse (is_integer(Idle) andalso Idle >= 0 andalso Idle =< 16#ffffffff)).

-doc "Use milliseconds for the synchronization cadence and require a workdir for explicit sync.".
-spec valid_memory_options(term(), term(), term()) -> boolean().
valid_memory_options(Interval, Workdir, Mode) ->
    lists:member(Mode, [enabled, log_only, disabled]) andalso
        (Interval =:= null orelse
            (is_integer(Interval) andalso Interval >= 5000 andalso Interval =< 16#ffffffff andalso
                is_binary(Workdir) andalso Workdir =/= <<>>)).

-doc "Validate the explicit tool list, or require a workdir for deferred native tools or an application factory.".
-spec valid_tools(tool_list() | tool_factory() | undefined, binary() | undefined) -> boolean().
valid_tools(Tools, Workdir) when is_list(Tools) ->
    case anthropic_tool:registry(Tools) of
        {ok, _} -> Workdir =:= undefined orelse (is_binary(Workdir) andalso Workdir =/= <<>>);
        {error, _} -> false
    end;
valid_tools(Tools, Workdir) ->
    (Tools =:= undefined orelse is_function(Tools, 1)) andalso is_binary(Workdir) andalso
        Workdir =/= <<>>.

-doc "Poll and service items serially until the worker is closed or polling fails permanently.".
-spec run(worker()) -> outcome().
run(#{pid := Pid}) -> call(Pid, run).

-doc "Take over a single item using explicit fields or the corresponding worker environment variables.".
-spec handle_item(worker(), item()) -> outcome().
handle_item(#{pid := Pid}, Item) -> call(Pid, {handle_item, Item}).

-doc "Close the local worker and request cancellation of its current operation.".
-spec close(worker()) -> outcome() | {ok, pending}.
close(#{pid := Pid}) ->
    case call(Pid, close) of
        {error, closed} -> ok;
        Outcome -> Outcome
    end.

-doc "Call the worker process while preserving the public closed result.".
-spec call(pid(), request()) -> outcome() | {ok, pending}.
call(Pid, Request) ->
    try
        gen_server:call(Pid, Request, infinity)
    catch
        exit:{_, _} -> {error, closed}
    end.

-doc false.
-spec init({pid(), settings()}) -> {ok, state()}.
init({Owner, Settings}) ->
    {ok, #{
        owner => Owner,
        owner_monitor => monitor(process, Owner),
        settings => Settings,
        operation => undefined,
        closing => false
    }}.

-doc false.
-spec handle_call(request(), gen_server:from(), state()) ->
    {reply, outcome() | {ok, pending}, state()} | {noreply, state()} | {stop, normal, ok, state()}.
handle_call(close, _, #{operation := undefined} = State) ->
    {stop, normal, ok, State};
handle_call(close, _, #{operation := #{pid := Pid, ref := Ref}} = State) ->
    Pid ! {anthropic_cancel, Ref},
    {reply, {ok, pending}, State#{closing := true}};
handle_call(_, {Pid, _}, #{owner := Owner} = State) when Pid =/= Owner ->
    {reply, {error, invalid_worker_owner}, State};
handle_call(_, _, #{operation := Operation} = State) when Operation =/= undefined ->
    {reply, {error, busy}, State};
handle_call(Request, From, #{settings := Settings} = State) ->
    Worker = self(),
    Ref = make_ref(),
    {Pid, Monitor} = spawn_monitor(fun() ->
        _ = Worker ! {finished, Ref, execute(Request, Settings, Ref)}
    end),
    {noreply, State#{operation := #{pid => Pid, monitor => Monitor, ref => Ref, from => From}}}.

-doc false.
-spec handle_cast(term(), state()) -> {noreply, state()}.
handle_cast(_, State) -> {noreply, State}.

-doc false.
-spec handle_info(term(), state()) -> {noreply, state()} | {stop, normal, state()}.
handle_info({'DOWN', Ref, process, _, _}, #{owner_monitor := Ref, operation := undefined} = State) ->
    {stop, normal, State};
handle_info(
    {'DOWN', Ref, process, _, _},
    #{owner_monitor := Ref, operation := #{pid := Pid, ref := Op}} = State
) ->
    Pid ! {anthropic_cancel, Op},
    {noreply, State#{closing := true}};
handle_info(
    {finished, Ref, Outcome},
    #{operation := #{ref := Ref, monitor := Monitor, from := From}} = State
) ->
    _ = demonitor(Monitor, [flush]),
    _ = gen_server:reply(From, Outcome),
    finish(State#{operation := undefined});
handle_info(
    {'DOWN', Monitor, process, _, _}, #{operation := #{monitor := Monitor, from := From}} = State
) ->
    _ = gen_server:reply(From, {error, cleanup_timeout}),
    finish(State#{operation := undefined});
handle_info(_, State) ->
    {noreply, State}.

-doc false.
-spec terminate(term(), state()) -> ok.
terminate(_, #{operation := undefined}) ->
    ok;
terminate(_, #{operation := #{pid := Pid, ref := Ref}}) ->
    _ = Pid ! {anthropic_cancel, Ref},
    ok.

-doc false.
-spec format_status(gen_server:format_status()) -> gen_server:format_status().
format_status(Status) ->
    maps:without([message, log, reason], Status#{state => redacted}).

-doc "Stop the actor after an accepted close drains its active operation.".
-spec finish(state()) -> {noreply, state()} | {stop, normal, state()}.
finish(#{closing := true} = State) -> {stop, normal, State};
finish(State) -> {noreply, State}.

-doc "Resolve a single item or enter the poll loop with explicit environment credentials.".
-spec execute(run | {handle_item, item()}, settings(), reference()) -> outcome().
execute({handle_item, Input}, Settings, Ref) ->
    case resolve_item(Input, Settings) of
        {ok, Item} -> serve(Item, Settings, Ref);
        {error, _} = Error -> Error
    end;
execute(run, #{client := Client, params := Params, options := Options} = Settings, Ref) ->
    case Params of
        #{environment_id := Id, environment_key := Key} ->
            Poll = maps:merge(
                #{environment_id => Id, environment_key => Key}, maps:with([worker_id], Params)
            ),
            case
                anthropic_client_beta_environments_work:poller(Client, Poll, #{
                    auto_stop => false, drain => false, headers => maps:get(headers, Options, [])
                })
            of
                {ok, Cursor} ->
                    try
                        poll_items(Cursor, Settings, Ref)
                    after
                        _ = anthropic_environment_poller:close(Cursor)
                    end;
                {error, Error} ->
                    {error, {worker_operation, Error}}
            end;
        _ ->
            {error, invalid_worker}
    end.

-doc "Convert returned work to its local Session IDs and continue independently after an item failure.".
-spec poll_items(anthropic_environment_poller:poller(), settings(), reference()) -> outcome().
poll_items(Cursor, #{params := Params} = Settings, Ref) ->
    receive
        {anthropic_cancel, Ref} -> ok
    after 0 ->
        case anthropic_environment_poller:next(Cursor, Ref) of
            {ok, #{<<"id">> := Id, <<"environment_id">> := Env} = Item} ->
                Session =
                    case Item of
                        #{<<"data">> := #{<<"type">> := <<"session">>, <<"id">> := Sid}} -> Sid;
                        _ -> undefined
                    end,
                Work = #{
                    work_id => Id,
                    environment_id => Env,
                    session_id => Session,
                    environment_key => maps:get(environment_key, Params, <<>>),
                    work_secret => maps:get(<<"secret">>, Item, <<>>)
                },
                Outcome = serve(Work, Settings, Ref),
                Status =
                    case Outcome of
                        ok -> ok;
                        {error, _} -> error
                    end,
                _ = anthropic_environment_poller:work_outcome(Cursor, Status),
                case Outcome of
                    {error, #{reason := cancelled}} -> ok;
                    _ -> poll_items(Cursor, Settings, Ref)
                end;
            eof ->
                ok;
            {error, cancelled} ->
                ok;
            {error, Reason} ->
                {error, {worker_operation, Reason}}
        end
    end.

-doc "Resolve the explicitly named item variables with the pinned environment fallback order.".
-spec resolve_item(item(), settings()) -> {ok, resolved_item()} | {error, invalid_item}.
resolve_item(Input, #{params := Params}) when is_map(Input) ->
    Id = field(work_id, Input, #{}, "ANTHROPIC_WORK_ID"),
    Env = field(environment_id, Input, #{}, "ANTHROPIC_ENVIRONMENT_ID"),
    Session = field(session_id, Input, #{}, "ANTHROPIC_SESSION_ID"),
    Key = field(environment_key, Input, Params, "ANTHROPIC_ENVIRONMENT_KEY"),
    Secret = field(work_secret, Input, #{}, "ANTHROPIC_WORK_SECRET"),
    case is_binary(Id) andalso is_binary(Env) andalso is_binary(Session) of
        true ->
            {ok, #{
                work_id => Id,
                environment_id => Env,
                session_id => Session,
                environment_key => default_empty(Key),
                work_secret => default_empty(Secret)
            }};
        false ->
            {error, invalid_item}
    end;
resolve_item(_, _) ->
    {error, invalid_item}.

-doc "Resolve one approved setting without enumerating the process environment.".
-spec field(atom(), item(), params(), string()) -> binary() | undefined.
field(Key, Input, Defaults, Variable) ->
    case maps:get(Key, Input, undefined) of
        Value when is_binary(Value), byte_size(Value) > 0 -> Value;
        _ ->
            case maps:get(Key, Defaults, undefined) of
                Value when is_binary(Value), byte_size(Value) > 0 -> Value;
                _ ->
                    case os:getenv(Variable) of
                        false -> undefined;
                        "" -> undefined;
                        Text -> list_to_binary(Text)
                    end
            end
    end.

-doc "Convert absent item credentials to the empty fallback marker.".
-spec default_empty(binary() | undefined) -> binary().
default_empty(undefined) -> <<>>;
default_empty(Value) -> Value.

-doc "Prefer the per-item session token and claim the work before launching Session tools.".
-spec serve(resolved_item(), settings(), reference()) -> outcome().
serve(
    #{work_secret := Secret, environment_key := Key} = Item,
    #{client := Client, options := Options},
    Ref
) ->
    Token =
        case anthropic_environment_poller:item_token(#{<<"secret">> => Secret}) of
            undefined -> Key;
            Value -> Value
        end,
    case Token of
        <<>> ->
            {error, invalid_item};
        _ ->
            case anthropic_credentials:scope_bearer(Client, Token) of
                {ok, View} ->
                    claim(#{client => View, item => Item, options => Options, ref => Ref});
                {error, Error} ->
                    {error, {scoped_client, Error}}
            end
    end.

-doc "Initialize the optimistic heartbeat chain and avoid handling another worker's lease.".
-spec claim(work()) -> outcome().
claim(Work) ->
    case
        heartbeat_due(
            Work, <<"NO_HEARTBEAT">>, erlang:monotonic_time(millisecond) + ?CLAIM_TTL, 500
        )
    of
        {ok, Lease} -> run_claimed(Work, Lease);
        stop -> release_result(Work, ok);
        {error, cancelled} -> {error, #{reason => cancelled, cleanup => confirmed}};
        {error, heartbeat_cancelled} -> interrupted_heartbeat();
        {error, Reason} -> {error, {worker_operation, Reason}}
    end.

-doc "Read the assigned Session while heartbeats remain owned by the active work process.".
-spec run_claimed(work(), lease()) -> outcome().
run_claimed(#{item := #{session_id := undefined}} = Work, _) ->
    release_result(Work, ok);
run_claimed(#{item := #{session_id := _}} = Work, #{ttl := Ttl} = Lease) ->
    Parent = self(),
    Window = atomics:new(1, []),
    ok = atomics:put(Window, 1, Ttl),
    {Pid, Monitor} = spawn_monitor(fun() ->
        _ =
            Parent !
                {service, self(),
                    session(#{
                        parent => Parent, work => Work, skills => [], lease_window => Window
                    })}
    end),
    maintain(Work, Lease, #{pid => Pid, monitor => Monitor, lease_window => Window}).

-type service() :: #{pid := pid(), monitor := reference(), lease_window := atomics:atomics_ref()}.

-doc "Keep a claimed lease current and cancel its Session owner if the lease expires or is replaced.".
-spec maintain(work(), lease(), service()) -> outcome().
maintain(
    #{ref := Ref} = Work,
    #{expected := Expected, due := Due, expires := Expires},
    #{pid := Pid, monitor := Monitor, lease_window := Window} = Service
) ->
    receive
        {service, Pid, Result} ->
            case await_service(Service) of
                confirmed -> release_if_held(Work, Expires, Result);
                unconfirmed -> unconfirmed_service(Result)
            end;
        {'DOWN', Monitor, process, Pid, _} ->
            case finish_workspace_cleanup(Pid, erlang:monotonic_time(millisecond) + ?CLEANUP_MS) of
                confirmed ->
                    release_if_held(Work, Expires, {error, {worker_operation, session_failed}});
                unconfirmed ->
                    {error, #{reason => session_failed, cleanup => {error, cleanup_timeout}}}
            end;
        {anthropic_cancel, Ref} ->
            exit(Pid, shutdown),
            case await_service(Service) of
                confirmed -> release_if_held(Work, Expires, {error, cancelled});
                unconfirmed -> unconfirmed_service({error, cancelled})
            end
    after max(0, Due - erlang:monotonic_time(millisecond)) ->
        case heartbeat_due(Work, Expected, Expires, 500) of
            {ok, #{ttl := Ttl} = Lease} ->
                ok = atomics:put(Window, 1, Ttl),
                maintain(Work, Lease, Service);
            stop ->
                exit(Pid, shutdown),
                case await_service(Service) of
                    confirmed -> release_result(Work, ok);
                    unconfirmed -> {error, cleanup_timeout}
                end;
            {error, cancelled} ->
                exit(Pid, shutdown),
                case await_service(Service) of
                    confirmed -> release_if_held(Work, Expires, {error, cancelled});
                    unconfirmed -> unconfirmed_service({error, cancelled})
                end;
            {error, heartbeat_cancelled} ->
                exit(Pid, shutdown),
                case await_service(Service) of
                    confirmed ->
                        interrupted_heartbeat();
                    unconfirmed ->
                        {error, #{reason => cancelled, cleanup => {error, cleanup_timeout}}}
                end;
            {error, _} ->
                exit(Pid, shutdown),
                case await_service(Service) of
                    confirmed -> {error, lease_lost};
                    unconfirmed -> unconfirmed_service({error, lease_lost})
                end
        end
    end.

-doc "Keep the primary service failure when an owned installation could not be released.".
-spec unconfirmed_service(ok | {error, term()}) ->
    {error, cleanup_timeout | #{reason := term(), cleanup := {error, cleanup_timeout}}}.
unconfirmed_service(ok) ->
    {error, cleanup_timeout};
unconfirmed_service({error, Reason}) ->
    {error, #{reason => Reason, cleanup => {error, cleanup_timeout}}}.

-doc "Preserve cancellation and report the unresolved remote lease when its heartbeat was interrupted.".
-spec interrupted_heartbeat() ->
    {error, #{reason := cancelled, cleanup := {error, lease_unconfirmed}}}.
interrupted_heartbeat() ->
    {error, #{reason => cancelled, cleanup => {error, lease_unconfirmed}}}.

-doc "Release completed work only while the observed lease still permits a stop.".
-spec release_if_held(work(), integer(), ok | {error, term()}) -> outcome().
release_if_held(Work, Expires, Result) ->
    case erlang:monotonic_time(millisecond) < Expires of
        true -> release_result(Work, Result);
        false -> {error, lease_lost}
    end.

-doc "Retry transient heartbeats only while the lease remains valid, with bounded jitter and cancellation.".
-spec heartbeat_due(work(), binary(), integer(), pos_integer()) ->
    {ok, lease()} | stop | {error, term()}.
heartbeat_due(#{ref := Ref} = Work, Expected, Expires, Backoff) ->
    receive
        {anthropic_cancel, Ref} ->
            {error, cancelled}
    after 0 ->
        case erlang:monotonic_time(millisecond) < Expires of
            true ->
                case heartbeat_attempt(Work, Expected, Expires) of
                    {error, Reason} = Error ->
                        case retryable_heartbeat(Reason) of
                            true -> wait_retry(Work, Expected, Expires, Backoff);
                            false -> Error
                        end;
                    Outcome ->
                        Outcome
                end;
            false ->
                {error, lease_lost}
        end
    end.

-doc "Wait for the next heartbeat attempt or cancellation without extending the lease deadline.".
-spec wait_retry(work(), binary(), integer(), pos_integer()) ->
    {ok, lease()} | stop | {error, term()}.
wait_retry(#{ref := Ref} = Work, Expected, Expires, Backoff) ->
    Jitter = Backoff div 2 + rand:uniform(max(1, Backoff div 2)),
    Remaining = max(0, Expires - erlang:monotonic_time(millisecond)),
    receive
        {anthropic_cancel, Ref} -> {error, cancelled}
    after min(Remaining, Jitter) ->
        heartbeat_due(Work, Expected, Expires, min(Backoff * 2, ?HEARTBEAT_MS))
    end.

-doc "Bound an in-flight heartbeat by lease time and stop its request owner on cancellation.".
-spec heartbeat_attempt(work(), binary(), integer()) -> {ok, lease()} | stop | {error, term()}.
heartbeat_attempt(#{ref := Ref} = Work, Expected, Expires) ->
    Deadline = min(Expires, erlang:monotonic_time(millisecond) + ?HEARTBEAT_MS),
    case anthropic_callback:run(Ref, Deadline, fun() -> heartbeat(Work, Expected, Expires) end) of
        {ok, Outcome} -> Outcome;
        {error, cancelled} -> {error, heartbeat_cancelled};
        {error, _} = Error -> Error
    end.

-doc "Recognize transient errors while treating a rejected ownership precondition as permanent.".
-spec retryable_heartbeat(term()) -> boolean().
retryable_heartbeat({http_error, #{status := Status}}) ->
    Status >= 500 orelse lists:member(Status, [408, 409, 429]);
retryable_heartbeat({connection_failed, _}) ->
    true;
retryable_heartbeat({invalid_response, _}) ->
    true;
retryable_heartbeat(timeout) ->
    true;
retryable_heartbeat(_) ->
    false.

-doc "Observe service exit and cleanup of attached workspace resources within one budget.".
-spec await_service(service()) -> confirmed | unconfirmed.
await_service(#{pid := Pid, monitor := Monitor}) ->
    Deadline = erlang:monotonic_time(millisecond) + ?CLEANUP_MS,
    receive
        {'DOWN', Monitor, process, Pid, _} -> finish_workspace_cleanup(Pid, Deadline)
    after max(0, Deadline - erlang:monotonic_time(millisecond)) ->
        exit(Pid, kill),
        unconfirmed
    end.

-doc "Verify each registered workspace release under the same cleanup budget.".
-spec finish_workspace_cleanup(pid(), integer()) -> confirmed | unconfirmed.
finish_workspace_cleanup(Pid, Deadline) ->
    receive
        {skill_installation, Pid, Installation} ->
            Outcome = anthropic_session_skills:close_owned(
                Installation, max(0, Deadline - erlang:monotonic_time(millisecond))
            ),
            workspace_outcome(Outcome, finish_workspace_cleanup(Pid, Deadline));
        {memory_installation, Pid, Mount} ->
            Outcome = anthropic_session_memory:close(
                Mount, max(0, Deadline - erlang:monotonic_time(millisecond))
            ),
            workspace_outcome(Outcome, finish_workspace_cleanup(Pid, Deadline));
        {session_runner, Pid, Runner} ->
            Outcome = anthropic_session_tool_runner:await_closed(
                Runner, max(0, Deadline - erlang:monotonic_time(millisecond))
            ),
            workspace_outcome(Outcome, finish_workspace_cleanup(Pid, Deadline))
    after 0 ->
        confirmed
    end.

-doc "Report confirmed cleanup only when every known workspace resource has closed.".
-spec workspace_outcome(ok | {error, term()}, confirmed | unconfirmed) -> confirmed | unconfirmed.
workspace_outcome(ok, confirmed) -> confirmed;
workspace_outcome(_, _) -> unconfirmed.

-doc "Send a bounded lease heartbeat with the preceding observed server token.".
-spec heartbeat(work(), binary(), integer()) -> {ok, lease()} | stop | {error, term()}.
heartbeat(
    #{client := Client, item := #{work_id := Id, environment_id := Env}, options := Options},
    Expected,
    Expires
) ->
    Started = erlang:monotonic_time(millisecond),
    Remaining = min(?HEARTBEAT_MS, max(0, Expires - Started)),
    Params = #{work_id => Id, environment_id => Env, expected_last_heartbeat => Expected},
    HeaderOptions = request_options(Options, Remaining),
    case
        anthropic_client_beta_environments_work:heartbeat(Client, Params, HeaderOptions#{
            max_retries => 0
        })
    of
        {ok, #{
            <<"lease_extended">> := true, <<"ttl_seconds">> := Seconds, <<"last_heartbeat">> := Last
        }} when
            is_integer(Seconds), Seconds > 0, is_binary(Last)
        ->
            Ttl = Seconds * 1000,
            NextExpiry = Started + Ttl,
            case erlang:monotonic_time(millisecond) < min(Expires, NextExpiry) of
                true ->
                    {ok, #{
                        expected => Last,
                        due => Started + min(Ttl div 2, ?HEARTBEAT_MS),
                        expires => NextExpiry,
                        ttl => Ttl
                    }};
                false ->
                    {error, lease_lost}
            end;
        {ok, #{<<"lease_extended">> := false}} ->
            stop;
        {error, Reason} ->
            {error, Reason};
        _ ->
            {error, invalid_heartbeat}
    end.

-doc "Retry the assigned Session read while the owner holds the lease, with a 30-second per-attempt budget.".
-spec session(session_setup()) -> ok | {error, term()}.
session(
    #{work := #{client := Client, item := #{session_id := Session}, options := Options}} = Setup
) ->
    Request = (request_options(Options, 30000))#{
        max_retries => ?SESSION_RETRIES,
        timeout => #{connect_ms => 30000, receive_ms => 30000, total_ms => undefined}
    },
    case anthropic_client_beta_sessions:retrieve(Client, #{session_id => Session}, Request) of
        {ok, #{<<"status">> := Status}} when
            Status =:= <<"terminated">>; Status =:= <<"archived">>
        ->
            ok;
        {ok, #{<<"status">> := Status} = Snapshot} when is_binary(Status) ->
            mount_session(Setup, Session, Snapshot);
        {ok, _} ->
            {error, invalid_session};
        {error, Reason} ->
            {error, Reason}
    end.

-doc "Mount attached memories only with a per-item session token and an explicit workspace.".
-spec mount_session(session_setup(), binary(), session_snapshot()) -> ok | {error, term()}.
mount_session(#{work := #{options := #{workdir := _} = Options}} = Setup, Session, Snapshot) ->
    Interval = maps:get(memory_sync_interval, Options, 15000),
    Resources = maps:get(<<"resources">>, Snapshot, []),
    case Interval =/= null andalso has_memory(Resources) of
        true -> mount_workspace_memory(Setup, Session, Snapshot, Interval);
        false -> prepare_session(Setup, Session, Snapshot)
    end;
mount_session(Setup, Session, Snapshot) ->
    prepare_session(Setup, Session, Snapshot).

-doc "Recognize attached memories without treating unrelated Session resources as mounts.".
-spec has_memory(json:decode_value()) -> boolean().
has_memory(Resources) when is_list(Resources) ->
    lists:any(
        fun
            (#{<<"type">> := <<"memory_store">>}) -> true;
            (_) -> false
        end,
        Resources
    );
has_memory(_) ->
    false.

-doc "Register the independent memory owner before downloading files into its workspace.".
-spec mount_workspace_memory(session_setup(), binary(), session_snapshot(), pos_integer()) ->
    ok | {error, term()}.
mount_workspace_memory(
    #{
        work := #{
            client := Client,
            item := #{work_secret := Secret},
            options := #{workdir := Dir} = Options
        },
        parent := Parent
    } = Setup,
    Session,
    Snapshot,
    Interval
) ->
    case anthropic_environment_poller:item_token(#{<<"secret">> => Secret}) of
        undefined ->
            {error, missing_session_token};
        _ ->
            Register = fun(Mount) ->
                Parent ! {memory_installation, self(), Mount},
                ok
            end,
            Settings = (maps:with([max_file_bytes], Options))#{
                sync_deletions => maps:get(memory_sync_deletions, Options, enabled),
                timeout => #{total_ms => 30000}
            },
            case
                anthropic_session_memory:mount(
                    Client, #{workdir => Dir, session => Snapshot}, Settings, Register
                )
            of
                {ok, Handle} ->
                    case anthropic_session_memory:roots(Handle) of
                        {ok, Roots} ->
                            Mounted = Setup#{
                                memory => #{handle => Handle, interval => Interval, roots => Roots}
                            },
                            finish_memory(
                                prepare_session(Mounted, Session, Snapshot),
                                start_drain(Client, Mounted)
                            );
                        {error, _} = Error ->
                            Error
                    end;
                {error, _} = Error ->
                    Error
            end
    end.

-doc "Resolve per-session tools only after the active session snapshot is available.".
-spec prepare_session(session_setup(), binary(), session_snapshot()) -> ok | {error, term()}.
prepare_session(
    #{
        work := #{client := Client, options := #{workdir := Directory}}, parent := Parent
    } = Setup,
    Session,
    #{<<"agent">> := Agent} = Snapshot
) when is_map(Agent) ->
    Register = fun(Installation) ->
        Parent ! {skill_installation, self(), Installation},
        ok
    end,
    case
        anthropic_session_skills:download_owned(
            Client, #{workdir => Directory, session => Snapshot}, #{}, Register
        )
    of
        {ok, Installation, _Findings} ->
            service_with_skills(Installation, Session, Snapshot, Setup);
        {error, _} = Error ->
            Error
    end;
prepare_session(Setup, Session, Snapshot) ->
    invoke_session(Setup, Session, Snapshot).

-doc "Expose only published Skill paths and leave verified disposal with the lease owner.".
-spec service_with_skills(skill_installation(), binary(), session_snapshot(), session_setup()) ->
    ok | {error, term()}.
service_with_skills(Installation, Session, Snapshot, Setup) ->
    case anthropic_session_skills:directories(Installation) of
        {ok, Directories} -> invoke_session(Setup#{skills := Directories}, Session, Snapshot);
        {error, _} = Error -> Error
    end.

-doc "Register the final tools and run the assigned Session after workspace preparation.".
-spec invoke_session(session_setup(), binary(), session_snapshot()) -> ok | {error, term()}.
invoke_session(Setup, Session, Snapshot) ->
    case worker_tools(Setup, Snapshot) of
        {ok, Tools} -> run_session(Setup, #{session_id => Session, tools => Tools});
        {error, _} = Error -> Error
    end.

-doc "Prefer explicit tools, otherwise pass the session and a validated workdir to the deferred tool factory.".
-spec worker_tools(session_setup(), session_snapshot()) -> {ok, tool_list()} | {error, term()}.
worker_tools(#{work := #{options := #{tools := Tools}}}, _) when is_list(Tools) ->
    {ok, Tools};
worker_tools(
    #{
        work := #{options := #{workdir := Directory} = Options, client := Client, ref := Ref},
        skills := Skills
    } = Setup,
    Snapshot
) ->
    case anthropic_file_store:root(Directory) of
        {ok, Root} ->
            case maps:get(tools, Options, undefined) of
                undefined ->
                    ReadOnly = [Path || #{path := Path, read_only := true} <- memory_roots(Setup)],
                    case
                        anthropic_agent_toolset:new(
                            #{root => Root, read_only_roots => ReadOnly},
                            maps:with([max_file_bytes], Options),
                            workspace_writer(Setup, Client)
                        )
                    of
                        {ok, Workspace} -> {ok, anthropic_agent_toolset:tools(Workspace)};
                        {error, _} = Error -> Error
                    end;
                Factory ->
                    factory_tools(
                        Factory,
                        #{
                            workdir => Root,
                            client => Client,
                            session => Snapshot,
                            skill_directories => Skills,
                            memory_roots => memory_roots(Setup)
                        },
                        Ref
                    )
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Expose empty or mounted memory-root metadata to the workspace tool factory.".
-spec memory_roots(session_setup()) -> [anthropic_session_memory:root_info()].
memory_roots(#{memory := #{roots := Roots}}) -> Roots;
memory_roots(_) -> [].

-doc "Bind native Write and Edit to the lease-scoped memory transaction when the work has attachments.".
-spec workspace_writer(session_setup(), anthropic_client:client()) ->
    anthropic_agent_toolset:writer() | undefined.
workspace_writer(#{memory := #{handle := Mount}}, Client) ->
    fun(Request, Context) -> anthropic_session_memory:write(Client, Mount, Request, Context) end;
workspace_writer(_, _) ->
    undefined.

-doc "Run the factory as an operation-owned callback before constructing the Session runner.".
-spec factory_tools(tool_factory(), tool_context(), reference()) ->
    {ok, tool_list()} | {error, term()}.
factory_tools(Factory, Context, Ref) ->
    Deadline = erlang:monotonic_time(millisecond) + 30000,
    case anthropic_callback:run(Ref, Deadline, fun() -> Factory(Context) end) of
        {ok, Tools} ->
            case anthropic_tool:registry(Tools) of
                {ok, _} -> {ok, Tools};
                {error, _} = Error -> Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Borrow the item Client view for the existing Session runner and preserve its explicit cleanup outcome.".
-spec run_session(session_setup(), #{session_id := binary(), tools := tool_list()}) ->
    ok | {error, term()}.
run_session(#{parent := Parent, work := #{client := Client, options := Options}} = Setup, Params) ->
    RunnerOptions = maps:with([max_idle, max_concurrent_calls, headers], Options),
    case open_session_runner(Client, Params, RunnerOptions, Setup) of
        {ok, Runner} ->
            Parent ! {session_runner, self(), Runner},
            Outcome =
                try
                    Context = start_drain(Client, Setup),
                    drain(Runner, Context)
                catch
                    Class:Reason:Stack ->
                        _ = anthropic_session_tool_runner:close(Runner),
                        erlang:raise(Class, Reason, Stack)
                end,
            case {Outcome, anthropic_session_tool_runner:close(Runner)} of
                {Value, ok} ->
                    Value;
                {Value, {error, Failure}} ->
                    {error, #{reason => Value, runner_cleanup => {error, Failure}}}
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Attach the worker's memory restore hook to the existing Session runner only for a mounted workspace.".
-spec open_session_runner(
    anthropic_client:client(),
    anthropic_session_tool_runner:params(),
    anthropic_session_tool_runner:options(),
    session_setup()
) ->
    {ok, anthropic_session_tool_runner:runner()}
    | {error, anthropic_session_tool_runner:error_reason()}.
open_session_runner(Client, Params, Options, #{lease_window := Window} = Setup) ->
    Restore =
        case Setup of
            #{memory := #{handle := Mount}} ->
                fun(Context) -> anthropic_session_memory:restore_missing(Mount, Context) end;
            _ ->
                undefined
        end,
    anthropic_session_tool_runner:new(
        Client, Params, Options, Restore, fun() -> atomics:get(Window, 1) end
    ).

-doc "Set the first periodic memory sync deadline when the Session begins.".
-spec start_drain(anthropic_client:client(), session_setup()) -> drain_context().
start_drain(Client, #{memory := #{interval := Interval} = Memory}) ->
    #{
        client => Client,
        memory => Memory,
        next_sync => erlang:monotonic_time(millisecond) + Interval
    };
start_drain(Client, _) ->
    #{client => Client}.

-doc "Wait for Session outcomes and perform a due reconciliation after a yielded dispatch.".
-spec drain(anthropic_session_tool_runner:runner(), drain_context()) ->
    ok | {error, anthropic_session_tool_runner:error_reason()}.
drain(Runner, #{memory := _} = Context) ->
    {Result, Updated} = anthropic_session_tool_runner:next(Runner, fun flush_on_idle/1, Context),
    drain_result(Result, Runner, Updated);
drain(Runner, Context) ->
    drain_result(anthropic_session_tool_runner:next(Runner), Runner, Context).

-doc "Continue only after a yielded dispatch and keep the terminal outcome unchanged.".
-spec drain_result(
    {ok, anthropic_session_tool_runner:dispatch()}
    | eof
    | {error, anthropic_session_tool_runner:error_reason()},
    anthropic_session_tool_runner:runner(),
    drain_context()
) -> ok | {error, anthropic_session_tool_runner:error_reason()}.
drain_result({ok, _}, Runner, Context) -> drain(Runner, sync_if_due(Context));
drain_result(eof, _, _) -> ok;
drain_result({error, _} = Error, _, _) -> Error.

-doc "Flush pending writes on authoritative idle while the runner is still open, without deleting remote records.".
-spec flush_on_idle(drain_context()) -> drain_context().
flush_on_idle(#{client := Client, memory := #{handle := Mount}} = Context) ->
    case anthropic_session_memory:reconcile(Client, Mount, flush) of
        ok -> ok;
        {error, _} -> logger:warning("Managed memory idle flush did not complete")
    end,
    Context.

-doc "Allow another periodic reconciliation after a retryable memory error.".
-spec sync_if_due(drain_context()) -> drain_context().
sync_if_due(
    #{client := Client, memory := #{handle := Mount, interval := Interval}, next_sync := Due} =
        Context
) ->
    Now = erlang:monotonic_time(millisecond),
    case Now >= Due of
        true ->
            case anthropic_session_memory:reconcile(Client, Mount, regular) of
                ok -> ok;
                {error, _} -> logger:warning("Managed memory reconciliation did not complete")
            end,
            Context#{next_sync := Now + Interval};
        false ->
            Context
    end;
sync_if_due(Context) ->
    Context.

-doc "Use a final pass only after a clean Session and separately attempt to flush changed files.".
-spec finish_memory(ok | {error, term()}, drain_context()) ->
    ok | {error, term()}.
finish_memory(Primary, #{client := Client, memory := #{handle := Mount}}) ->
    Final =
        case Primary of
            ok -> anthropic_session_memory:reconcile(Client, Mount, final);
            _ -> skipped
        end,
    Flush = anthropic_session_memory:reconcile(Client, Mount, flush),
    case {Primary, Final, Flush} of
        {ok, ok, ok} -> ok;
        {{error, _} = Error, skipped, ok} -> Error;
        _ -> {error, #{reason => Primary, final_sync => Final, flush => Flush}}
    end;
finish_memory(Primary, _) ->
    Primary.

-doc "Force-stop an owned lease and preserve the independent primary work outcome.".
-spec release_result(work(), ok | {error, term()}) -> outcome().
release_result(
    #{item := #{work_id := Id, environment_id := Env}, client := Client, options := Options},
    Outcome
) ->
    Params = #{work_id => Id, environment_id => Env, force => true},
    Cleanup =
        case
            anthropic_client_beta_environments_work:stop(Client, Params, (request_options(
                Options, 60000
            ))#{
                max_retries => 5
            })
        of
            {ok, _} -> confirmed;
            {error, {http_error, #{status := 409}}} -> confirmed;
            {error, Reason} -> {error, Reason}
        end,
    case {Outcome, Cleanup} of
        {ok, confirmed} -> ok;
        {ok, {error, _}} -> {error, #{reason => cleanup_timeout, cleanup => Cleanup}};
        {{error, Primary}, _} -> {error, #{reason => Primary, cleanup => Cleanup}}
    end.

-doc "Apply the item worker helper tag and the selected finite total deadline.".
-spec request_options(options(), non_neg_integer()) ->
    anthropic_resource_request:batch_id_options().
request_options(Options, Deadline) ->
    Tag = #{name => <<"x-stainless-helper">>, value => <<"environments-worker">>},
    #{headers => [Tag | maps:get(headers, Options, [])], timeout => #{total_ms => Deadline}}.
