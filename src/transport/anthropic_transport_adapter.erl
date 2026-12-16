%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_transport_adapter).

-moduledoc "Run one injected buffered transport attempt and verify its cancellation cleanup.".

-export([request/4, valid/1]).
-export_type([adapter/0, result/0, attempt/0, field/0]).

-type field() :: #{name := binary(), value := binary()}.
-type result() ::
    {ok, #{status := 100..599, headers := [field()], body := binary()}} | {error, atom()}.
-type attempt() :: #{
    method := get | delete | post | put | patch,
    url := binary(),
    headers := [field()],
    body := binary(),
    owner := pid(),
    ref := reference(),
    attempt := non_neg_integer(),
    deadline_ms := integer() | undefined
}.
-type adapter() :: #{
    start := fun((attempt()) -> {ok, term()} | {error, atom()}),
    cancel := fun((term()) -> ok),
    await_cleanup := fun((term()) -> ok | {error, atom()}),
    close => fun(() -> ok),
    ownership => borrowed | owned
}.

-doc "Validate adapter callback arities and the ownership flag without invoking the adapter.".
-spec valid(term()) -> boolean().
valid(#{start := Start, cancel := Cancel, await_cleanup := Await} = Adapter) ->
    Close = maps:get(close, Adapter, undefined),
    is_function(Start, 1) andalso is_function(Cancel, 1) andalso is_function(Await, 1) andalso
        (Close =:= undefined orelse is_function(Close, 0)) andalso
        lists:member(maps:get(ownership, Adapter, borrowed), [borrowed, owned]);
valid(_) ->
    false.

-doc "Run the adapter with a private delivery process; discard duplicate and late terminal messages.".
-spec request(adapter(), attempt(), reference(), integer() | infinity) ->
    result() | {error, {callback_failed, transport | transport_cleanup}}.
request(#{start := Start} = Adapter, Attempt, Operation, Deadline) ->
    Ref = make_ref(),
    Alias = alias(),
    Owner = self(),
    Receiver = spawn(fun() -> receiver(Owner, Alias, Ref) end),
    try
        case
            anthropic_callback:run(Operation, Deadline, fun() ->
                Start(Attempt#{owner := Receiver, ref := Ref})
            end)
        of
            {ok, {ok, Handle}} ->
                await(Adapter, Handle, Operation, Ref, Deadline);
            {ok, {error, Reason}} when is_atom(Reason) -> {error, Reason};
            {error, Reason} when Reason =:= cancelled; Reason =:= timeout ->
                cancel(Adapter, Ref, Reason);
            _ ->
                cancel(Adapter, Ref, {callback_failed, transport})
        end
    after
        _ = unalias(Alias),
        exit(Receiver, kill),
        receive
            {anthropic_transport, Ref, _} -> ok
        after 0 -> ok
        end
    end.

-doc "Forward at most one terminal message, discarding other identities.".
-spec receiver(pid(), reference(), reference()) -> ok.
receiver(Owner, Alias, Ref) ->
    Monitor = monitor(process, Owner),
    receive
        {anthropic_transport, Ref, Result} ->
            Alias ! {anthropic_transport, Ref, Result},
            ok;
        {'DOWN', Monitor, process, Owner, _} ->
            ok
    end.

-doc "Await terminal output or cancel the returned handle and verify release.".
-spec await(adapter(), term(), reference(), reference(), integer() | infinity) ->
    result() | {error, {callback_failed, transport | transport_cleanup}}.
await(Adapter, Handle, Operation, Ref, Deadline) ->
    Wait =
        case Deadline of
            infinity -> infinity;
            _ -> max(0, Deadline - erlang:monotonic_time(millisecond))
        end,
    receive
        {anthropic_cancel, Operation} ->
            cancel(Adapter, Handle, cancelled);
        {anthropic_transport, Ref, Result} ->
            case anthropic_callback:check(Operation, Deadline) of
                ok -> terminal(Result);
                {error, Reason} -> cancel(Adapter, Handle, Reason)
            end
    after Wait ->
        cancel(Adapter, Handle, timeout)
    end.

-doc "Check the adapter's terminal response before it reaches HTTP decoding.".
-spec terminal(term()) -> result() | {error, {callback_failed, transport}}.
terminal({ok, #{status := Status, headers := Headers, body := Body}} = Result) when
    Status >= 100, Status =< 599, is_integer(Status), is_binary(Body), is_list(Headers)
->
    case
        lists:all(
            fun
                (#{name := N, value := V}) -> is_binary(N) andalso is_binary(V);
                (_) -> false
            end,
            Headers
        )
    of
        true -> Result;
        false -> {error, {callback_failed, transport}}
    end;
terminal({error, Reason}) when is_atom(Reason) -> {error, Reason};
terminal(_) ->
    {error, {callback_failed, transport}}.

-doc "Request cancellation and then independently require a cleanup acknowledgement.".
-spec cancel(adapter(), term(), atom() | {callback_failed, transport}) ->
    {error, atom() | {callback_failed, transport | transport_cleanup}}.
cancel(#{cancel := Cancel, await_cleanup := Await}, Identity, Reason) ->
    End = erlang:monotonic_time(millisecond) + 5000,
    _ = anthropic_callback:run(make_ref(), End, fun() -> Cancel(Identity) end),
    case anthropic_callback:run(make_ref(), End, fun() -> Await(Identity) end) of
        {ok, ok} -> {error, Reason};
        _ -> {error, {callback_failed, transport_cleanup}}
    end.
