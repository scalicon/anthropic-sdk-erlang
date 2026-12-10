%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT

-module(anthropic_callback).

-moduledoc "Run application callbacks while enforcing operation cancellation and deadline.".

-export([run/3, run_next/4, check/2]).

-type callback_error() :: {error, cancelled | timeout | callback_failed}.

-doc "Run middleware in a monitored worker while the caller owns its single transport continuation.".
-spec run_next(
    reference(),
    fun(() -> integer() | infinity),
    fun((fun((Input) -> Output)) -> Value),
    fun((Input) -> Output)
) -> {ok, Value} | callback_error().
run_next(Ref, ReadDeadline, Hook, Next) ->
    case check(Ref, ReadDeadline()) of
        ok ->
            Caller = self(),
            Operation = get(anthropic_operation),
            Tag = make_ref(),
            {Worker, Monitor} = spawn_monitor(fun() ->
                _ = put(anthropic_operation, Operation),
                Local = self(),
                Continuation = fun(Input) ->
                    case self() =:= Local of
                        true ->
                            Caller ! {Tag, next, Input},
                            receive
                                {Tag, response, Reply} -> Reply
                            end;
                        false ->
                            {error, {callback_failed, middleware}}
                    end
                end,
                Result =
                    try
                        {ok, Hook(Continuation)}
                    catch
                        _:_ -> {error, callback_failed}
                    end,
                Caller ! {Tag, Result}
            end),
            _ = spawn(fun() -> watch(Caller, Worker) end),
            wait_next(
                #{
                    ref => Ref,
                    read_deadline => ReadDeadline,
                    tag => Tag,
                    worker => Worker,
                    monitor => Monitor
                },
                Next
            );
        {error, _} = Error ->
            Error
    end.

-type next_context() :: #{
    ref := reference(),
    read_deadline := fun(() -> integer() | infinity),
    tag := reference(),
    worker := pid(),
    monitor := reference()
}.

-doc "Execute at most one continuation in the caller and keep cancellation local to this attempt.".
-spec wait_next(
    next_context(),
    fun((anthropic_http:middleware_request()) -> anthropic_http:middleware_result()) | consumed
) ->
    {ok, anthropic_http:middleware_result()} | callback_error().
wait_next(
    #{ref := Ref, read_deadline := ReadDeadline, tag := Tag, worker := Worker, monitor := Monitor} =
        Context,
    Next
) ->
    Wait =
        case ReadDeadline() of
            infinity -> infinity;
            Deadline -> max(0, Deadline - erlang:monotonic_time(millisecond))
        end,
    receive
        {Tag, next, Input} when is_function(Next, 1) ->
            case Next(Input) of
                {error, Reason} = Error when Reason =:= cancelled; Reason =:= timeout ->
                    stop(Worker, Monitor, Tag),
                    Error;
                Reply ->
                    Worker ! {Tag, response, Reply},
                    wait_next(Context, consumed)
            end;
        {Tag, next, _} ->
            Worker ! {Tag, response, {error, {callback_failed, middleware}}},
            wait_next(Context, consumed);
        {Tag, Result} ->
            _ = demonitor(Monitor, [flush]),
            case check(Ref, ReadDeadline()) of
                ok -> Result;
                {error, _} = Error -> Error
            end;
        {'DOWN', Monitor, process, Worker, _} ->
            {error, callback_failed};
        {anthropic_cancel, Ref} ->
            stop(Worker, Monitor, Tag),
            {error, cancelled}
    after Wait ->
        stop(Worker, Monitor, Tag),
        {error, timeout}
    end.

-doc "Reject expired or cancelled work before starting another callback or transport attempt.".
-spec check(reference(), integer() | infinity) -> ok | {error, cancelled | timeout}.
check(Ref, Deadline) ->
    receive
        {anthropic_cancel, Ref} -> {error, cancelled}
    after 0 ->
        case Deadline =:= infinity orelse Deadline > erlang:monotonic_time(millisecond) of
            true -> ok;
            false -> {error, timeout}
        end
    end.

-doc "Run the callback in a monitored worker. Terminate it on cancellation or deadline and discard late output.".
-spec run(reference(), integer() | infinity, fun(() -> Value)) ->
    {ok, Value} | {error, cancelled | timeout | callback_failed}.
run(Ref, Deadline, Fun) ->
    case check(Ref, Deadline) of
        ok -> start(Ref, Deadline, Fun);
        {error, _} = Error -> Error
    end.

-doc "Watch the caller and kill callback work if its caller disappears.".
-spec start(reference(), integer() | infinity, fun(() -> Value)) ->
    {ok, Value} | {error, cancelled | timeout | callback_failed}.
start(Ref, Deadline, Fun) ->
    Caller = self(),
    Operation = get(anthropic_operation),
    Tag = make_ref(),
    {Worker, Monitor} = spawn_monitor(fun() ->
        _ = put(anthropic_operation, Operation),
        Result =
            try
                {ok, Fun()}
            catch
                _:_ -> {error, callback_failed}
            end,
        Caller ! {Tag, Result}
    end),
    _ = spawn(fun() -> watch(Caller, Worker) end),
    Wait =
        case Deadline of
            infinity -> infinity;
            _ -> max(0, Deadline - erlang:monotonic_time(millisecond))
        end,
    receive
        {Tag, Result} ->
            _ = demonitor(Monitor, [flush]),
            case check(Ref, Deadline) of
                ok -> Result;
                {error, _} = Error -> Error
            end;
        {'DOWN', Monitor, process, Worker, _} ->
            {error, callback_failed};
        {anthropic_cancel, Ref} ->
            stop(Worker, Monitor, Tag),
            {error, cancelled}
    after Wait ->
        stop(Worker, Monitor, Tag),
        {error, timeout}
    end.

-doc "Terminate the callback, await worker exit and remove any queued completion.".
-spec stop(pid(), reference(), reference()) -> ok.
stop(Worker, Monitor, Tag) ->
    exit(Worker, kill),
    receive
        {'DOWN', Monitor, process, Worker, _} -> ok
    end,
    receive
        {Tag, _} -> ok;
        {Tag, next, _} -> ok
    after 0 -> ok
    end.

-doc "Release both monitors when either the owner or worker exits.".
-spec watch(pid(), pid()) -> ok.
watch(Owner, Worker) ->
    OwnerMonitor = monitor(process, Owner),
    WorkerMonitor = monitor(process, Worker),
    receive
        {'DOWN', OwnerMonitor, process, Owner, _} ->
            exit(Worker, kill),
            ok;
        {'DOWN', WorkerMonitor, process, Worker, _} ->
            ok
    end.
