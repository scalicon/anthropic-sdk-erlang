%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_tool_factory_SUITE).

-moduledoc "Exercise lazy tool ownership with concurrent callers and real monitor barriers.".

-export([
    all/0,
    concurrent_first_use/1,
    acquisition_failure_and_cancel/1,
    eager_and_busy_close/1,
    unconfirmed_release/1
]).

-doc "Run the factory lifecycle cases.".
-spec all() ->
    [
        concurrent_first_use
        | acquisition_failure_and_cancel
        | eager_and_busy_close
        | unconfirmed_release,
        ...
    ].
all() ->
    [
        concurrent_first_use,
        acquisition_failure_and_cancel,
        eager_and_busy_close,
        unconfirmed_release
    ].

-doc "A failed release is attempted once and subsequent close reports unconfirmed cleanup.".
-spec unconfirmed_release(list()) -> ok.
unconfirmed_release(_) ->
    Counter = atomics:new(1, []),
    {ok, Tool} = anthropic_tool:factory(definition(), #{
        acquisition => eager,
        acquire => fun(_) -> {ok, <<"ready">>} end,
        execute => fun(Value, _, _) -> {ok, Value} end,
        release => fun(_, _) ->
            case atomics:add_get(Counter, 1, 1) of
                1 -> error(fixture_release_failure);
                _ -> ok
            end
        end
    }),
    {error, callback_failed} = anthropic_tool:close(Tool),
    {error, cleanup_unconfirmed} = anthropic_tool:close(Tool),
    1 = atomics:get(Counter, 1),
    ok.

-doc "Eager construction acquires before returning and an active call prevents premature release.".
-spec eager_and_busy_close(list()) -> ok.
eager_and_busy_close(_) ->
    Parent = self(),
    {ok, Tool} = anthropic_tool:factory(definition(), #{
        acquisition => eager,
        ownership => borrowed,
        acquire => fun(_) ->
            _ = Parent ! eager_acquired,
            {ok, <<"ready">>}
        end,
        execute => fun(Resource, _, _) ->
            _ = Parent ! {running, self()},
            receive
                finish -> {ok, Resource}
            end
        end,
        release => fun(_, _) ->
            _ = Parent ! eager_released,
            ok
        end
    }),
    try
        receive
            eager_acquired -> ok
        after 0 -> ct:fail(not_eager)
        end,
        ok = leave_borrowed_open(Tool),
        {ok, Registry} = anthropic_tool:registry([Tool]),
        {Owner, Monitor} = start(Registry, <<"eager">>),
        Running =
            receive
                {running, Pid} -> Pid
            after 1000 -> ct:fail(no_active_tool)
            end,
        {error, busy} = anthropic_tool:close(Tool),
        receive
            eager_released -> ct:fail(released_during_call)
        after 0 -> ok
        end,
        _ = Running ! finish,
        receive
            {result, <<"eager">>, {ok, #{content := <<"ready">>}}} -> ok
        after 1000 -> ct:fail(no_eager_result)
        end,
        receive
            {'DOWN', Monitor, process, Owner, normal} -> ok
        after 1000 -> ct:fail(owner_alive)
        end,
        ok = anthropic_tool:close(Tool),
        receive
            eager_released -> ok
        after 1000 -> ct:fail(no_eager_release)
        end
    after
        ok = anthropic_tool:close(Tool)
    end.

-doc "Closing a Session must leave an explicitly borrowed factory with the application.".
-spec leave_borrowed_open(anthropic_tool:tool()) -> ok.
leave_borrowed_open(Tool) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, Client} = anthropic_client:new(#{api_key => "fixture", base_url => "http://127.0.0.1:1"}),
    try
        {ok, Runner} = anthropic_client_beta_sessions_events:tool_runner(
            Client, #{session_id => <<"fixture">>, tools => [Tool]}
        ),
        ok = anthropic_session_tool_runner:close(Runner),
        receive
            eager_released -> ct:fail(closed_borrowed_factory)
        after 0 -> ok
        end
    after
        ok = anthropic_client:close(Client)
    end.

-doc "Two calls share one acquisition. Repeated explicit close releases that resource once.".
-spec concurrent_first_use(list()) -> ok.
concurrent_first_use(_) ->
    Parent = self(),
    {ok, Tool} = anthropic_tool:factory(definition(), #{
        acquire => fun(_) ->
            _ = Parent ! {acquiring, self()},
            receive
                ready -> {ok, <<"shared">>}
            end
        end,
        execute => fun(Resource, _, _) -> {ok, Resource} end,
        release => fun(Resource, _) ->
            _ = Parent ! {released, Resource},
            ok
        end
    }),
    try
        {ok, Registry} = anthropic_tool:registry([Tool]),
        First = start(Registry, <<"first">>),
        Acquirer =
            receive
                {acquiring, Pid} -> Pid
            after 1000 -> ct:fail(no_acquisition)
            end,
        Second = start(Registry, <<"second">>),
        Acquirer ! ready,
        ok = confirm(First, first),
        ok = confirm(Second, second),
        ok = anthropic_tool:close(Tool),
        receive
            {released, <<"shared">>} -> ok
        after 1000 -> ct:fail(no_release)
        end,
        ok = anthropic_tool:close(Tool),
        receive
            {acquiring, _} -> ct:fail(acquired_twice);
            {released, _} -> ct:fail(released_twice)
        after 0 -> ok
        end
    after
        ok = anthropic_tool:close(Tool)
    end.

-doc "Publish a tagged acquisition failure and cancel a later acquisition when its only caller disappears.".
-spec acquisition_failure_and_cancel(list()) -> ok.
acquisition_failure_and_cancel(_) ->
    Parent = self(),
    Count = atomics:new(1, []),
    {ok, Tool} = anthropic_tool:factory(definition(), #{
        acquire => fun(_) ->
            case atomics:add_get(Count, 1, 1) of
                1 ->
                    {error, fixture_acquisition_failed};
                _ ->
                    _ = Parent ! {acquiring, self()},
                    receive
                        unexpected -> {ok, <<"unexpected">>}
                    end
            end
        end,
        execute => fun(Resource, _, _) -> {ok, Resource} end,
        release => fun(Resource, _) ->
            _ = Parent ! {released, Resource},
            ok
        end
    }),
    try
        {ok, Registry} = anthropic_tool:registry([Tool]),
        {ok, #{is_error := true}} = invoke(Registry, <<"failure">>),
        {Caller, CallerMonitor} = start(Registry, <<"cancelled">>),
        Acquirer =
            receive
                {acquiring, Pid} -> Pid
            after 1000 -> ct:fail(no_second_acquisition)
            end,
        Watch = monitor(process, Acquirer),
        exit(Caller, kill),
        receive
            {'DOWN', CallerMonitor, process, Caller, killed} -> ok
        after 1000 -> ct:fail(caller_alive)
        end,
        receive
            {'DOWN', Watch, process, Acquirer, _} -> ok
        after 1000 -> ct:fail(acquisition_alive)
        end,
        ok = anthropic_tool:close(Tool),
        receive
            {released, _} -> ct:fail(released_missing_resource)
        after 0 -> ok
        end
    after
        ok = anthropic_tool:close(Tool)
    end.

-doc "Return the wire definition shared by all test tools.".
-spec definition() -> anthropic_tool:definition().
definition() -> #{name => <<"factory">>, input_schema => #{}}.

-doc "Invoke the public dispatcher in an independent owner process.".
-spec start(anthropic_tool:registry(), binary()) -> {pid(), reference()}.
start(Registry, Id) ->
    Parent = self(),
    spawn_monitor(fun() -> Parent ! {result, Id, invoke(Registry, Id)} end).

-doc "Return the public tool result with an independent cancellation reference.".
-spec invoke(anthropic_tool:registry(), binary()) -> anthropic_tool:result().
invoke(Registry, Id) ->
    anthropic_tool:result(
        Registry,
        #{name => <<"factory">>, input => #{}, id => Id},
        #{ref => make_ref(), deadline => infinity}
    ).

-doc "Verify the cached result and independent owner completion.".
-spec confirm({pid(), reference()}, first | second) -> ok.
confirm({Pid, Monitor}, Name) ->
    Id = atom_to_binary(Name),
    receive
        {result, Id, {ok, #{content := <<"shared">>}}} -> ok
    after 1000 -> ct:fail({missing_factory_result, Id})
    end,
    receive
        {'DOWN', Monitor, process, Pid, normal} -> ok
    after 1000 -> ct:fail({factory_caller_alive, Id})
    end.
