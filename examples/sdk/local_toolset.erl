%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(local_toolset).

-moduledoc """
Exercise a resource-backed tool and a synthetic computer driver locally.

From the project root:

```text
$ rebar3 shell
1> {ok, _} = application:ensure_all_started(anthropic).
2> c("examples/sdk/local_toolset.erl").
3> local_toolset:run().
```

Copy the Erlang commands into the shell:

```erlang
{ok, _} = application:ensure_all_started(anthropic).
c("examples/sdk/local_toolset.erl").
local_toolset:run().
```

Output from one run

```erlang
Resource-backed counter: 1
Synthetic cursor position: X=12,Y=34
ok
```
""".

-export([run/0]).

-doc "Exercise a resource-backed tool and a synthetic computer driver locally.".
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
    Context = #{ref => make_ref(), deadline => erlang:monotonic_time(millisecond) + 1000},
    Call = #{id => <<"local-call">>, name => <<"cursor_position">>, input => #{}},
    {ok, [#{type := text, text := Position = <<"X=12,Y=34">>}]} =
        anthropic_beta_toolset:execute(Computer, Call, Context),
    io:format("Synthetic cursor position: ~ts~n", [Position]),
    ok = anthropic_beta_toolset:close(Computer).

-doc "Acquire a resource on first dispatch and close the owned tool after dispatch.".
-spec run_factory() -> ok.
run_factory() ->
    {ok, Tool} = anthropic_tool:factory(#{name => <<"status">>, input_schema => #{}}, #{
        acquire => fun(_) -> {ok, atomics:new(1, [])} end,
        execute => fun(Counter, _, _) ->
            {ok, integer_to_binary(atomics:add_get(Counter, 1, 1))}
        end,
        release => fun(_, _) -> ok end
    }),
    {ok, Registry} = anthropic_tool:registry([Tool]),
    Context = #{ref => make_ref(), deadline => erlang:monotonic_time(millisecond) + 1000},
    {ok, #{content := Count = <<"1">>}} = anthropic_tool:result(
        Registry, #{id => <<"local">>, name => <<"status">>, input => #{}}, Context
    ),
    io:format("Resource-backed counter: ~ts~n", [Count]),
    ok = anthropic_tool:close(Tool).
