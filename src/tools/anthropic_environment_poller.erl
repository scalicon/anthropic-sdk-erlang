%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_environment_poller).

-moduledoc """
A local cursor for self-hosted environment work. Each delivered item has been
acknowledged. With auto_stop, the cursor owns that item until the next call,
explicit close or owner death. The Client and transport remain borrowed.
""".

-behaviour(gen_server).

-include_lib("kernel/include/logger.hrl").

-export([new/3, next/1, stop/1, close/1]).
-export([item_token/1, next/2, work_outcome/2]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2, terminate/2, format_status/1]).
-export_type([poller/0, environment_params/0, options/0, error_reason/0]).

-define(ACK_MS, 30000).
-define(STOP_MS, 60000).
-define(STOP_ATTEMPT_MS, 10000).
-define(IDLE_REPORT_MS, 300000).

-opaque poller() :: #{pid := pid()}.
-type environment_params() :: #{
    environment_id := binary(), environment_key := binary(), worker_id => binary()
}.
-type options() :: #{
    block_ms => 1..999 | null,
    reclaim_older_than_ms => pos_integer() | null,
    drain => boolean(),
    auto_stop => boolean(),
    headers => [anthropic_client:header()]
}.
-type item() :: #{binary() => json:decode_value()}.
-type lease() :: #{
    work_id := binary(),
    environment_id := binary(),
    item := item(),
    trace => #{ref := reference(), ended := atomics:atomics_ref()},
    stop_owned => boolean()
}.
-type error_reason() ::
    closed
    | busy
    | invalid_poller_owner
    | invalid_environment
    | invalid_poller_options
    | invalid_work_item
    | cleanup_timeout
    | {scoped_client, binary()}
    | {poll, term()}
    | {ack, term()}
    | {stop, term()}.
-type failure() :: {error, error_reason()}.
-type result() :: {ok, item()} | eof | failure().
-type context() :: #{
    client := anthropic_client:client(),
    poll := anthropic_client_beta_environments_work:poll_params(),
    headers := [anthropic_client:header()],
    auto_stop := boolean(),
    drain := boolean()
}.
-type in_flight() :: #{
    pid := pid(),
    monitor := reference(),
    tag := reference(),
    from := gen_server:from(),
    reservation := lease() | undefined
}.
-type report() :: {pid(), reference()}.
-type poll_state() :: #{
    failures := 0..6,
    idle => #{since := integer(), reported := integer()}
}.
-type state() :: #{
    owner := pid(),
    owner_monitor := reference(),
    context := context(),
    busy := in_flight() | undefined,
    item := lease() | undefined,
    terminal := boolean()
}.
-type request() :: next | stop | close | {work_outcome, ok | error}.
-type reply() :: result() | ok.

-doc "Open a poller with an explicit environment key, issuing no request until next/1.".
-spec new(anthropic_client:client(), environment_params(), options()) -> {ok, poller()} | failure().
new(Client, #{environment_id := Id, environment_key := Key} = Params, Options) when
    is_binary(Id), byte_size(Id) > 0, is_binary(Key), byte_size(Key) > 0, is_map(Options)
->
    case settings(Params, Options) of
        {ok, Poll} ->
            case scope(Client, Key) of
                {ok, View} ->
                    Context = #{
                        client => View,
                        poll => Poll,
                        headers => maps:get(headers, Options, []),
                        auto_stop => maps:get(auto_stop, Options, true),
                        drain => maps:get(drain, Options, false)
                    },
                    case gen_server:start(?MODULE, {self(), Context}, []) of
                        {ok, Pid} -> {ok, #{pid => Pid}};
                        {error, _} -> {error, closed}
                    end;
                {error, _} = Error ->
                    Error
            end;
        {error, _} = Error ->
            Error
    end;
new(_, _, _) ->
    {error, invalid_environment}.

-doc "Get the next acknowledged work item. Drain mode returns eof after a null poll.".
-spec next(poller()) -> result().
next(#{pid := Pid}) ->
    call(Pid, next).

-doc false.
-spec next(poller(), reference()) -> result() | {error, cancelled}.
next(#{pid := Pid}, Ref) ->
    Request = gen_server:send_request(Pid, next),
    wait_next(Request, Ref).

-doc "Receive a poll result or abandon the reply alias after worker cancellation.".
-spec wait_next(gen_server:request_id(), reference()) -> result() | {error, cancelled}.
wait_next(Request, Ref) ->
    receive
        {anthropic_cancel, Ref} ->
            _ = gen_server:receive_response(Request, 0),
            {error, cancelled};
        Reply ->
            case gen_server:check_response(Reply, Request) of
                {reply, Result} -> Result;
                {error, _} -> {error, closed};
                no_reply -> wait_next(Request, Ref)
            end
    end.

-doc "End the current item and leave the cursor available for another poll.".
-spec stop(poller()) -> ok | failure().
stop(#{pid := Pid}) ->
    call(Pid, stop).

-doc "Record the outcome of work handled by the owner without changing remote ownership.".
-spec work_outcome(poller(), ok | error) -> ok | failure().
work_outcome(#{pid := Pid}, Outcome) ->
    call(Pid, {work_outcome, Outcome}).

-doc "Release any owned item and close the local cursor. Closing an already closed cursor succeeds.".
-spec close(poller()) -> ok | failure().
close(#{pid := Pid}) ->
    case call(Pid, close) of
        {error, closed} -> ok;
        Result -> Result
    end.

-doc "Call the owner process and translate an unavailable cursor into its public closed error.".
-spec call(pid(), request()) -> reply().
call(Pid, Request) ->
    try
        gen_server:call(Pid, Request, infinity)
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
        busy => undefined,
        item => undefined,
        terminal => false
    }}.

-doc false.
-spec handle_call(request(), gen_server:from(), state()) ->
    {reply, reply(), state()} | {noreply, state()} | {stop, normal, reply(), state()}.
handle_call(_, {Caller, _}, #{owner := Owner} = State) when Caller =/= Owner ->
    {reply, {error, invalid_poller_owner}, State};
handle_call(close, _, #{busy := Busy, context := Context, item := Lease} = State) when
    Busy =/= undefined
->
    Outcome = cancel_and_stop(Busy, Lease, Context),
    {stop, normal, Outcome, State#{busy := undefined, item := undefined}};
handle_call(_, _, #{busy := Current} = State) when Current =/= undefined ->
    {reply, {error, busy}, State};
handle_call({work_outcome, Outcome}, _, #{context := Context, item := Lease} = State) ->
    end_trace(Lease, Context, Outcome),
    {reply, ok, State};
handle_call(next, _, #{terminal := true} = State) ->
    {reply, eof, State};
handle_call(next, From, #{context := Context, item := Lease} = State) ->
    Server = self(),
    Tag = make_ref(),
    {Pid, Monitor} = spawn_monitor(fun() ->
        Released = stop_item(Lease, Context),
        _ = Server ! {released, Tag, Released},
        Outcome =
            case Released of
                ok -> poll_loop(Context, #{failures => 0}, {Server, Tag});
                {error, _} = Error -> Error
            end,
        _ = Server ! {poll_result, Tag, Outcome}
    end),
    {noreply, State#{
        busy := #{
            pid => Pid, monitor => Monitor, tag => Tag, from => From, reservation => undefined
        }
    }};
handle_call(Action, _, #{context := Context, item := Lease} = State) ->
    case stop_item(Lease, Context) of
        ok when Action =:= close -> {stop, normal, ok, State#{item := undefined}};
        ok -> {reply, ok, State#{item := undefined}};
        {error, _} = Error -> {reply, Error, State}
    end.

-doc false.
-spec handle_cast(term(), state()) -> {noreply, state()}.
handle_cast(_, State) ->
    {noreply, State}.

-doc false.
-spec handle_info(term(), state()) -> {noreply, state()} | {stop, normal, state()}.
handle_info({'DOWN', Monitor, process, _, _}, #{owner_monitor := Monitor} = State) ->
    {stop, normal, State};
handle_info({released, Tag, ok}, #{busy := #{tag := Tag}} = State) ->
    {noreply, State#{item := undefined}};
handle_info({reservation, Tag, Lease}, #{busy := #{tag := Tag} = Busy} = State) ->
    {noreply, State#{busy := Busy#{reservation := Lease}}};
handle_info(
    {poll_result, Tag, Result}, #{busy := #{tag := Tag, monitor := Monitor, from := From}} = State
) ->
    _ = demonitor(Monitor, [flush]),
    {Value, Updated} = record_result(Result, State#{busy := undefined}),
    _ = gen_server:reply(From, Value),
    {noreply, Updated};
handle_info(
    {'DOWN', Monitor, process, _, _},
    #{
        busy := #{monitor := Monitor, from := From, reservation := Reservation},
        context := Context,
        item := Lease
    } = State
) ->
    Owned = owned_reservation(Lease, Reservation),
    Cleanup = stop_item(Owned, Context),
    Reply = {error, {poll, #{reason => operation_failed, cleanup => Cleanup}}},
    Remaining =
        case Cleanup of
            ok -> undefined;
            {error, _} -> Owned
        end,
    _ = gen_server:reply(From, Reply),
    {noreply, State#{busy := undefined, item := Remaining}};
handle_info(_, State) ->
    {noreply, State}.

-doc false.
-spec terminate(term(), state()) -> ok.
terminate(_, #{busy := Busy, context := Context, item := Lease}) ->
    _ = cancel_and_stop(Busy, Lease, Context),
    ok.

-doc false.
-spec format_status(gen_server:format_status()) -> gen_server:format_status().
format_status(Status) ->
    maps:without([message, log, reason], Status#{state => redacted}).

-doc "Cancel the SDK request owner before stopping the last reservation that was not handed off.".
-spec cancel_and_stop(in_flight() | undefined, lease() | undefined, context()) -> ok | failure().
cancel_and_stop(undefined, Lease, Context) ->
    stop_item(Lease, Context);
cancel_and_stop(#{pid := Pid, reservation := Reservation} = Busy, Lease, Context) ->
    exit(Pid, kill),
    case await_poll(Busy, Lease, Reservation) of
        {ok, Owned} -> stop_item(Owned, Context);
        {error, cleanup_timeout} = Error -> Error
    end.

-doc "Consume terminal poller notifications until the operation owner has stopped.".
-spec await_poll(in_flight(), lease() | undefined, lease() | undefined) ->
    {ok, lease() | undefined} | {error, cleanup_timeout}.
await_poll(#{pid := Pid, monitor := Monitor, tag := Tag} = Busy, Lease, Reservation) ->
    receive
        {released, Tag, ok} ->
            await_poll(Busy, undefined, Reservation);
        {reservation, Tag, Updated} ->
            await_poll(Busy, Lease, Updated);
        {'DOWN', Monitor, process, Pid, _} ->
            {ok, owned_reservation(Lease, Reservation)}
    after 5000 ->
        _ = demonitor(Monitor, [flush]),
        {error, cleanup_timeout}
    end.

-doc "Prefer the newly polled item until ownership has been handed to its consumer.".
-spec owned_reservation(lease() | undefined, lease() | undefined) -> lease() | undefined.
owned_reservation(Lease, undefined) -> Lease;
owned_reservation(_, Reservation) -> Reservation.

-doc "Keep an acknowledged item only when the poller was asked to own its stop lifecycle.".
-spec record_result({ok, lease()} | eof | failure(), state()) -> {result(), state()}.
record_result({ok, #{item := Item} = Lease}, #{context := #{auto_stop := true}} = State) ->
    {{ok, Item}, State#{item := Lease}};
record_result({ok, #{item := Item} = Lease}, State) ->
    {{ok, Item}, State#{item := Lease#{stop_owned => false}}};
record_result(eof, State) ->
    {eof, State#{terminal := true}};
record_result({error, _} = Error, State) ->
    {Error, State}.

-doc "Accept a finite wire block time or null for an immediate poll.".
-spec settings(environment_params(), options()) ->
    {ok, anthropic_client_beta_environments_work:poll_params()} | {error, invalid_poller_options}.
settings(#{environment_id := Id} = Params, Options) ->
    Block = maps:get(block_ms, Options, 999),
    Reclaim = maps:get(reclaim_older_than_ms, Options, null),
    Worker = maps:get(worker_id, Params, undefined),
    case
        (Block =:= null orelse (is_integer(Block) andalso Block >= 1 andalso Block =< 999)) andalso
            (Reclaim =:= null orelse (is_integer(Reclaim) andalso Reclaim > 0)) andalso
            (Worker =:= undefined orelse is_binary(Worker)) andalso
            is_boolean(maps:get(auto_stop, Options, true)) andalso
            is_boolean(maps:get(drain, Options, false))
    of
        true ->
            {ok, #{
                environment_id => Id,
                block_ms => omit_null(Block),
                reclaim_older_than_ms => omit_null(Reclaim),
                anthropic_worker_id => worker_id(Worker)
            }};
        false ->
            {error, invalid_poller_options}
    end.

-doc "Convert a request option's null sentinel to an omitted query value.".
-spec omit_null(pos_integer() | null) -> pos_integer() | omit.
omit_null(null) -> omit;
omit_null(Value) -> Value.

-doc "Use a nonempty worker ID or create a hostname-prefixed ID for this cursor.".
-spec worker_id(binary() | undefined) -> binary().
worker_id(Value) when Value =:= undefined; Value =:= <<>> ->
    {ok, Name} = inet:gethostname(),
    Host = list_to_binary(Name),
    Suffix = binary:encode_hex(crypto:strong_rand_bytes(6), lowercase),
    <<Host/binary, "-", Suffix/binary>>;
worker_id(Value) ->
    Value.

-doc "Borrow the existing Client with a replacement Bearer credential on the same origin.".
-spec scope(anthropic_client:client(), binary()) ->
    {ok, anthropic_client:client()} | {error, {scoped_client, binary()}}.
scope(Client, Key) ->
    case anthropic_credentials:scope_bearer(Client, Key) of
        {ok, _} = Success -> Success;
        {error, Reason} -> {error, {scoped_client, Reason}}
    end.

-doc "Poll and acknowledge with adaptive retries for transport and retryable HTTP failures.".
-spec poll_loop(context(), poll_state(), report()) -> {ok, lease()} | eof | failure().
poll_loop(#{client := Client, poll := Params, drain := Drain} = Context, PollState, Report) ->
    case anthropic_client_beta_environments_work:poll(Client, Params, request_headers(Context)) of
        {ok, null} when Drain ->
            poller_log(info, #{event => queue_drained}),
            eof;
        {ok, null} ->
            Idle = observe_idle(PollState, erlang:monotonic_time(millisecond)),
            timer:sleep(999 + rand:uniform(2000)),
            poll_loop(Context, Idle, Report);
        {ok, #{<<"id">> := WorkId, <<"environment_id">> := EnvironmentId} = Item} when
            is_binary(WorkId), is_binary(EnvironmentId)
        ->
            Lease = #{work_id => WorkId, environment_id => EnvironmentId, item => Item},
            ack(Lease, Context, PollState, Report);
        {ok, _} ->
            {error, invalid_work_item};
        {error, Reason} ->
            retry_or_return({poll, Reason}, Context, PollState, Report)
    end.

-doc "Reset transient failures on an empty poll and rate-limit reports during one idle stretch.".
-spec observe_idle(poll_state(), integer()) -> poll_state().
observe_idle(#{idle := #{since := Since, reported := Reported} = Idle}, Now) ->
    Next =
        case Now - Reported >= ?IDLE_REPORT_MS of
            true ->
                poller_log(info, #{event => still_idle, idle_ms => Now - Since}),
                Idle#{reported := Now};
            false ->
                Idle
        end,
    #{failures => 0, idle => Next};
observe_idle(_, Now) ->
    poller_log(info, #{event => queue_idle}),
    #{failures => 0, idle => #{since => Now, reported => Now}}.

-doc "Acknowledge before transferring an item and discard a claim whose acknowledgement failed.".
-spec ack(lease(), context(), poll_state(), report()) -> {ok, lease()} | eof | failure().
ack(
    #{work_id := Id, environment_id := Env} = Lease,
    #{client := Client} = Context,
    PollState,
    {Server, Tag} = Report
) ->
    Tracked = Lease#{trace => #{ref => make_ref(), ended => atomics:new(1, [])}},
    Server ! {reservation, Tag, Tracked},
    work_trace(work_received, Tracked, Context, #{}),
    Params = #{work_id => Id, environment_id => Env},
    Options = (request_headers(Context))#{
        timeout => #{total_ms => ?ACK_MS, connect_ms => ?ACK_MS, receive_ms => ?ACK_MS}
    },
    case anthropic_client_beta_environments_work:ack(Client, Params, Options) of
        {ok, _} ->
            work_trace(work_ack, Tracked, Context, #{outcome => ok}),
            work_trace(work_processing, Tracked, Context, #{}),
            poller_log(info, #{event => work_claimed}),
            {ok, Tracked};
        {error, Reason} ->
            work_trace(work_ack, Tracked, Context, #{outcome => error}),
            end_trace(Tracked, Context, error),
            Server ! {reservation, Tag, undefined},
            retry_or_return({ack, Reason}, Context, PollState, Report)
    end.

-doc "Keep fatal errors observable and apply capped exponential jitter only for retryable failures.".
-spec retry_or_return({poll | ack, term()}, context(), poll_state(), report()) ->
    {ok, lease()} | eof | failure().
retry_or_return({Operation, Reason}, Context, #{failures := Failures} = PollState, Report) ->
    case retryable(Operation, Reason) of
        true ->
            Attempt = min(Failures + 1, 6),
            Delay = min(60000, 1000 bsl Attempt) + rand:uniform(1000) - 1,
            poller_log(warning, #{
                event => retry, operation => Operation, attempt => Attempt, delay_ms => Delay
            }),
            timer:sleep(Delay),
            poll_loop(Context, PollState#{failures := Attempt}, Report);
        false ->
            poller_log(error, #{event => terminal_failure, operation => Operation}),
            {error, {Operation, Reason}}
    end.

-type poller_log() :: #{
    event := queue_drained | queue_idle | still_idle | work_claimed | retry | terminal_failure,
    idle_ms => non_neg_integer(),
    operation => poll | ack,
    attempt => 1..6,
    delay_ms => non_neg_integer()
}.

-doc "Emit only lifecycle fields, excluding credentials, external identifiers, wire bodies and error payloads.".
-spec poller_log(info | warning | error, poller_log()) -> ok.
poller_log(Level, Fields) ->
    ?LOG(Level, Fields, #{domain => [anthropic, environment, poller]}).

-doc "Discard any HTTP ACK failure and repoll. Fatal poll statuses and unknown local errors remain terminal.".
-spec retryable(poll | ack, term()) -> boolean().
retryable(ack, {http_error, _}) ->
    true;
retryable(poll, {http_error, #{status := Status}}) ->
    Status >= 500 orelse lists:member(Status, [408, 409, 429]);
retryable(_, {invalid_response, _}) ->
    true;
retryable(_, {connection_failed, _}) ->
    true;
retryable(_, timeout) ->
    true;
retryable(_, _) ->
    false.

-doc "Stop an owned item using its session token when present, with the pinned authorization fallback.".
-spec stop_item(lease() | undefined, context()) -> ok | {error, {stop, term()}}.
stop_item(undefined, _) ->
    ok;
stop_item(#{stop_owned := false} = Lease, Context) ->
    end_trace(Lease, Context, ok),
    ok;
stop_item(Lease, Context) ->
    Outcome = stop_owned_item(Lease, Context),
    Status =
        case Outcome of
            ok -> ok;
            {error, _} -> error
        end,
    work_trace(work_stop, Lease, Context, #{outcome => Status}),
    end_trace(Lease, Context, Status),
    Outcome.

-doc "Send the remote stop with the same scoped credential and fallback behavior.".
-spec stop_owned_item(lease(), context()) -> ok | {error, {stop, term()}}.
stop_owned_item(#{item := Item} = Lease, #{client := Client} = Context) ->
    Scoped =
        case item_token(Item) of
            Token when is_binary(Token) ->
                case scope(Client, Token) of
                    {ok, ItemClient} -> ItemClient;
                    {error, _} -> Client
                end;
            undefined ->
                Client
        end,
    case stop_request(Scoped, Lease, Context, true) of
        {error, {http_error, #{status := 401}}} ->
            stop_result(stop_request(Client, Lease, Context, false));
        Outcome ->
            stop_result(Outcome)
    end.

-doc "Emit work diagnostics with a stable correlation and no credential or work payload.".
-spec work_trace(
    work_received | work_ack | work_processing | work_stop | work_end,
    lease(),
    context(),
    #{outcome => ok | error}
) -> ok.
work_trace(
    Kind,
    #{trace := #{ref := Ref}, work_id := Id, environment_id := Env},
    #{client := Client},
    Details
) ->
    Deadline = erlang:monotonic_time(millisecond) + 100,
    case anthropic_client:snapshot(Client, Deadline) of
        {ok, Settings} ->
            Event = Details#{
                event => Kind, request_id => Ref, work_id => Id, environment_id => Env
            },
            anthropic_http:trace(Settings, Event, Deadline);
        _ ->
            ok
    end;
work_trace(_, _, _, _) ->
    ok.

-doc "Close one work correlation even if remote stop is retried or shutdown reenters cleanup.".
-spec end_trace(lease(), context(), ok | error) -> ok.
end_trace(#{trace := #{ended := Ended}} = Lease, Context, Outcome) ->
    case atomics:compare_exchange(Ended, 1, 0, 1) of
        ok -> work_trace(work_end, Lease, Context, #{outcome => Outcome});
        _ -> ok
    end;
end_trace(_, _, _) ->
    ok.

-doc false.
-spec item_token(item()) -> binary() | undefined.
item_token(#{<<"secret">> := Secret}) when is_binary(Secret), byte_size(Secret) > 0 ->
    try json:decode(base64:decode(Secret, #{mode => urlsafe, padding => false})) of
        #{<<"sessions_token">> := Token} when is_binary(Token), byte_size(Token) > 0 -> Token;
        _ -> undefined
    catch
        error:_ -> undefined
    end;
item_token(_) ->
    undefined.

-doc "Send a stop with separate attempt and total deadlines.".
-spec stop_request(anthropic_client:client(), lease(), context(), boolean()) ->
    anthropic_http:dispatch_result().
stop_request(Client, #{work_id := Id, environment_id := Env}, Context, Force) ->
    Options = (request_headers(Context))#{
        timeout => #{
            total_ms => ?STOP_MS, connect_ms => ?STOP_ATTEMPT_MS, receive_ms => ?STOP_ATTEMPT_MS
        },
        max_retries => 5
    },
    anthropic_client_beta_environments_work:stop(
        Client, #{work_id => Id, environment_id => Env, force => Force}, Options
    ).

-doc "Treat conflict as already stopped and preserve other failures as the observed stop outcome.".
-spec stop_result(anthropic_http:dispatch_result()) -> ok | {error, {stop, term()}}.
stop_result({ok, _}) -> ok;
stop_result({error, {http_error, #{status := 409}}}) -> ok;
stop_result({error, Error}) -> {error, {stop, Error}}.

-doc "Tag each request, allowing explicit per-request non-auth headers to take precedence.".
-spec request_headers(context()) -> anthropic_resource_request:batch_id_options().
request_headers(#{headers := Headers}) ->
    Tag = #{name => <<"x-stainless-helper">>, value => <<"environments-work-poller">>},
    #{headers => [Tag | Headers]}.
