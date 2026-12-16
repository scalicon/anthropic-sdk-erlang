%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(local_toolset_example).

-moduledoc "Run a beta computer action with an application driver and no external service.".

-export([run/0]).

-doc "Run a borrowed driver action and a local tool with explicit resource cleanup.".
-spec run() -> ok.
run() ->
    ok = run_factory(),
    Driver = #{
        members => [<<"cursor_position">>],
        execute => fun(#{member := <<"cursor_position">>}, _) ->
            {ok, #{<<"x">> => 12, <<"y">> => 34}}
        end
    },
    {ok, Computer} = anthropic_beta_toolsets:computer(Driver, #{}),
    try
        Context = #{ref => make_ref(), deadline => erlang:monotonic_time(millisecond) + 1000},
        Call = #{id => <<"fixture-call">>, name => <<"cursor_position">>, input => #{}},
        {ok, [#{type := text, text := <<"X=12,Y=34">>}]} =
            anthropic_beta_toolset:execute(Computer, Call, Context),
        ok
    after
        ok = anthropic_beta_toolset:close(Computer)
    end.

-doc "Acquire a resource on first dispatch and close the owned tool in an after clause.".
-spec run_factory() -> ok.
run_factory() ->
    {ok, Tool} = anthropic_tool:factory(#{name => <<"status">>, input_schema => #{}}, #{
        acquire => fun(_) -> {ok, atomics:new(1, [])} end,
        execute => fun(Counter, _, _) ->
            {ok, integer_to_binary(atomics:add_get(Counter, 1, 1))}
        end,
        release => fun(_, _) -> ok end
    }),
    try
        {ok, Registry} = anthropic_tool:registry([Tool]),
        Context = #{ref => make_ref(), deadline => erlang:monotonic_time(millisecond) + 1000},
        {ok, #{content := <<"1">>}} = anthropic_tool:result(
            Registry, #{id => <<"local">>, name => <<"status">>, input => #{}}, Context
        ),
        ok
    after
        ok = anthropic_tool:close(Tool)
    end.
