%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT

-module(anthropic_environment_poller).

-moduledoc """
A local cursor for self-hosted environment work. Each delivered item has been
acknowledged. With auto_stop, the cursor owns that item until the next call,
explicit close or owner death. The Client and transport remain borrowed.
""".

-behaviour(gen_server).

-export([new/3, next/1, stop/1, close/1]).
-export([item_token/1, next/2]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2, terminate/2, format_status/1]).
-export_type([poller/0, environment_params/0, options/0, error_reason/0]).

-define(ACK_MS, 30000).
-define(STOP_MS, 60000).
-define(STOP_ATTEMPT_MS, 10000).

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
-type lease() :: #{work_id := binary(), environment_id := binary(), item := item()}.
-type error_reason() ::
    closed
    | busy
    | invalid_poller_owner
    | invalid_environment
    | invalid_poller_options
    | invalid_work_item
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
    pid := pid(), monitor := reference(), tag := reference(), from := gen_server:from()
}.
-type state() :: #{
    owner := pid(),
    owner_monitor := reference(),
    context := context(),
    busy := in_flight() | undefined,
    item := lease() | undefined,
    terminal := boolean()
}.
-type request() :: next | stop | close.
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
        {finish, Ref} ->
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
    Owned = terminate_poll(Busy, Lease, maps:get(auto_stop, Context)),
    Outcome = stop_item(Owned, Context),
    {stop, normal, Outcome, State#{busy := undefined, item := undefined}};
handle_call(_, _, #{busy := Current} = State) when Current =/= undefined ->
    {reply, {error, busy}, State};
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
                ok -> poll_loop(Context, 0);
                {error, _} = Error -> Error
            end,
        _ = Server ! {poll_result, Tag, Outcome}
    end),
    {noreply, State#{busy := #{pid => Pid, monitor => Monitor, tag => Tag, from => From}}};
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
handle_info(
    {poll_result, Tag, Result}, #{busy := #{tag := Tag, monitor := Monitor, from := From}} = State
) ->
    _ = demonitor(Monitor, [flush]),
    {Value, Updated} = record_result(Result, State#{busy := undefined}),
    _ = gen_server:reply(From, Value),
    {noreply, Updated};
handle_info(
    {'DOWN', Monitor, process, _, _}, #{busy := #{monitor := Monitor, from := From}} = State
) ->
    _ = gen_server:reply(From, {error, {poll, operation_failed}}),
    {noreply, State#{busy := undefined}};
handle_info(_, State) ->
    {noreply, State}.

-doc false.
-spec terminate(term(), state()) -> ok.
terminate(_, #{busy := Busy, context := Context, item := Lease}) ->
    Owned = terminate_poll(Busy, Lease, maps:get(auto_stop, Context)),
    _ = stop_item(Owned, Context),
    ok.

-doc false.
-spec format_status(gen_server:format_status()) -> gen_server:format_status().
format_status(Status) ->
    maps:without([message, log, reason], Status#{state => redacted}).

-doc "Cancel the SDK request owner and inspect any terminal reservation sent before its DOWN.".
-spec terminate_poll(in_flight() | undefined, lease() | undefined, boolean()) ->
    lease() | undefined.
terminate_poll(undefined, Lease, _) ->
    Lease;
terminate_poll(#{pid := Pid} = Busy, Lease, AutoStop) ->
    exit(Pid, kill),
    await_poll(Busy, Lease, AutoStop).

-doc "Consume terminal poller notifications until the operation owner has stopped.".
-spec await_poll(in_flight(), lease() | undefined, boolean()) -> lease() | undefined.
await_poll(#{pid := Pid, monitor := Monitor, tag := Tag} = Busy, Lease, AutoStop) ->
    receive
        {released, Tag, ok} ->
            await_poll(Busy, undefined, AutoStop);
        {poll_result, Tag, {ok, Item}} when AutoStop ->
            await_poll(Busy, Item, AutoStop);
        {'DOWN', Monitor, process, Pid, _} ->
            Lease
    after 5000 ->
        _ = demonitor(Monitor, [flush]),
        Lease
    end.

-doc "Keep an acknowledged item only when the poller was asked to own its stop lifecycle.".
-spec record_result({ok, lease()} | eof | failure(), state()) -> {result(), state()}.
record_result({ok, #{item := Item} = Lease}, #{context := #{auto_stop := true}} = State) ->
    {{ok, Item}, State#{item := Lease}};
record_result({ok, #{item := Item}}, State) ->
    {{ok, Item}, State};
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
            (Worker =:= undefined orelse (is_binary(Worker) andalso byte_size(Worker) > 0)) andalso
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

-doc "Use a supplied worker ID or create a hostname-prefixed ID for this cursor.".
-spec worker_id(binary() | undefined) -> binary().
worker_id(undefined) ->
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
-spec poll_loop(context(), non_neg_integer()) -> {ok, lease()} | eof | failure().
poll_loop(#{client := Client, poll := Params, drain := Drain} = Context, Failures) ->
    case anthropic_client_beta_environments_work:poll(Client, Params, request_headers(Context)) of
        {ok, null} when Drain -> eof;
        {ok, null} ->
            timer:sleep(999 + rand:uniform(2000)),
            poll_loop(Context, 0);
        {ok, #{<<"id">> := WorkId, <<"environment_id">> := EnvironmentId} = Item} when
            is_binary(WorkId), is_binary(EnvironmentId)
        ->
            Lease = #{work_id => WorkId, environment_id => EnvironmentId, item => Item},
            ack(Lease, Context, Failures);
        {ok, _} ->
            {error, invalid_work_item};
        {error, Reason} ->
            retry_or_return(poll, Reason, Context, Failures)
    end.

-doc "Acknowledge before transferring an item and discard a claim whose acknowledgement failed.".
-spec ack(lease(), context(), non_neg_integer()) -> {ok, lease()} | eof | failure().
ack(#{work_id := Id, environment_id := Env} = Lease, #{client := Client} = Context, Failures) ->
    Params = #{work_id => Id, environment_id => Env},
    Options = (request_headers(Context))#{timeout => #{total_ms => ?ACK_MS}},
    case anthropic_client_beta_environments_work:ack(Client, Params, Options) of
        {ok, _} -> {ok, Lease};
        {error, Reason} -> retry_or_return(ack, Reason, Context, Failures)
    end.

-doc "Keep fatal errors observable and apply capped exponential jitter only for retryable failures.".
-spec retry_or_return(poll | ack, term(), context(), non_neg_integer()) ->
    {ok, lease()} | eof | failure().
retry_or_return(Operation, Reason, Context, Failures) ->
    case retryable(Reason) of
        true ->
            timer:sleep(min(60000, 1000 bsl min(Failures + 1, 6)) + rand:uniform(1000) - 1),
            poll_loop(Context, min(Failures + 1, 6));
        false ->
            {error, {Operation, Reason}}
    end.

-doc "Match the retryable HTTP codes and recognized transport failures.".
-spec retryable(term()) -> boolean().
retryable({http_error, #{status := Status}}) ->
    Status >= 500 orelse lists:member(Status, [408, 409, 429]);
retryable({invalid_response, _}) ->
    true;
retryable({connection_failed, _}) ->
    true;
retryable(timeout) ->
    true;
retryable(_) ->
    false.

-doc "Stop an owned item using its session token when present, with the pinned authorization fallback.".
-spec stop_item(lease() | undefined, context()) -> ok | {error, {stop, term()}}.
stop_item(undefined, _) ->
    ok;
stop_item(#{item := Item} = Lease, #{client := Client} = Context) ->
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
        timeout => #{total_ms => ?STOP_MS, receive_ms => ?STOP_ATTEMPT_MS}, max_retries => 5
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
