%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT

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
-export_type([worker/0, params/0, options/0, item/0, error_reason/0]).

-define(CLAIM_TTL, 300000).
-define(HEARTBEAT_MS, 30000).
-define(CLEANUP_MS, 5000).

-type params() :: #{environment_id => binary(), environment_key => binary(), worker_id => binary()}.
-type options() :: #{
    tools := [anthropic_tool:candidate()],
    headers => [anthropic_client:header()],
    max_idle => timeout(),
    max_concurrent_calls => pos_integer() | infinity,
    memory_sync_interval => null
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
-type lease() :: #{expected := binary(), due := integer(), expires := integer()}.

-doc "Create a worker with explicit tool definitions. Memory synchronization is disabled in this worker mode.".
-spec new(anthropic_client:client(), params(), options()) ->
    {ok, worker()} | {error, invalid_worker | closed}.
new(Client, Params, #{tools := Tools} = Options) when is_map(Params), is_list(Tools) ->
    case {anthropic_tool:registry(Tools), maps:get(memory_sync_interval, Options, null)} of
        {{ok, _}, null} ->
            case
                gen_server:start(
                    ?MODULE, {self(), #{client => Client, params => Params, options => Options}}, []
                )
            of
                {ok, Pid} -> {ok, #{pid => Pid}};
                {error, _} -> {error, closed}
            end;
        _ ->
            {error, invalid_worker}
    end;
new(_, _, _) ->
    {error, invalid_worker}.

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
    Pid ! {finish, Ref},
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
    Pid ! {finish, Op},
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
    _ = Pid ! {finish, Ref},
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
        {finish, Ref} -> ok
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
                case serve(Work, Settings, Ref) of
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
        {error, Reason} -> {error, {worker_operation, Reason}}
    end.

-doc "Read the assigned Session while heartbeats remain owned by the active work process.".
-spec run_claimed(work(), lease()) -> outcome().
run_claimed(#{item := #{session_id := undefined}} = Work, _) ->
    release_result(Work, ok);
run_claimed(#{item := #{session_id := _}} = Work, Lease) ->
    Parent = self(),
    {Pid, Monitor} = spawn_monitor(fun() ->
        _ = Parent ! {service, self(), session(Work)}
    end),
    maintain(Work, Lease, #{pid => Pid, monitor => Monitor}).

-type service() :: #{pid := pid(), monitor := reference()}.

-doc "Keep a claimed lease current and cancel its Session owner if the lease expires or is replaced.".
-spec maintain(work(), lease(), service()) -> outcome().
maintain(
    #{ref := Ref} = Work,
    #{expected := Expected, due := Due, expires := Expires},
    #{pid := Pid, monitor := Monitor} = Service
) ->
    receive
        {service, Pid, Result} ->
            case await_service(Service) of
                confirmed -> release_result(Work, Result);
                unconfirmed -> {error, cleanup_timeout}
            end;
        {'DOWN', Monitor, process, Pid, _} ->
            release_result(Work, {error, {worker_operation, session_failed}});
        {finish, Ref} ->
            exit(Pid, shutdown),
            case await_service(Service) of
                confirmed -> release_result(Work, {error, cancelled});
                unconfirmed -> {error, cleanup_timeout}
            end
    after max(0, Due - erlang:monotonic_time(millisecond)) ->
        case heartbeat_due(Work, Expected, Expires, 500) of
            {ok, Lease} ->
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
                    confirmed -> release_result(Work, {error, cancelled});
                    unconfirmed -> {error, cleanup_timeout}
                end;
            {error, _} ->
                exit(Pid, shutdown),
                case await_service(Service) of
                    confirmed -> {error, lease_lost};
                    unconfirmed -> {error, cleanup_timeout}
                end
        end
    end.

-doc "Retry transient heartbeats only while the lease remains valid, with bounded jitter and cancellation.".
-spec heartbeat_due(work(), binary(), integer(), pos_integer()) ->
    {ok, lease()} | stop | {error, term()}.
heartbeat_due(#{ref := Ref} = Work, Expected, Expires, Backoff) ->
    receive
        {finish, Ref} ->
            {error, cancelled}
    after 0 ->
        case erlang:monotonic_time(millisecond) < Expires of
            true ->
                case heartbeat(Work, Expected, Expires) of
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
        {finish, Ref} -> {error, cancelled}
    after min(Remaining, Jitter) ->
        heartbeat_due(Work, Expected, Expires, min(Backoff * 2, ?HEARTBEAT_MS))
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

-doc "Observe the service process exit within the work cleanup budget.".
-spec await_service(service()) -> confirmed | unconfirmed.
await_service(#{pid := Pid, monitor := Monitor}) ->
    receive
        {'DOWN', Monitor, process, Pid, _} -> confirmed
    after ?CLEANUP_MS ->
        exit(Pid, kill),
        unconfirmed
    end.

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
            {ok, #{
                expected => Last,
                due => Started + min(Ttl div 2, ?HEARTBEAT_MS),
                expires => Started + Ttl
            }};
        {ok, #{<<"lease_extended">> := false}} ->
            stop;
        {error, Reason} ->
            {error, Reason};
        _ ->
            {error, invalid_heartbeat}
    end.

-doc "Run the existing Session tool runner without creating another transport or owning the Client.".
-spec session(work()) -> ok | {error, term()}.
session(#{client := Client, item := #{session_id := Session}, options := Options}) ->
    Params = #{session_id => Session, tools => maps:get(tools, Options)},
    RunnerOptions = maps:with([max_idle, max_concurrent_calls, headers], Options),
    case anthropic_client_beta_sessions_events:tool_runner(Client, Params, RunnerOptions) of
        {ok, Runner} ->
            try
                drain(Runner)
            after
                _ = anthropic_session_tool_runner:close(Runner)
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Wait for natural end or the first terminal Session runner error.".
-spec drain(anthropic_session_tool_runner:runner()) ->
    ok | {error, anthropic_session_tool_runner:error_reason()}.
drain(Runner) ->
    case anthropic_session_tool_runner:next(Runner) of
        {ok, _} -> drain(Runner);
        eof -> ok;
        {error, _} = Error -> Error
    end.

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
