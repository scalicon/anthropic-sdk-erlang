%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(local_workspace).

-moduledoc """
Write, read and glob files in a private child directory, then remove that directory.

From the project root:

```text
$ rebar3 shell
1> {ok, _} = application:ensure_all_started(anthropic).
2> c("examples/sdk/local_workspace.erl").
3> local_workspace:run(<<".">>).
```

Copy the Erlang commands into the shell:

```erlang
{ok, _} = application:ensure_all_started(anthropic).
c("examples/sdk/local_workspace.erl").
local_workspace:run(<<".">>).
```

Output from one run

```erlang
Write: wrote 8 bytes to notes.txt
Read line 2: two
Glob ./*.txt: notes.txt
Removed the temporary workspace.
ok
```
""".

-export([run/1]).

-doc "Write, read and glob files in a private child directory, then remove that directory.".
-spec run(binary()) -> ok.
run(Parent) ->
    Name =
        <<"workspace-example-",
            (binary:encode_hex(crypto:strong_rand_bytes(8), lowercase))/binary>>,
    Root = filename:join(Parent, Name),
    ok = file:make_dir(Root),
    {ok, Workspace} = anthropic_agent_toolset:new(#{root => Root}, #{max_file_bytes => 1024}),
    {ok, Registry} = anthropic_tool:registry(anthropic_agent_toolset:tools(Workspace)),
    Context = #{ref => make_ref(), deadline => erlang:monotonic_time(millisecond) + 1000},
    Input = #{<<"file_path">> => <<"notes.txt">>},
    {ok, #{content := Write = <<"wrote 8 bytes to notes.txt">>}} =
        anthropic_tool:result(
            Registry,
            #{
                name => <<"write">>,
                id => <<"write-1">>,
                input => Input#{<<"content">> => <<"one\ntwo\n">>}
            },
            Context
        ),
    io:format("Write: ~ts~n", [Write]),
    {ok, #{content := SecondLine = <<"two">>}} =
        anthropic_tool:result(
            Registry,
            #{
                name => <<"read">>,
                id => <<"read-1">>,
                input => Input#{<<"view_range">> => [2, 2]}
            },
            Context
        ),
    io:format("Read line 2: ~ts~n", [SecondLine]),
    Expected = filename:join(filename:absname(Root), <<"notes.txt">>),
    {ok, #{content := Matched = Expected}} = anthropic_tool:result(
        Registry,
        #{name => <<"glob">>, id => <<"glob-1">>, input => #{<<"pattern">> => <<"./*.txt">>}},
        Context
    ),
    io:format("Glob ./*.txt: ~ts~n", [filename:basename(Matched)]),
    ok = anthropic_agent_toolset:close(Workspace),
    ok = file:del_dir_r(Root),
    io:format("Removed the temporary workspace.~n").
