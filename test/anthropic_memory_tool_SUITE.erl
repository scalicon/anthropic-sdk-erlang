%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_memory_tool_SUITE).

-moduledoc "Verify beta memory command dispatch through the shared runner tool protocol.".

-export([all/0, command_dispatch/1, local_filesystem/1, cancel_active_command/1, default_root/1]).

-doc "Run the memory tool projection and handler boundary test.".
-spec all() -> [command_dispatch | local_filesystem | cancel_active_command | default_root, ...].
all() -> [command_dispatch, local_filesystem, cancel_active_command, default_root].

-doc "Open the opted-in default below the CT workspace and preserve an existing memory on reopen.".
-spec default_root(list()) -> ok.
default_root(Config) ->
    {ok, Previous} = file:get_cwd(),
    Directory = filename:join(proplists:get_value(priv_dir, Config), "default-memory"),
    ok = file:make_dir(Directory),
    ok = file:set_cwd(Directory),
    try
        Invalid = json:decode(<<"0">>),
        {error, invalid_memory_store} = anthropic_local_memory:open(#{max_file_bytes => Invalid}),
        {error, enoent} = file:read_link_info("memory"),
        {ok, _} = anthropic_local_memory:open(#{}),
        ok = file:write_file("memory/memories/note", <<"existing">>),
        {ok, Reopened} = anthropic_local_memory:open(#{}),
        {ok, Registry} = anthropic_tool:registry([anthropic_local_memory:tool(Reopened)]),
        {ok, #{
            content :=
                <<"Here's the content of /memories/note with line numbers:\n     1\texisting">>
        }} = anthropic_tool:result(
            Registry,
            memory_call(#{<<"command">> => <<"view">>, <<"path">> => <<"/memories/note">>}),
            #{ref => make_ref(), deadline => infinity}
        ),
        ok
    after
        ok = file:set_cwd(Previous)
    end.

-doc "Cancel an active memory command at its callback boundary and reuse the same tool on a later operation.".
-spec cancel_active_command(list()) -> ok.
cancel_active_command(_) ->
    Parent = self(),
    Ref = make_ref(),
    Block = fun
        (#{path := <<"/memories/blocked">>}, _) ->
            Parent ! {entered, self()},
            receive
                publish ->
                    Parent ! unexpected_effect,
                    {ok, <<"unexpected">>}
            end;
        (_, _) ->
            {ok, <<"later">>}
    end,
    {ok, Tool} = anthropic_memory_tool:new(
        #{
            view => Block,
            create => Block,
            str_replace => Block,
            insert => Block,
            delete => Block,
            rename => Block
        },
        #{}
    ),
    {ok, Registry} = anthropic_tool:registry([Tool]),
    Input = #{<<"command">> => <<"view">>, <<"path">> => <<"/memories/blocked">>},
    {Caller, Watch} = spawn_monitor(fun() ->
        Parent !
            {outcome,
                anthropic_tool:result(
                    Registry, memory_call(Input), #{ref => Ref, deadline => infinity}
                )}
    end),
    Callback =
        receive
            {entered, Entered} -> Entered
        after 5000 -> ct:fail(memory_callback_not_entered)
        end,
    Monitor = monitor(process, Callback),
    Caller ! {anthropic_cancel, Ref},
    receive
        {outcome, {error, #{reason := cancelled, cleanup := confirmed}}} -> ok;
        {outcome, Other} -> ct:fail({unexpected_memory_outcome, Other})
    after 5000 -> ct:fail(missing_cancellation_outcome)
    end,
    receive
        {'DOWN', Monitor, process, Callback, killed} -> ok
    after 5000 -> ct:fail(memory_callback_survived)
    end,
    receive
        {'DOWN', Watch, process, Caller, normal} -> ok
    after 5000 -> ct:fail(memory_caller_survived)
    end,
    Callback ! publish,
    {ok, #{content := <<"later">>}} = anthropic_tool:result(
        Registry,
        memory_call(Input#{<<"path">> := <<"/memories/other">>}),
        #{ref => make_ref(), deadline => infinity}
    ),
    receive
        unexpected_effect -> ct:fail(late_memory_callback)
    after 0 -> ok
    end.

-doc "Exercise guarded local create, edit, rename, view, delete and symlink refusal against a private fixture root.".
-spec local_filesystem(list()) -> ok.
local_filesystem(Config) ->
    Priv = unicode:characters_to_binary(proplists:get_value(priv_dir, Config)),
    Base = filename:join(Priv, <<"memory-store-fixture">>),
    ok = file:make_dir(Base),
    Outside = filename:join(Base, <<"outside.txt">>),
    ok = file:write_file(Outside, <<"outside">>),
    Existing = filename:join(Base, <<"memories">>),
    ok = file:make_dir(Existing),
    ok = file:write_file(filename:join(Existing, <<"preexisting">>), <<"preserved">>),
    {ok, Store} = anthropic_local_memory:open(Base, #{max_file_bytes => 32}),
    {ok, Registry} = anthropic_tool:registry([anthropic_local_memory:tool(Store)]),
    Context = #{ref => make_ref(), deadline => infinity},
    Call = fun(Input) -> anthropic_tool:result(Registry, memory_call(Input), Context) end,
    {ok, #{
        content :=
            <<"Here's the content of /memories/preexisting with line numbers:\n     1\tpreserved">>
    }} =
        Call(#{<<"command">> => <<"view">>, <<"path">> => <<"/memories/preexisting">>}),
    Root = filename:join(Base, <<"memories">>),
    Path = <<"/memories/sub/a">>,
    Create = #{
        <<"command">> => <<"create">>, <<"path">> => Path, <<"file_text">> => <<"one\ntwo\n">>
    },
    {ok, #{content := <<"File created successfully at: /memories/sub/a">>}} = Call(Create),
    {ok, #{is_error := true, content := <<"File /memories/sub/a already exists">>}} = Call(Create),
    {ok, #{is_error := true, content := <<"File /memories/sub already exists">>}} =
        Call(Create#{<<"path">> := <<"/memories/sub">>}),
    {ok, ["a"]} = file:list_dir(filename:join(Root, <<"sub">>)),
    {ok, #{is_error := true}} = Call(Create#{<<"path">> := <<"/memories/../outside.txt">>}),
    {ok, #{is_error := true}} = Call(Create#{
        <<"path">> := <<"/memories/large">>, <<"file_text">> := binary:copy(<<"x">>, 33)
    }),
    {ok, #{content := View}} = Call(#{
        <<"command">> => <<"view">>,
        <<"path">> => Path,
        <<"view_range">> => [2, 2]
    }),
    {_, _} = binary:match(View, <<"     2\ttwo">>),
    {ok, #{content := <<"The file /memories/sub/a has been edited.">>}} = Call(#{
        <<"command">> => <<"insert">>,
        <<"path">> => Path,
        <<"insert_line">> => 0,
        <<"insert_text">> => <<"zero\n">>
    }),
    {ok, #{content := Edit}} = Call(#{
        <<"command">> => <<"str_replace">>,
        <<"path">> => Path,
        <<"old_str">> => <<"two">>,
        <<"new_str">> => <<"second">>
    }),
    {_, _} = binary:match(Edit, <<"     3\tsecond">>),
    {ok, #{
        is_error := true,
        content :=
            <<"No replacement was performed, old_str `missing` did not appear verbatim in /memories/sub/a.">>
    }} =
        Call(#{
            <<"command">> => <<"str_replace">>,
            <<"path">> => Path,
            <<"old_str">> => <<"missing">>,
            <<"new_str">> => <<"unused">>
        }),
    {ok, #{
        is_error := true,
        content :=
            <<"Invalid `insert_line` parameter: 4. It should be within the range [0, 3].">>
    }} =
        Call(#{
            <<"command">> => <<"insert">>,
            <<"path">> => Path,
            <<"insert_line">> => 4,
            <<"insert_text">> => <<"unused">>
        }),
    {ok, #{content := <<"Successfully renamed /memories/sub/a to /memories/sub/b">>}} = Call(#{
        <<"command">> => <<"rename">>,
        <<"old_path">> => Path,
        <<"new_path">> => <<"/memories/sub/b">>
    }),
    {ok, <<"zero\none\nsecond\n">>} = file:read_file(filename:join(Root, <<"sub/b">>)),
    ErrorPath = <<"/memories/errors">>,
    {ok, #{content := <<"File created successfully at: /memories/errors">>}} = Call(Create#{
        <<"path">> := ErrorPath, <<"file_text">> := <<"one\none\n">>
    }),
    {ok, #{
        is_error := true,
        content :=
            <<"No replacement was performed. Multiple occurrences of old_str `one` in lines: 1, 2. Please ensure it is unique">>
    }} =
        Call(#{
            <<"command">> => <<"str_replace">>,
            <<"path">> => ErrorPath,
            <<"old_str">> => <<"one">>,
            <<"new_str">> => <<"other">>
        }),
    {ok, <<"one\none\n">>} = file:read_file(filename:join(Root, <<"errors">>)),
    Link = filename:join(Root, <<"link">>),
    ok = file:make_symlink(Outside, Link),
    {ok, #{is_error := true}} = Call(#{
        <<"command">> => <<"view">>, <<"path">> => <<"/memories/link">>
    }),
    {ok, <<"outside">>} = file:read_file(Outside),
    ok = file:delete(Link),
    {ok, #{content := <<"Successfully deleted /memories/sub">>}} = Call(#{
        <<"command">> => <<"delete">>, <<"path">> => <<"/memories/sub">>
    }),
    {error, enoent} = file:read_link_info(filename:join(Root, <<"sub">>)),
    ok = check_local_refusals(Call, Root),
    ok = check_memory_lines(Call, Root),
    ok = check_memory_directory(Call, Root, Outside),
    ok = check_create_budget(Registry, Root),
    ok = check_special_node(Call, Root),
    {ok, <<"All memory cleared">>} = anthropic_local_memory:clear(Store, Context),
    {ok, <<"All memory cleared">>} = anthropic_local_memory:clear(Store, Context),
    {ok, []} = file:list_dir(Root),
    ok.

-doc "A FIFO is excluded from the tree and rejected as a direct view target without opening it.".
-spec check_special_node(
    fun((#{binary() => json:decode_value()}) -> anthropic_tool:result()), binary()
) -> ok.
check_special_node(Call, Root) ->
    Fifo = filename:join(Root, <<"fixture-fifo">>),
    Executable = os:find_executable("mkfifo"),
    Port = open_port({spawn_executable, Executable}, [{args, [Fifo]}, exit_status]),
    receive
        {Port, {exit_status, 0}} -> ok;
        {Port, {exit_status, Status}} -> ct:fail({mkfifo_failed, Status})
    after 2000 ->
        port_close(Port),
        ct:fail(mkfifo_timeout)
    end,
    try
        View = #{<<"command">> => <<"view">>},
        {ok, #{content := Listing}} = Call(View#{<<"path">> => <<"/memories">>}),
        nomatch = binary:match(Listing, <<"fixture-fifo">>),
        {ok, #{is_error := true, content := <<"Memory operation failed: unsupported_file_type">>}} =
            Call(View#{<<"path">> => <<"/memories/fixture-fifo">>}),
        ok
    after
        ok = file:delete(Fifo)
    end.

-doc "Refuse an expired or cancelled nested create before its first parent directory is made.".
-spec check_create_budget(anthropic_tool:registry(), binary()) -> ok.
check_create_budget(Registry, Root) ->
    Input = #{
        <<"command">> => <<"create">>,
        <<"path">> => <<"/memories/cancelled/leaf">>,
        <<"file_text">> => <<"never written">>
    },
    {error, #{reason := deadline, cleanup := confirmed}} = anthropic_tool:result(
        Registry, memory_call(Input), #{
            ref => make_ref(), deadline => erlang:monotonic_time(millisecond)
        }
    ),
    Ref = make_ref(),
    self() ! {anthropic_cancel, Ref},
    {error, #{reason := cancelled, cleanup := confirmed}} = anthropic_tool:result(
        Registry, memory_call(Input), #{ref => Ref, deadline => infinity}
    ),
    {error, enoent} = file:read_link_info(filename:join(Root, <<"cancelled">>)),
    ok.

-doc "Preserve CRLF bytes and compare exact rendering and range boundaries after an empty EOF insert.".
-spec check_memory_lines(
    fun((#{binary() => json:decode_value()}) -> anthropic_tool:result()), binary()
) -> ok.
check_memory_lines(Call, Root) ->
    Path = <<"/memories/crlf">>,
    File = filename:join(Root, <<"crlf">>),
    ok = file:write_file(File, <<"first\r\nsecond\r\n">>),
    {ok, #{content := <<"The file /memories/crlf has been edited.">>}} = Call(#{
        <<"command">> => <<"insert">>,
        <<"path">> => Path,
        <<"insert_line">> => 2,
        <<"insert_text">> => <<>>
    }),
    {ok, <<"first\r\nsecond\r\n">>} = file:read_file(File),
    View = #{<<"command">> => <<"view">>, <<"path">> => Path},
    Header = <<"Here's the content of /memories/crlf with line numbers:\n">>,
    Expected = <<Header/binary, "     2\tsecond\r">>,
    {ok, #{content := Expected}} = Call(View#{<<"view_range">> => [2, 2]}),
    {ok, #{content := Header}} = Call(View#{<<"view_range">> => [100, -1]}),
    ok.

-doc "Check ordered visible paths and remove a nested link without touching its outside target.".
-spec check_memory_directory(
    fun((#{binary() => json:decode_value()}) -> anthropic_tool:result()), binary(), binary()
) -> ok.
check_memory_directory(Call, Root, Outside) ->
    Dir = filename:join(Root, <<"directory">>),
    Nested = filename:join(Dir, <<"sub">>),
    ok = filelib:ensure_dir(filename:join(Nested, <<"deep/ignored">>)),
    ok = file:write_file(filename:join(Nested, <<"deep/ignored">>), <<"ignore">>),
    ok = file:write_file(filename:join(Dir, <<"a">>), <<"abc">>),
    ok = file:write_file(filename:join(Dir, <<".hidden">>), <<"hidden">>),
    ok = file:make_symlink(Outside, filename:join(Nested, <<"legacy-link">>)),
    Path = <<"/memories/directory">>,
    {ok, #{content := Listing}} =
        Call(#{<<"command">> => <<"view">>, <<"path">> => Path}),
    [
        _Header,
        Path,
        <<"/memories/directory/a">>,
        <<"/memories/directory/sub/">>,
        <<"/memories/directory/sub/deep/">>
    ] =
        [
            lists:last(binary:split(Line, <<"\t">>))
         || Line <- binary:split(Listing, <<"\n">>, [global])
        ],
    {ok, #{content := <<"Successfully deleted /memories/directory">>}} =
        Call(#{<<"command">> => <<"delete">>, <<"path">> => Path}),
    {error, enoent} = file:read_link_info(Dir),
    {ok, <<"outside">>} = file:read_file(Outside),
    ok.

-doc "Preserve the source, destination and store root on each distinct rename or delete refusal.".
-spec check_local_refusals(
    fun((#{binary() => json:decode_value()}) -> anthropic_tool:result()), binary()
) -> ok.
check_local_refusals(Call, Root) ->
    Rename = #{<<"command">> => <<"rename">>, <<"old_path">> => <<"/memories/errors">>},
    Delete = #{<<"command">> => <<"delete">>, <<"path">> => <<"/memories">>},
    Cases = [
        {
            Rename#{<<"new_path">> => <<"/memories/errors">>},
            <<"The destination /memories/errors already exists">>
        },
        {
            Rename#{
                <<"old_path">> := <<"/memories">>,
                <<"new_path">> => <<"/memories/no-parent/target">>
            },
            <<"Cannot rename the /memories directory itself">>
        },
        {
            Rename#{
                <<"old_path">> := <<"/memories/absent">>, <<"new_path">> => <<"/memories/target">>
            },
            <<"The path /memories/absent does not exist">>
        },
        {Delete, <<"Cannot delete the /memories directory itself">>},
        {
            Delete#{<<"path">> := <<"/memories/sub/missing">>},
            <<"The path /memories/sub/missing does not exist">>
        }
    ],
    lists:foreach(
        fun({Input, Text}) -> {ok, #{is_error := true, content := Text}} = Call(Input) end,
        Cases
    ),
    {ok, <<"one\none\n">>} = file:read_file(filename:join(Root, <<"errors">>)),
    {error, enoent} = file:read_link_info(filename:join(Root, <<"no-parent">>)),
    ok.

-doc "Dispatch all six commands with the actual call ID and typed input, including null and zero.".
-spec command_dispatch(list()) -> ok.
command_dispatch(_) ->
    Owner = self(),
    Ref = make_ref(),
    Context = #{ref => Ref, deadline => infinity},
    Handler = fun(Command, #{ref := Current}) ->
        Owner ! {command, Current, Command},
        {ok, <<"completed">>}
    end,
    Handlers = #{
        view => Handler,
        create => Handler,
        str_replace => Handler,
        insert => Handler,
        delete => Handler,
        rename => Handler
    },
    Cache = #{<<"type">> => <<"ephemeral">>, <<"ttl">> => <<"5m">>},
    {ok, Uncached} = anthropic_memory_tool:new(Handlers, #{cache_control => null}),
    #{name := <<"memory">>, type := <<"memory_20250818">>} =
        UncachedWire = anthropic_tool:wire(Uncached),
    false = maps:is_key(cache_control, UncachedWire),
    {ok, Tool} = anthropic_memory_tool:new(Handlers, #{cache_control => Cache}),
    #{name := <<"memory">>, type := <<"memory_20250818">>, cache_control := Cache} =
        anthropic_tool:wire(Tool),
    {ok, Registry} = anthropic_tool:registry([Tool]),
    Path = <<"/memories/a">>,
    Cases = [
        {#{<<"command">> => <<"view">>, <<"path">> => Path, <<"view_range">> => null}, #{
            command => view, path => Path, view_range => null
        }},
        {#{<<"command">> => <<"create">>, <<"path">> => Path, <<"file_text">> => <<"abc">>}, #{
            command => create, path => Path, file_text => <<"abc">>
        }},
        {
            #{
                <<"command">> => <<"str_replace">>,
                <<"path">> => Path,
                <<"old_str">> => <<"a">>,
                <<"new_str">> => <<"b">>
            },
            #{command => str_replace, path => Path, old_str => <<"a">>, new_str => <<"b">>}
        },
        {
            #{
                <<"command">> => <<"insert">>,
                <<"path">> => Path,
                <<"insert_line">> => 0,
                <<"insert_text">> => <<"line">>
            },
            #{command => insert, path => Path, insert_line => 0, insert_text => <<"line">>}
        },
        {#{<<"command">> => <<"delete">>, <<"path">> => Path}, #{command => delete, path => Path}},
        {
            #{
                <<"command">> => <<"rename">>,
                <<"old_path">> => Path,
                <<"new_path">> => <<"/memories/b">>
            },
            #{command => rename, old_path => Path, new_path => <<"/memories/b">>}
        }
    ],
    lists:foreach(
        fun({Input, Expected}) ->
            {ok, #{type := tool_result, tool_use_id := <<"work">>, content := <<"completed">>}} =
                anthropic_tool:result(Registry, memory_call(Input), Context),
            receive
                {command, Ref, Expected} -> ok
            after 1000 -> error({missing_command, Expected})
            end
        end,
        Cases
    ),
    Invalid = [
        #{<<"command">> => <<"rename">>, <<"old_path">> => Path},
        #{<<"path">> => Path},
        #{<<"command">> => <<"unknown">>, <<"path">> => Path},
        #{<<"command">> => 1, <<"path">> => Path}
    ],
    lists:foreach(
        fun(Input) ->
            {ok, #{
                tool_use_id := <<"work">>, is_error := true, content := <<"Invalid memory command">>
            }} =
                anthropic_tool:result(Registry, memory_call(Input), Context)
        end,
        Invalid
    ),
    receive
        {command, Ref, Unexpected} -> error({unexpected_command, Unexpected})
    after 0 -> ok
    end,
    {error, clear_not_supported} = anthropic_memory_tool:clear(Handlers, Context),
    {ok, <<"cleared">>} = anthropic_memory_tool:clear(
        Handlers#{clear => fun(#{ref := Current}) when Current =:= Ref -> {ok, <<"cleared">>} end},
        Context
    ),
    ok.

-doc "Build the Messages memory call used by the generic local tool runner.".
-spec memory_call(#{binary() => json:decode_value()}) -> anthropic_tool:call().
memory_call(Input) ->
    #{id => <<"work">>, name => <<"memory">>, input => Input}.
