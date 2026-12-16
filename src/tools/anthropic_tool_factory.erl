%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_tool_factory).

-moduledoc "Own one lazily acquired resource per function tool and coordinate concurrent first calls.".

-behaviour(gen_server).

-export([start/1, execute/3, close/2]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2, terminate/2, format_status/1]).
-export_type([callbacks/0, handle/0]).

-type context() :: anthropic_tool:context().
-type callbacks() :: #{
    acquisition => eager | lazy,
    ownership => owned | borrowed,
    acquire := fun((context()) -> {ok, term()} | {error, atom()}),
    execute := fun((term(), anthropic_tool:call(), context()) -> anthropic_tool:execution()),
    release := fun((term(), context()) -> ok)
}.
-type flight() :: #{pid := pid(), monitor := reference(), ref := reference()}.
-type waiters() :: #{reference() => gen_server:from()}.
-type phase() :: dormant | {acquiring, flight(), waiters()} | {ready, term()} | closed.
-opaque handle() :: #{pid := pid(), terminal := atomics:atomics_ref()}.
-type state() :: #{
    owner := reference(),
    callbacks := callbacks(),
    phase := phase(),
    terminal := atomics:atomics_ref(),
    users := #{reference() => pid()},
    closing := boolean()
}.

-doc "Start ownership. Explicit eager mode acquires before returning.".
-spec start(callbacks()) -> {ok, handle()} | {error, invalid_tool}.
start(#{acquire := Acquire, execute := Execute, release := Release} = Callbacks) when
    is_function(Acquire, 1), is_function(Execute, 3), is_function(Release, 2)
->
    Acquisition = maps:get(acquisition, Callbacks, lazy),
    Ownership = maps:get(ownership, Callbacks, owned),
    case
        lists:member(Acquisition, [lazy, eager]) andalso lists:member(Ownership, [owned, borrowed])
    of
        true -> start_validated(Callbacks, Acquisition);
        false -> {error, invalid_tool}
    end;
start(_) ->
    {error, invalid_tool}.

-doc "Create the coordinator only after choosing a valid local ownership policy.".
-spec start_validated(callbacks(), eager | lazy) -> {ok, handle()} | {error, invalid_tool}.
start_validated(Callbacks, Acquisition) ->
    Terminal = atomics:new(1, []),
    case gen_server:start(?MODULE, {self(), Callbacks, Terminal}, []) of
        {ok, Pid} ->
            start_mode(#{pid => Pid, terminal => Terminal}, Acquisition);
        {error, _} ->
            {error, invalid_tool}
    end.

-doc "Keep lazy construction free of resource effects, or finish eager acquisition in the constructor.".
-spec start_mode(handle(), eager | lazy) -> {ok, handle()} | {error, invalid_tool}.
start_mode(Handle, lazy) ->
    {ok, Handle};
start_mode(#{pid := Pid} = Handle, eager) ->
    Deadline = erlang:monotonic_time(millisecond) + 5000,
    case call(Pid, checkout, Deadline) of
        {ok, _, _} ->
            ok = gen_server:cast(Pid, {checked_in, self()}),
            {ok, Handle};
        _ ->
            _ = call(Pid, close, erlang:monotonic_time(millisecond) + 5000),
            {error, invalid_tool}
    end.

-doc "Execute with the shared acquired resource under the existing tool callback deadline.".
-spec execute(handle(), anthropic_tool:call(), context()) -> anthropic_tool:execution().
execute(#{pid := Pid}, Call, #{deadline := Deadline} = Context) ->
    case call(Pid, checkout, Deadline) of
        {ok, Resource, Execute} ->
            try
                Execute(Resource, Call, Context)
            after
                ok = gen_server:cast(Pid, {checked_in, self()})
            end;
        {error, Reason} ->
            {error, Reason}
    end.

-doc "Shut the factory and wait for its release result within the caller's deadline.".
-spec close(handle(), context()) -> ok | {error, atom()}.
close(#{pid := Pid, terminal := Terminal}, #{deadline := Deadline}) ->
    case call(Pid, close, Deadline) of
        {error, closed} ->
            case atomics:get(Terminal, 1) of
                1 -> ok;
                _ -> {error, cleanup_unconfirmed}
            end;
        ok ->
            ok;
        {error, _} = Error ->
            Error
    end.

-doc "Limit the call by the caller's deadline and normalize termination.".
-spec call(pid(), checkout | close, integer() | infinity) ->
    ok
    | {error, atom()}
    | {ok, term(), fun((term(), anthropic_tool:call(), context()) -> anthropic_tool:execution())}.
call(Factory, Request, Deadline) ->
    try
        gen_server:call(Factory, Request, anthropic_retry:remaining(Deadline))
    catch
        exit:{timeout, _} -> {error, timeout};
        exit:{noproc, _} -> {error, closed};
        exit:{normal, _} -> {error, closed};
        exit:_ -> {error, callback_failed}
    end.

-doc false.
-spec init({pid(), callbacks(), atomics:atomics_ref()}) -> {ok, state()}.
init({Owner, Callbacks, Terminal}) ->
    {ok, #{
        owner => monitor(process, Owner),
        callbacks => Callbacks,
        phase => dormant,
        terminal => Terminal,
        users => #{},
        closing => false
    }}.

-doc false.
-spec handle_call(checkout | close, gen_server:from(), state()) ->
    {reply, term(), state()} | {noreply, state()} | {stop, normal, term(), state()}.
handle_call(checkout, _, #{closing := true} = State) ->
    {reply, {error, closed}, State};
handle_call(
    checkout,
    {Pid, _},
    #{
        phase := {ready, Resource}, callbacks := #{execute := Execute}, users := Users
    } = State
) ->
    {reply, {ok, Resource, Execute}, State#{users := Users#{monitor(process, Pid) => Pid}}};
handle_call(checkout, From, #{phase := dormant, callbacks := Callbacks} = State) ->
    Caller = self(),
    Ref = make_ref(),
    Deadline = erlang:monotonic_time(millisecond) + 5000,
    {Pid, Monitor} = spawn_monitor(fun() ->
        acquire(Caller, #{ref => Ref, deadline => Deadline}, Callbacks)
    end),
    {noreply, State#{
        phase := {acquiring, #{pid => Pid, monitor => Monitor, ref => Ref}, add_waiter(From, #{})}
    }};
handle_call(checkout, From, #{phase := {acquiring, Flight, Waiters}} = State) ->
    {noreply, State#{phase := {acquiring, Flight, add_waiter(From, Waiters)}}};
handle_call(checkout, _, State) ->
    {reply, {error, closed}, State};
handle_call(close, _, #{users := Users} = State) when map_size(Users) > 0 ->
    case lists:any(fun erlang:is_process_alive/1, maps:values(Users)) of
        true ->
            {reply, {error, busy}, State};
        false ->
            {Outcome, Closed} = finish(State),
            {stop, normal, Outcome, Closed}
    end;
handle_call(close, _, State) ->
    {Outcome, Closed} = finish(State),
    {stop, normal, Outcome, Closed}.

-doc "Keep custody of newly acquired resources until the factory accepts the handoff.".
-spec acquire(pid(), context(), callbacks()) -> ok.
acquire(Factory, #{ref := Ref, deadline := Deadline} = Context, #{
    acquire := Acquire, release := Release
}) ->
    FactoryMonitor = monitor(process, Factory),
    Discard = fun
        ({ok, Resource}) -> ok = release_value(Resource, Release);
        (_) -> ok
    end,
    Result = anthropic_callback:run(Ref, Deadline, fun() -> Acquire(Context) end, Discard),
    _ = Factory ! {acquired, Ref, Result},
    case Result of
        {ok, {ok, _} = Acquired} ->
            receive
                {take_resource, Ref} -> ok;
                {'DOWN', FactoryMonitor, process, Factory, _} -> Discard(Acquired)
            end;
        _ ->
            ok
    end.

-doc "Watch each operation owner independently while the first acquisition is shared.".
-spec add_waiter(gen_server:from(), waiters()) -> waiters().
add_waiter({Pid, _} = From, Waiters) ->
    Waiters#{monitor(process, Pid) => From}.

-doc false.
-spec handle_cast(term(), state()) -> {noreply, state()} | {stop, normal, state()}.
handle_cast({checked_in, Caller}, #{users := Users} = State) ->
    Remaining = maps:filter(
        fun(Ref, Pid) ->
            case Pid =:= Caller of
                true ->
                    _ = demonitor(Ref, [flush]),
                    false;
                false ->
                    true
            end
        end,
        Users
    ),
    user_left(State#{users := Remaining});
handle_cast(_, State) ->
    {noreply, State}.

-doc false.
-spec handle_info(term(), state()) -> {noreply, state()} | {stop, normal, state()}.
handle_info({'DOWN', Owner, process, _, _}, #{owner := Owner} = State) ->
    user_left(State#{closing := true});
handle_info(
    {acquired, Ref, Result},
    #{
        phase := {acquiring, #{ref := Ref, monitor := Monitor, pid := Pid}, Waiters},
        callbacks := #{execute := Execute}
    } = State
) ->
    _ = demonitor(Monitor, [flush]),
    case Result of
        {ok, {ok, Resource}} ->
            _ = Pid ! {take_resource, Ref},
            Users = maps:map(
                fun(_, {Caller, _} = From) ->
                    _ = gen_server:reply(From, {ok, Resource, Execute}),
                    Caller
                end,
                Waiters
            ),
            {noreply, State#{phase := {ready, Resource}, users := Users}};
        {ok, {error, Reason}} when is_atom(Reason) ->
            ok = reply_waiters(Waiters, {error, Reason}),
            {noreply, State#{phase := dormant}};
        _ ->
            ok = reply_waiters(Waiters, {error, acquisition_failed}),
            {noreply, State#{phase := dormant}}
    end;
handle_info(
    {'DOWN', Monitor, process, _, _},
    #{
        phase := {acquiring, #{monitor := Monitor}, Waiters}
    } = State
) ->
    ok = reply_waiters(Waiters, {error, acquisition_failed}),
    {noreply, State#{phase := dormant}};
handle_info(
    {'DOWN', Monitor, process, _, _},
    #{
        phase := {acquiring, Flight, Waiters}
    } = State
) ->
    Remaining = maps:remove(Monitor, Waiters),
    case map_size(Remaining) of
        0 ->
            _ = maps:get(pid, Flight) ! {anthropic_cancel, maps:get(ref, Flight)},
            ok;
        _ ->
            ok
    end,
    {noreply, State#{phase := {acquiring, Flight, Remaining}}};
handle_info({'DOWN', Monitor, process, _, _}, #{users := Users} = State) ->
    user_left(State#{users := maps:remove(Monitor, Users)});
handle_info(_, State) ->
    {noreply, State}.

-doc "After owner death, let admitted calls exit before releasing their resource.".
-spec user_left(state()) -> {noreply, state()} | {stop, normal, state()}.
user_left(#{closing := true, users := Users} = State) when map_size(Users) =:= 0 ->
    {_, Closed} = finish(State),
    {stop, normal, Closed};
user_left(State) ->
    {noreply, State}.

-doc "Reply once to each live waiter and release its monitor.".
-spec reply_waiters(waiters(), term()) -> ok.
reply_waiters(Waiters, Reply) ->
    maps:foreach(
        fun(Monitor, From) ->
            _ = demonitor(Monitor, [flush]),
            _ = gen_server:reply(From, Reply),
            ok
        end,
        Waiters
    ).

-doc "Release one acquired resource or cancel a pending acquisition and collect its outcome.".
-spec release(state()) -> {ok | {error, atom()}, state()}.
release(#{phase := {ready, Resource}, callbacks := #{release := Release}} = State) ->
    {release_value(Resource, Release), State#{phase := closed}};
release(#{phase := {acquiring, #{pid := Pid, monitor := Monitor, ref := Ref}, Waiters}} = State) ->
    ok = reply_waiters(Waiters, {error, closed}),
    _ = Pid ! {anthropic_cancel, Ref},
    receive
        {acquired, Ref, {ok, {ok, Resource}}} ->
            _ = Pid ! {take_resource, Ref},
            _ = demonitor(Monitor, [flush]),
            release(State#{phase := {ready, Resource}});
        {'DOWN', Monitor, process, Pid, normal} ->
            {ok, State#{phase := closed}};
        {'DOWN', Monitor, process, Pid, _} ->
            {{error, callback_failed}, State#{phase := closed}}
    after 1000 ->
        {{error, timeout}, State#{phase := closed}}
    end;
release(State) ->
    {ok, State#{phase := closed}}.

-doc "Record confirmed cleanup exactly once for idempotent close.".
-spec finish(state()) -> {ok | {error, atom()}, state()}.
finish(#{terminal := Terminal} = State) ->
    case release(State) of
        {ok, Closed} ->
            ok = atomics:put(Terminal, 1, 1),
            {ok, Closed};
        {{error, _} = Error, Closed} ->
            ok = atomics:put(Terminal, 1, 2),
            {Error, Closed}
    end.

-doc "Invoke the explicit release callback under a bounded cleanup deadline.".
-spec release_value(term(), fun((term(), context()) -> ok)) -> ok | {error, atom()}.
release_value(Resource, Release) ->
    Deadline = erlang:monotonic_time(millisecond) + 4000,
    Ref = make_ref(),
    case
        anthropic_callback:run(Ref, Deadline, fun() ->
            Release(Resource, #{ref => Ref, deadline => Deadline})
        end)
    of
        {ok, ok} -> ok;
        {error, Reason} -> {error, Reason};
        _ -> {error, callback_failed}
    end.

-doc false.
-spec terminate(term(), state()) -> ok.
terminate(_, #{phase := closed}) ->
    ok;
terminate(_, State) ->
    _ = finish(State),
    ok.

-doc false.
-spec format_status(gen_server:format_status()) -> gen_server:format_status().
format_status(Status) ->
    maps:without([message, reason, log], Status#{state => redacted}).
