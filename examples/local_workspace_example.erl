%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(local_workspace_example).

-moduledoc "Run a small local workspace workflow with an application-owned directory and no API calls.".

-export([run/1]).

-doc "Use a private child of Parent for a write, read and relative glob, then remove that child.".
-spec run(binary()) -> ok.
run(Parent) ->
    Name =
        <<"workspace-example-",
            (binary:encode_hex(crypto:strong_rand_bytes(8), lowercase))/binary>>,
    Root = filename:join(Parent, Name),
    ok = file:make_dir(Root),
    try
        {ok, Workspace} = anthropic_agent_toolset:new(#{root => Root}, #{max_file_bytes => 1024}),
        {ok, Registry} = anthropic_tool:registry(anthropic_agent_toolset:tools(Workspace)),
        Context = #{ref => make_ref(), deadline => erlang:monotonic_time(millisecond) + 1000},
        Input = #{<<"file_path">> => <<"notes.txt">>},
        {ok, #{content := <<"wrote 8 bytes to notes.txt">>}} =
            anthropic_tool:result(
                Registry,
                #{
                    name => <<"write">>,
                    id => <<"write-1">>,
                    input => Input#{<<"content">> => <<"one\ntwo\n">>}
                },
                Context
            ),
        {ok, #{content := <<"two">>}} =
            anthropic_tool:result(
                Registry,
                #{
                    name => <<"read">>,
                    id => <<"read-1">>,
                    input => Input#{<<"view_range">> => [2, 2]}
                },
                Context
            ),
        Expected = filename:join(filename:absname(Root), <<"notes.txt">>),
        {ok, #{content := Expected}} = anthropic_tool:result(
            Registry,
            #{name => <<"glob">>, id => <<"glob-1">>, input => #{<<"pattern">> => <<"./*.txt">>}},
            Context
        ),
        ok
    after
        ok = file:del_dir_r(Root)
    end.
