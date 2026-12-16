%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_agent_toolset_SUITE).

-include_lib("kernel/include/file.hrl").

-moduledoc "Exercise the native runnable workspace tools with an application-owned fixture directory.".

-export([
    all/0,
    workspace_text/1,
    bounded_range/1,
    bounded_media/1,
    workspace_search/1,
    read_only_mount/1,
    search_result_limit/1
]).

-doc "List the wire-independent workspace tool regressions.".
-spec all() ->
    [
        workspace_text
        | bounded_range
        | bounded_media
        | workspace_search
        | read_only_mount
        | search_result_limit,
        ...
    ].
all() ->
    [
        workspace_text,
        bounded_range,
        bounded_media,
        workspace_search,
        read_only_mount,
        search_result_limit
    ].

-doc "Allow reads from an attached read-only directory and reject mutation before creating parent paths.".
-spec read_only_mount(list()) -> ok.
read_only_mount(Config) ->
    Root = root(Config, <<"mount-policy">>),
    ReadOnly = filename:join(Root, <<"mounted">>),
    ok = file:make_dir(ReadOnly),
    Note = filename:join(ReadOnly, <<"note">>),
    ok = file:write_file(Note, <<"initial">>),
    {ok, Workspace} = anthropic_agent_toolset:new(
        #{root => Root, read_only_roots => [ReadOnly]}, #{}
    ),
    {ok, Registry} = anthropic_tool:registry(anthropic_agent_toolset:tools(Workspace)),
    Context = #{ref => make_ref(), deadline => infinity},
    {ok, #{content := <<"initial">>}} = call(
        Registry, <<"read">>, #{<<"file_path">> => Note}, Context
    ),
    {ok, #{is_error := true, content := <<"edit: read_only_workspace">>}} = call(
        Registry,
        <<"edit">>,
        #{
            <<"file_path">> => Note,
            <<"old_string">> => <<"initial">>,
            <<"new_string">> => <<"replacement">>
        },
        Context
    ),
    {ok, #{is_error := true, content := <<"write: read_only_workspace">>}} = call(
        Registry,
        <<"write">>,
        #{<<"file_path">> => <<"MOUNTED/no-parent/file">>, <<"content">> => <<"forbidden">>},
        Context
    ),
    {ok, <<"initial">>} = file:read_file(Note),
    {error, enoent} = file:read_link_info(filename:join(ReadOnly, <<"no-parent">>)),
    {error, enoent} = file:read_link_info(filename:join(Root, <<"MOUNTED/no-parent">>)),
    ok.

-doc "Run write, read and edit through tool dispatch and confirm disallowed writes leave the workspace unchanged.".
-spec workspace_text(list()) -> ok.
workspace_text(Config) ->
    Root = root(Config, <<"text">>),
    Work = filename:join(Root, <<"work">>),
    ok = file:make_dir(Work),
    {ok, Workspace} = anthropic_agent_toolset:new(#{root => Root, workdir => <<"work">>}, #{
        max_file_bytes => 32
    }),
    {ok, Registry} = anthropic_tool:registry(anthropic_agent_toolset:tools(Workspace)),
    Context = #{ref => make_ref(), deadline => infinity},
    Invoke = fun(Name, Params) -> call(Registry, Name, Params, Context) end,
    ok = preserve_workspace_modes(Work, Invoke),
    Text = <<"naïve\r\nnaïve\n"/utf8>>,
    File = #{<<"file_path">> => <<"nested/file.txt">>},
    {ok, #{content := <<"wrote 13 bytes to nested/file.txt">>}} =
        Invoke(<<"write">>, File#{<<"content">> => Text}),
    {ok, #{content := Text}} = Invoke(<<"read">>, File),
    {ok, #{content := Text}} = Invoke(<<"read">>, File#{<<"view_range">> => null}),
    {ok, #{content := Text}} = Invoke(<<"read">>, File#{<<"view_range">> => []}),
    {ok, #{is_error := true, content := <<"read: view_range must be [start_line, end_line]">>}} =
        Invoke(<<"read">>, File#{<<"view_range">> => [1]}),
    {ok, #{content := <<"naïve\r"/utf8>>}} = Invoke(<<"read">>, File#{<<"view_range">> => [1, 1]}),
    Change = File#{<<"old_string">> => <<"naïve"/utf8>>, <<"new_string">> => <<"new">>},
    {ok, #{
        is_error := true,
        content := <<"edit: old_string appears 2 times in nested/file.txt (must be unique)">>
    }} =
        Invoke(<<"edit">>, Change#{<<"replace_all">> => null}),
    {ok, #{content := Text}} = Invoke(<<"read">>, File),
    {ok, #{content := <<"edited nested/file.txt (2 replacement(s))">>}} =
        Invoke(<<"edit">>, Change#{<<"replace_all">> => true}),
    {ok, <<"new\r\nnew\n">>} = file:read_file(filename:join(Work, <<"nested/file.txt">>)),
    {ok, #{
        is_error := true, content := <<"edit: old_string not found in nested/file.txt">>
    }} = Invoke(<<"edit">>, Change),
    {ok, #{is_error := true, content := <<"edit: file_limit">>}} =
        Invoke(<<"edit">>, Change#{
            <<"old_string">> => <<"new">>,
            <<"new_string">> => binary:copy(<<"x">>, 33),
            <<"replace_all">> => true
        }),
    {ok, <<"new\r\nnew\n">>} = file:read_file(filename:join(Work, <<"nested/file.txt">>)),
    ok = file:write_file(filename:join(Work, <<"invalid.txt">>), <<16#ff>>),
    {ok, #{is_error := true, content := <<"read: invalid_utf8">>}} =
        Invoke(<<"read">>, #{<<"file_path">> => <<"invalid.txt">>}),
    {ok, #{content := <<"new\r\nnew\n">>}} =
        Invoke(<<"read">>, #{<<"file_path">> => filename:join(Work, <<"nested/file.txt">>)}),
    {ok, #{is_error := true}} =
        Invoke(<<"write">>, #{<<"file_path">> => <<"../escaped">>, <<"content">> => <<"no">>}),
    {error, enoent} = file:read_link_info(filename:join(Root, <<"escaped">>)),
    {ok, #{is_error := true}} = Invoke(<<"write">>, #{
        <<"file_path">> => <<"absent/large.txt">>, <<"content">> => binary:copy(<<"x">>, 33)
    }),
    {error, enoent} = file:read_link_info(filename:join(Work, <<"absent">>)),
    Expired = Context#{deadline := erlang:monotonic_time(millisecond) - 1},
    {error, #{reason := deadline, cleanup := confirmed}} = call(
        Registry,
        <<"write">>,
        #{<<"file_path">> => <<"uncreated/file">>, <<"content">> => <<"new">>},
        Expired
    ),
    {error, enoent} = file:read_link_info(filename:join(Work, <<"uncreated">>)),
    {ok, <<"new\r\nnew\n">>} = file:read_file(filename:join(Work, <<"nested/file.txt">>)),
    ok = file:make_symlink(filename:join(Work, <<"nested">>), filename:join(Work, <<"alias">>)),
    {ok, #{content := <<"new\r\nnew\n">>}} =
        Invoke(<<"read">>, #{<<"file_path">> => <<"alias/file.txt">>}),
    External = filename:join(Root, <<"additional">>),
    ok = file:make_dir(External),
    ExternalFile = filename:join(External, <<"note.txt">>),
    ok = file:write_file(ExternalFile, <<"outside">>),
    ok = file:make_symlink(External, filename:join(Work, <<"outside">>)),
    ExternalInput = #{<<"file_path">> => <<"outside/note.txt">>},
    {ok, #{is_error := true}} = Invoke(<<"read">>, ExternalInput),
    {ok, Expanded} = anthropic_agent_toolset:new(#{root => Work, allowed_roots => [External]}, #{}),
    {ok, ExpandedRegistry} = anthropic_tool:registry(anthropic_agent_toolset:tools(Expanded)),
    {ok, #{content := <<"outside">>}} = call(ExpandedRegistry, <<"read">>, ExternalInput, Context),
    {ok, #{content := <<"wrote ", _/binary>>}} = call(
        ExpandedRegistry, <<"write">>, ExternalInput#{<<"content">> => <<"updated">>}, Context
    ),
    {ok, <<"updated">>} = file:read_file(ExternalFile),
    {error, invalid_workspace} = anthropic_agent_toolset:new(
        #{root => Work, read_only_roots => [Root]}, #{}
    ),
    ok.

-doc "Verify edit and write preserve ordinary and executable modes through the public dispatcher.".
-spec preserve_workspace_modes(binary(), fun((binary(), #{binary() => binary()}) -> term())) -> ok.
preserve_workspace_modes(Work, Invoke) ->
    lists:foreach(
        fun({Name, Mode}) ->
            Path = filename:join(Work, Name),
            ok = file:write_file(Path, <<"before">>),
            ok = file:change_mode(Path, Mode),
            Params = #{<<"file_path">> => Name},
            {ok, #{content := <<"edited ", _/binary>>}} = Invoke(<<"edit">>, Params#{
                <<"old_string">> => <<"before">>, <<"new_string">> => <<"edited">>
            }),
            {ok, #file_info{mode = Edited}} = file:read_file_info(Path),
            Mode = Edited band 8#777,
            {ok, <<"edited">>} = file:read_file(Path),
            {ok, #{content := <<"wrote ", _/binary>>}} = Invoke(<<"write">>, Params#{
                <<"content">> => <<"written">>
            }),
            {ok, #file_info{mode = Written}} = file:read_file_info(Path),
            Mode = Written band 8#777,
            {ok, <<"written">>} = file:read_file(Path)
        end,
        [{<<"script.sh">>, 8#755}, {<<"ordinary.txt">>, 8#640}]
    ).

-doc "Match recursive globs and numbered grep results without following links or reading oversized lines.".
-spec workspace_search(list()) -> ok.
workspace_search(Config) ->
    Root = root(Config, <<"search">>),
    Nested = filename:join(Root, <<"nested">>),
    CheckedOut = filename:join(Root, <<".git">>),
    ok = file:make_dir(Nested),
    Leaf = filename:join(Nested, <<"leaf">>),
    ok = file:make_dir(Leaf),
    ok = file:make_dir(CheckedOut),
    FileA = filename:join(Root, <<"a1.txt">>),
    FileB = filename:join(Nested, <<"b2.txt">>),
    BinaryFile = filename:join(Nested, <<"binary.bin">>),
    Long = binary:copy(<<"x">>, 65536),
    ok = file:write_file(FileA, <<"hay\nmatch one\n">>),
    ok = file:write_file(FileB, <<Long/binary, " match skipped\nmatch two\n">>),
    ok = file:change_time(FileA, {{2026, 1, 1}, {0, 0, 0}}),
    ok = file:change_time(FileB, {{2026, 1, 2}, {0, 0, 0}}),
    ok = file:write_file(BinaryFile, <<0, "match binary\n">>),
    ok = file:write_file(filename:join(CheckedOut, <<"private.txt">>), <<"match ignored\n">>),
    ok = file:make_symlink(FileA, filename:join(Nested, <<"a9.txt">>)),
    {ok, Workspace} = anthropic_agent_toolset:new(#{root => Root}, #{}),
    {ok, Registry} = anthropic_tool:registry(anthropic_agent_toolset:tools(Workspace)),
    Context = #{ref => make_ref(), deadline => infinity},
    Call = fun(Name, Params) -> call(Registry, Name, Params, Context) end,
    {ok, #{content := Glob}} = Call(<<"glob">>, #{<<"pattern">> => <<"**/[ab]?.txt">>}),
    [FileB, FileA] = binary:split(Glob, <<"\n">>, [global]),
    {ok, #{content := FileA}} = Call(<<"glob">>, #{<<"pattern">> => <<"./*.txt">>}),
    {ok, #{content := Nested}} = Call(<<"glob">>, #{<<"pattern">> => <<"nested/">>}),
    {ok, #{content := NestedDirectories}} = Call(<<"glob">>, #{<<"pattern">> => <<"nested/**">>}),
    ExpectedNested = lists:sort([Nested, Leaf]),
    ExpectedNested = lists:sort(binary:split(NestedDirectories, <<"\n">>, [global])),
    {ok, #{content := Directories}} = Call(<<"glob">>, #{<<"pattern">> => <<"**">>}),
    ExpectedDirectories = lists:sort([Root, Nested, Leaf, CheckedOut]),
    ExpectedDirectories = lists:sort(binary:split(Directories, <<"\n">>, [global])),
    {ok, #{content := FileB}} = Call(<<"glob">>, #{
        <<"pattern">> => <<"[b]?.txt">>, <<"path">> => <<"nested">>
    }),
    {ok, #{is_error := true, content := <<"glob: invalid_pattern">>}} =
        Call(<<"glob">>, #{<<"pattern">> => <<"../*.txt">>}),
    {ok, #{content := Matches}} = Call(<<"grep">>, #{
        <<"pattern">> => <<"^match (one|two)$">>, <<"path">> => null
    }),
    ExpectedMatches = <<FileA/binary, ":2:match one\n", FileB/binary, ":2:match two">>,
    ExpectedMatches = Matches,
    {ok, #{content := <<"no matches">>}} =
        Call(<<"grep">>, #{<<"pattern">> => <<"match one">>, <<"path">> => <<"nested">>}),
    {ok, #{is_error := true, content := <<"grep: invalid_pattern">>}} =
        Call(<<"grep">>, #{<<"pattern">> => <<"(">>}),
    ok.

-doc "Keep complete matching lines, emit one truncation marker and respect an expired dispatch deadline.".
-spec search_result_limit(list()) -> ok.
search_result_limit(Config) ->
    Root = root(Config, <<"grep-limit">>),
    Text = binary:copy(<<"x">>, 1000),
    Data = binary:copy(<<"match ", Text/binary, "\n">>, 300),
    ok = file:write_file(filename:join(Root, <<"large.txt">>), Data),
    {ok, Workspace} = anthropic_agent_toolset:new(#{root => Root}, #{}),
    {ok, Registry} = anthropic_tool:registry(anthropic_agent_toolset:tools(Workspace)),
    Input = #{<<"pattern">> => <<"^match ">>},
    Context = #{ref => make_ref(), deadline => infinity},
    {ok, #{content := Output}} = call(Registry, <<"grep">>, Input, Context),
    Lines = binary:split(Output, <<"\n">>, [global]),
    <<"[output truncated at 102400 bytes]">> = lists:last(Lines),
    [_] = binary:matches(Output, <<"[output truncated at 102400 bytes]">>),
    true = length(Lines) > 2 andalso length(Lines) < 301,
    {error, #{reason := deadline, cleanup := confirmed}} = call(
        Registry, <<"grep">>, Input, Context#{deadline := erlang:monotonic_time(millisecond) - 1}
    ),
    ok.

-doc "Collect a UTF-8 range across the 64 KiB boundary, omitting the final delimiter and enforcing the selected limit.".
-spec bounded_range(list()) -> ok.
bounded_range(Config) ->
    Root = root(Config, <<"range">>),
    Name = <<"long.txt">>,
    Prefix = binary:copy(<<"x">>, 65534),
    ok = file:write_file(filename:join(Root, Name), <<Prefix/binary, "\né\r\nlast\n"/utf8>>),
    {ok, Workspace} = anthropic_agent_toolset:new(#{root => Root}, #{max_file_bytes => 9}),
    {ok, Registry} = anthropic_tool:registry(anthropic_agent_toolset:tools(Workspace)),
    Context = #{ref => make_ref(), deadline => infinity},
    File = #{<<"file_path">> => Name},
    {ok, #{is_error := true, content := <<"read: file_limit">>}} =
        call(Registry, <<"read">>, File, Context),
    {ok, #{content := <<"é\r\nlast"/utf8>>}} =
        call(Registry, <<"read">>, File#{<<"view_range">> => [2, 3]}, Context),
    {ok, #{content := <<"é\r\nlast\n"/utf8>>}} =
        call(Registry, <<"read">>, File#{<<"view_range">> => [2, -1]}, Context),
    {ok, #{
        is_error := true,
        content := <<
            "read: line 1 of long.txt alone exceeds 9-byte limit. "
            "The read tool cannot return part of a line, so view_range cannot narrow this further."
        >>
    }} =
        call(Registry, <<"read">>, File#{<<"view_range">> => [1, 1]}, Context),
    {ok, #{
        is_error := true,
        content := <<
            "read: view_range [1, 2] of long.txt exceeds 9-byte limit. "
            "Narrow the view_range to read a smaller portion."
        >>
    }} =
        call(Registry, <<"read">>, File#{<<"view_range">> => [1, 2]}, Context),
    ok.

-doc "Decode image and document signatures and enforce the encoded image and raw PDF byte budgets independently.".
-spec bounded_media(list()) -> ok.
bounded_media(Config) ->
    Root = root(Config, <<"media">>),
    Image = <<137, "PNG\r\n", 26, "\n">>,
    Pdf = <<"%PDF-1.7">>,
    ok = file:write_file(filename:join(Root, <<"image.png">>), Image),
    ok = file:write_file(filename:join(Root, <<"oversized.png">>), <<Image/binary, 0, 0>>),
    ok = file:write_file(filename:join(Root, <<"document.pdf">>), Pdf),
    ok = file:write_file(filename:join(Root, <<"misnamed.png">>), <<"text">>),
    ok = file:write_file(filename:join(Root, <<"partial.png">>), <<137, "PN">>),
    {ok, Workspace} = anthropic_agent_toolset:new(#{root => Root}, #{
        max_image_base64_bytes => 12, max_pdf_bytes => 8
    }),
    {ok, Registry} = anthropic_tool:registry(anthropic_agent_toolset:tools(Workspace)),
    Context = #{ref => make_ref(), deadline => infinity},
    Image64 = base64:encode(Image),
    Pdf64 = base64:encode(Pdf),
    {ok, #{
        content := [
            #{
                type := image,
                source := #{type := base64, media_type := <<"image/png">>, data := Image64}
            }
        ]
    }} = call(Registry, <<"read">>, #{<<"file_path">> => <<"image.png">>}, Context),
    {ok, #{
        content := [
            #{
                type := document,
                source := #{type := base64, media_type := <<"application/pdf">>, data := Pdf64}
            }
        ]
    }} = call(Registry, <<"read">>, #{<<"file_path">> => <<"document.pdf">>}, Context),
    {ok, #{is_error := true, content := <<"read: file_limit">>}} =
        call(Registry, <<"read">>, #{<<"file_path">> => <<"oversized.png">>}, Context),
    {ok, #{is_error := true, content := <<"read: invalid_utf8">>}} =
        call(Registry, <<"read">>, #{<<"file_path">> => <<"partial.png">>}, Context),
    {ok, #{is_error := true}} =
        call(
            Registry,
            <<"read">>,
            #{<<"file_path">> => <<"image.png">>, <<"view_range">> => [1, 2]},
            Context
        ),
    {ok, #{content := <<"text">>}} =
        call(Registry, <<"read">>, #{<<"file_path">> => <<"misnamed.png">>}, Context),
    ok.

-doc "Create an isolated workspace beneath the testcase's private directory.".
-spec root(list(), binary()) -> binary().
root(Config, Name) ->
    Priv = unicode:characters_to_binary(proplists:get_value(priv_dir, Config)),
    Root = filename:join(Priv, Name),
    ok = file:make_dir(Root),
    Root.

-doc "Exercise the same registered callback and result envelope the runners use.".
-spec call(
    anthropic_tool:registry(),
    binary(),
    #{binary() => json:decode_value()},
    anthropic_tool:context()
) ->
    anthropic_tool:result().
call(Registry, Name, Input, Context) ->
    anthropic_tool:result(Registry, #{id => <<"work">>, name => Name, input => Input}, Context).
