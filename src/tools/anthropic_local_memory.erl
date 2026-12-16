%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_local_memory).

-moduledoc """
Local storage for the beta memory tool. Each store uses a trusted base
directory and its memories child. Paths are checked component by
component, and symlinks and special files are rejected. The caller controls
access to the directory outside the SDK.
""".

-include_lib("kernel/include/file.hrl").

-export([open/1, open/2, tool/1, clear/2]).
-export_type([store/0, options/0]).

-define(FILE_LIMIT, 1048576).
-define(MAX_LINES, 999999).

-type context() :: anthropic_tool:context().
-type options() :: #{max_file_bytes => 1..4294967295}.
-type settings() :: #{root := binary(), max_bytes := pos_integer()}.
-opaque store() :: #{tool := anthropic_tool:tool(), settings := settings()}.
-type fs_error() :: {error, file:posix() | invalid_memory_path | unsupported_file_type}.
-type execution() :: anthropic_tool:execution().

-doc "Open the default ./memory/memories store explicitly, creating missing directories without following links.".
-spec open(options()) -> {ok, store()} | {error, invalid_memory_store | file:posix()}.
open(Options) ->
    case max_bytes(Options) of
        {ok, Max} ->
            Base = filename:absname(<<"memory">>),
            case anthropic_file_store:directory(Base, create) of
                ok -> open_root(Base, Max);
                {error, unsupported_file_type} -> {error, invalid_memory_store};
                {error, _} = Error -> Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Open memory under an existing application-owned directory with an optional byte limit per file.".
-spec open(binary(), options()) -> {ok, store()} | {error, invalid_memory_store | file:posix()}.
open(Base, Options) when is_binary(Base), Base =/= <<>>, is_map(Options) ->
    case max_bytes(Options) of
        {ok, Max} -> open_root(filename:absname(Base), Max);
        {error, _} = Error -> Error
    end;
open(_, _) ->
    {error, invalid_memory_store}.

-doc "Validate the memory byte limit before performing any filesystem operation.".
-spec max_bytes(term()) -> {ok, pos_integer()} | {error, invalid_memory_store}.
max_bytes(Options) when is_map(Options) ->
    Max = maps:get(max_file_bytes, Options, ?FILE_LIMIT),
    case
        maps:keys(Options) -- [max_file_bytes] =:= [] andalso
            is_integer(Max) andalso Max >= 1 andalso Max =< 16#ffffffff
    of
        true -> {ok, Max};
        false -> {error, invalid_memory_store}
    end;
max_bytes(_) ->
    {error, invalid_memory_store}.

-doc "Expose the runnable tool while retaining the application-owned store.".
-spec tool(store()) -> anthropic_tool:tool().
tool(#{tool := Tool}) -> Tool.

-doc "Explicitly clear the store under the supplied operation deadline and cancellation reference.".
-spec clear(store(), context()) -> execution().
clear(#{settings := Settings}, Context) ->
    anthropic_memory_tool:clear(handlers(Settings), Context).

-doc "Validate the absolute base and create only the memories leaf when it is absent.".
-spec open_root(binary(), pos_integer()) ->
    {ok, store()} | {error, invalid_memory_store | file:posix()}.
open_root(Base, Max) ->
    case anthropic_file_store:root(Base) of
        {ok, CheckedBase} ->
            Root = filename:join(CheckedBase, <<"memories">>),
            case anthropic_file_store:directory(Root, create) of
                ok ->
                    Settings = #{root => Root, max_bytes => Max},
                    case anthropic_memory_tool:new(handlers(Settings), #{}) of
                        {ok, Tool} -> {ok, #{tool => Tool, settings => Settings}};
                        {error, _} -> {error, invalid_memory_store}
                    end;
                {error, unsupported_file_type} ->
                    {error, invalid_memory_store};
                {error, _} = Error ->
                    Error
            end;
        {error, _} ->
            {error, invalid_memory_store}
    end.

-doc "Use one handler dispatcher for synchronous and process-scoped memory commands.".
-spec handlers(settings()) -> anthropic_memory_tool:handlers().
handlers(Settings) ->
    Dispatch = fun(Command, Context) -> execute(Command, Settings, Context) end,
    #{
        view => Dispatch,
        create => Dispatch,
        str_replace => Dispatch,
        insert => Dispatch,
        delete => Dispatch,
        rename => Dispatch,
        clear => fun(Context) -> clear_root(Settings, Context) end
    }.

-doc "Check the operation budget before resolving paths or creating a parent directory.".
-spec execute(anthropic_memory_tool:command(), settings(), context()) -> execution().
execute(Command, Settings, Context) ->
    case check(Context) of
        ok -> execute_checked(Command, Settings, Context);
        {error, Reason} -> {error, Reason}
    end.

-doc "Validate command paths before requesting file I/O.".
-spec execute_checked(anthropic_memory_tool:command(), settings(), context()) -> execution().
execute_checked(#{command := rename, old_path := Old, new_path := New}, Settings, Context) ->
    rename(Old, New, Settings, Context);
execute_checked(#{path := Path} = Command, #{root := Root} = Settings, Context) ->
    case memory_path(Path, Root, maps:get(command, Command) =:= create) of
        {ok, Resolved} -> file_command(Command, Resolved, Settings, Context);
        {error, enoent} when map_get(command, Command) =:= delete -> missing_path(Path);
        {error, Reason} -> failed(Reason)
    end.

-doc "Resolve only /memories or its descendants through the common guarded file store.".
-spec memory_path(binary(), binary(), boolean()) -> {ok, binary()} | fs_error().
memory_path(<<"/memories">>, Root, _) ->
    anthropic_file_store:resolve(Root, [], #{parents => existing});
memory_path(<<"/memories/", Rest/binary>>, Root, MakeParent) ->
    Mode =
        case MakeParent of
            true -> create;
            false -> existing
        end,
    Parts = binary:split(Rest, <<"/">>, [global]),
    case anthropic_file_store:resolve(Root, Parts, #{parents => Mode}) of
        {error, invalid_path} -> {error, invalid_memory_path};
        Result -> Result
    end;
memory_path(_, _, _) ->
    {error, invalid_memory_path}.

-doc "Apply a validated file command, using bounded reads and guarded publication.".
-spec file_command(anthropic_memory_tool:command(), binary(), settings(), context()) -> execution().
file_command(#{command := view, path := Name} = Command, Path, Settings, _) ->
    case file:read_link_info(Path) of
        {ok, #file_info{type = directory, size = Size}} ->
            view_directory(Path, Name, Size);
        {ok, #file_info{type = regular}} ->
            case read_text(Path, Settings) of
                {ok, Bytes} -> view_lines(Name, Bytes, maps:get(view_range, Command, null));
                {error, Reason} -> failed(Reason)
            end;
        {ok, _} ->
            failed(unsupported_file_type);
        {error, Reason} ->
            failed(Reason)
    end;
file_command(#{command := create, path := Name, file_text := Bytes}, Path, Settings, Context) ->
    case
        publish(
            Bytes,
            Path,
            #{overwrite => false, success => <<"File created successfully at: ", Name/binary>>},
            Settings,
            Context
        )
    of
        {error, {tool_error, <<"Memory operation failed: eexist">>}} ->
            {error, {tool_error, <<"File ", Name/binary, " already exists">>}};
        Result ->
            Result
    end;
file_command(#{command := delete}, Path, #{root := Path}, _) ->
    {error, {tool_error, <<"Cannot delete the /memories directory itself">>}};
file_command(#{command := delete, path := Name}, Path, _, Context) ->
    case remove(Path, Context) of
        ok -> {ok, <<"Successfully deleted ", Name/binary>>};
        {error, enoent} -> missing_path(Name);
        {error, Reason} -> failed(Reason)
    end;
file_command(Command, Path, Settings, Context) ->
    case read_text(Path, Settings) of
        {ok, Bytes} ->
            case edit(Command, Bytes) of
                {ok, Updated, Acknowledgment} ->
                    publish(
                        Updated,
                        Path,
                        #{overwrite => true, success => Acknowledgment},
                        Settings,
                        Context
                    );
                {error, _} = Error ->
                    Error
            end;
        {error, Reason} ->
            failed(Reason)
    end.

-doc "Read bounded bytes from a regular file and reject incomplete or invalid UTF-8.".
-spec read_text(binary(), settings()) -> {ok, binary()} | {error, atom()}.
read_text(Path, #{max_bytes := Max}) ->
    case anthropic_file_store:read(Path, Max) of
        {ok, Bytes} ->
            case anthropic_file_store:utf8(Bytes) of
                true -> {ok, Bytes};
                false -> {error, invalid_utf8}
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Render a selected one-based inclusive line range with the provider's line-number width.".
-spec view_lines(binary(), binary(), [integer()] | null) -> execution().
view_lines(Name, Bytes, Range) ->
    Lines = binary:split(Bytes, <<"\n">>, [global]),
    Count = length(Lines),
    case Count =< ?MAX_LINES of
        true ->
            {First, Last} =
                case Range of
                    [Start, -1] ->
                        {max(1, Start), Count};
                    [Start, End] ->
                        {
                            max(1, Start),
                            if
                                End < 0 -> max(0, Count + End);
                                true -> End
                            end
                        };
                    _ ->
                        {1, Count}
                end,
            Selected = select_lines(Lines, First, Last),
            {ok,
                iolist_to_binary([
                    <<"Here's the content of ">>,
                    Name,
                    <<" with line numbers:\n">>,
                    numbered(Selected, First)
                ])};
        false ->
            failed(line_limit)
    end.

-doc "Select an inclusive range without raising for a range outside the file.".
-spec select_lines([binary()], pos_integer(), integer()) -> [binary()].
select_lines(Lines, First, Last) ->
    case First =< Last andalso First =< length(Lines) of
        true -> lists:sublist(Lines, First, Last - First + 1);
        false -> []
    end.

-doc "Prefix each line with a right-aligned number, preserving carriage returns within lines.".
-spec numbered([binary()], pos_integer()) -> iolist().
numbered(Lines, First) ->
    lists:join(<<"\n">>, [
        io_lib:format("~6B\t~s", [N, Line])
     || {Line, N} <- lists:zip(Lines, lists:seq(First, First + length(Lines) - 1))
    ]).

-doc "List visible regular files and directories at most two levels below the requested directory.".
-spec view_directory(binary(), binary(), non_neg_integer()) -> execution().
view_directory(Path, Name, Size) ->
    Header =
        <<"Here're the files and directories up to 2 levels deep in ", Name/binary,
            ", excluding hidden items:">>,
    Lines = [Header, [size_text(Size), <<$\t>>, Name] | directory_lines(Path, Name, 2)],
    {ok, iolist_to_binary(lists:join(<<"\n">>, Lines))}.

-doc "Enumerate visible subdirectories deterministically and ignore symlinks and special files.".
-spec directory_lines(binary(), binary(), non_neg_integer()) -> [iolist()].
directory_lines(_, _, 0) ->
    [];
directory_lines(Path, Name, Depth) ->
    case file:list_dir(Path) of
        {ok, Names} ->
            lists:flatmap(
                fun(Entry) ->
                    directory_item(Path, Name, unicode:characters_to_binary(Entry), Depth)
                end,
                lists:sort(Names)
            );
        {error, _} ->
            []
    end.

-doc "Render one directory entry without following symbolic links.".
-spec directory_item(
    binary(), binary(), binary() | {error | incomplete, binary(), term()}, pos_integer()
) -> [iolist()].
directory_item(_, _, <<$., _/binary>>, _) ->
    [];
directory_item(Path, Name, Entry, Depth) when is_binary(Entry) ->
    File = filename:join(Path, Entry),
    Label = <<Name/binary, "/", Entry/binary>>,
    case file:read_link_info(File) of
        {ok, #file_info{type = directory, size = Size}} ->
            [[size_text(Size), <<$\t>>, Label, <<"/">>] | directory_lines(File, Label, Depth - 1)];
        {ok, #file_info{type = regular, size = Size}} ->
            [[size_text(Size), <<$\t>>, Label]];
        _ ->
            []
    end;
directory_item(_, _, _, _) ->
    [].

-doc "Use the provider's B/K/M/G compact size format.".
-spec size_text(non_neg_integer()) -> iolist().
size_text(Size) when Size >= 1073741824 -> size_unit(Size, 1073741824, "G");
size_text(Size) when Size >= 1048576 -> size_unit(Size, 1048576, "M");
size_text(Size) when Size >= 1024 -> size_unit(Size, 1024, "K");
size_text(Size) -> io_lib:format("~BB", [Size]).

-doc "Include one decimal only when a file size is not a whole unit.".
-spec size_unit(non_neg_integer(), pos_integer(), string()) -> iolist().
size_unit(Size, Unit, Label) when Size rem Unit =:= 0 ->
    io_lib:format("~B~s", [Size div Unit, Label]);
size_unit(Size, Unit, Label) ->
    io_lib:format("~.1f~s", [Size / Unit, Label]).

-doc "Replace a unique exact occurrence or insert at the requested zero-based line boundary.".
-spec edit(anthropic_memory_tool:command(), binary()) ->
    {ok, binary(), binary()} | {error, {tool_error, binary()}}.
edit(#{command := str_replace, old_str := Old, new_str := New, path := Name}, Bytes) when
    Old =/= <<>>
->
    case binary:matches(Bytes, Old) of
        [{Offset, Size}] ->
            <<Prefix:Offset/binary, _:Size/binary, Suffix/binary>> = Bytes,
            Updated = <<Prefix/binary, New/binary, Suffix/binary>>,
            Position = length(binary:matches(Prefix, <<"\n">>)) + 1,
            First = max(1, Position - 2),
            Lines = binary:split(Updated, <<"\n">>, [global]),
            {ok, Updated,
                iolist_to_binary([
                    <<"The memory file has been edited. Here is the snippet showing the change (with line numbers):\n">>,
                    numbered(select_lines(Lines, First, Position + 2), First)
                ])};
        [] ->
            {error,
                {tool_error,
                    <<"No replacement was performed, old_str `", Old/binary,
                        "` did not appear verbatim in ", Name/binary, ".">>}};
        _ ->
            {error, {tool_error, repeated_text(Bytes, Old)}}
    end;
edit(#{command := insert, insert_line := Index, insert_text := Text, path := Name}, Bytes) ->
    Lines = split_lines(Bytes),
    case Index >= 0 andalso Index =< length(Lines) of
        true ->
            {Before, After} = lists:split(Index, Lines),
            Added = string:trim(Text, trailing, "\n"),
            Joined = iolist_to_binary(lists:join(<<"\n">>, Before ++ [Added | After])),
            Updated = ensure_final_newline(Joined),
            {ok, Updated, <<"The file ", Name/binary, " has been edited.">>};
        false ->
            {error,
                {tool_error,
                    iolist_to_binary(
                        io_lib:format(
                            "Invalid `insert_line` parameter: ~B. It should be within the range [0, ~B].",
                            [Index, length(Lines)]
                        )
                    )}}
    end;
edit(_, _) ->
    {error, {tool_error, <<"Invalid memory edit">>}}.

-doc "Describe repeated matches using one-based line numbers, including overlapping occurrences.".
-spec repeated_text(binary(), nonempty_binary()) -> binary().
repeated_text(Bytes, Old) ->
    Lines = match_lines(Bytes, Old, 1, []),
    iolist_to_binary([
        <<"No replacement was performed. Multiple occurrences of old_str `">>,
        Old,
        <<"` in lines: ">>,
        lists:join(<<", ">>, Lines),
        <<". Please ensure it is unique">>
    ]).

-doc "Walk overlapping matches once while maintaining the current newline count.".
-spec match_lines(binary(), binary(), pos_integer(), [binary()]) -> [binary()].
match_lines(Bytes, Old, Line, Acc) ->
    case binary:match(Bytes, Old) of
        {Offset, _} ->
            <<Before:Offset/binary, First, Rest/binary>> = Bytes,
            Current = Line + length(binary:matches(Before, <<"\n">>)),
            Next =
                case First of
                    10 -> Current + 1;
                    _ -> Current
                end,
            match_lines(Rest, Old, Next, [integer_to_binary(Current) | Acc]);
        nomatch ->
            lists:reverse(Acc)
    end.

-doc "Append a newline only when the edited file does not end with one.".
-spec ensure_final_newline(binary()) -> binary().
ensure_final_newline(<<>>) ->
    <<"\n">>;
ensure_final_newline(Bytes) ->
    case binary:last(Bytes) of
        10 -> Bytes;
        _ -> <<Bytes/binary, "\n">>
    end.

-doc "Drop the empty tail of a trailing newline when determining insertion positions.".
-spec split_lines(binary()) -> [binary()].
split_lines(Bytes) ->
    case lists:reverse(binary:split(Bytes, <<"\n">>, [global])) of
        [<<>> | Rest] -> lists:reverse(Rest);
        Reversed -> lists:reverse(Reversed)
    end.

-doc "Publish complete bounded bytes using the Body sink's owner-death-safe sibling cleanup.".
-spec publish(
    binary(), binary(), #{overwrite := boolean(), success := binary()}, settings(), context()
) -> execution().
publish(
    Bytes, Path, #{overwrite := Overwrite, success := Success}, #{max_bytes := Max}, Context
) when
    byte_size(Bytes) =< Max
->
    case
        anthropic_body_sink:publish_bytes(Bytes, Path, #{
            overwrite => Overwrite, before_publish => fun() -> check(Context) end
        })
    of
        {ok, _} -> {ok, Success};
        {error, {sink_error, #{reason := Reason}}} when is_atom(Reason) -> failed(Reason);
        {error, {sink_error, #{reason := {io, Reason}}}} -> failed(Reason);
        {error, _} -> failed(file_publication_failed)
    end;
publish(_, _, _, _, _) ->
    failed(file_limit).

-doc "Rename within the store after checking that the destination does not exist.".
-spec rename(binary(), binary(), settings(), context()) -> execution().
rename(Old, New, #{root := Root}, Context) ->
    case {memory_path(Old, Root, false), check(Context)} of
        {{ok, Root}, ok} ->
            {error, {tool_error, <<"Cannot rename the /memories directory itself">>}};
        {{ok, Source}, ok} ->
            rename_to(Source, #{old => Old, new => New, root => Root}, Context);
        {{error, enoent}, ok} ->
            missing_path(Old);
        {{error, Reason}, ok} ->
            failed(Reason);
        {_, {error, Reason}} ->
            failed(Reason)
    end.

-doc "Resolve and check the destination only after accepting the source and its operation budget.".
-spec rename_to(binary(), #{old := binary(), new := binary(), root := binary()}, context()) ->
    execution().
rename_to(Source, #{old := Old, new := New, root := Root}, Context) ->
    case memory_path(New, Root, true) of
        {ok, Destination} ->
            case file:read_link_info(Destination) of
                {error, enoent} ->
                    case check(Context) of
                        ok -> rename_observed(Source, Destination, #{old => Old, new => New});
                        {error, Reason} -> failed(Reason)
                    end;
                {ok, _} ->
                    {error, {tool_error, <<"The destination ", New/binary, " already exists">>}};
                {error, Reason} ->
                    failed(Reason)
            end;
        {error, Reason} ->
            failed(Reason)
    end.

-doc "Keep absent-source and filesystem failures distinct without disclosing the host path.".
-spec rename_observed(binary(), binary(), #{old := binary(), new := binary()}) -> execution().
rename_observed(Source, Destination, #{old := Old, new := New}) ->
    case file:rename(Source, Destination) of
        ok -> {ok, <<"Successfully renamed ", Old/binary, " to ", New/binary>>};
        {error, enoent} -> missing_path(Old);
        {error, Reason} -> failed(Reason)
    end.

-doc "Report the absent virtual memory path the tool received.".
-spec missing_path(binary()) -> execution().
missing_path(Path) ->
    {error, {tool_error, <<"The path ", Path/binary, " does not exist">>}}.

-doc "Remove an explicitly selected subtree without following any symbolic links.".
-spec remove(binary(), context()) -> ok | {error, atom()}.
remove(Path, Context) ->
    case check(Context) of
        ok ->
            case file:read_link_info(Path) of
                {ok, #file_info{type = directory}} ->
                    case remove_children(Path, Context) of
                        ok -> file:del_dir(Path);
                        {error, _} = Error -> Error
                    end;
                {ok, #file_info{type = Type}} when Type =:= regular; Type =:= symlink ->
                    file:delete(Path);
                {ok, _} ->
                    {error, unsupported_file_type};
                {error, _} = Error ->
                    Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Visit directory entries without crossing a symlink or continuing after cancellation.".
-spec remove_children(binary(), context()) -> ok | {error, atom()}.
remove_children(Path, Context) ->
    case file:list_dir(Path) of
        {ok, Names} ->
            lists:foldl(
                fun
                    (Name, ok) -> remove(filename:join(Path, Name), Context);
                    (_, Error) -> Error
                end,
                ok,
                Names
            );
        {error, _} = Error ->
            Error
    end.

-doc "Clear the contents of the validated store while leaving its private root in place.".
-spec clear_root(settings(), context()) -> execution().
clear_root(#{root := Root}, Context) ->
    case anthropic_file_store:directory(Root, existing) of
        ok ->
            case remove_children(Root, Context) of
                ok -> {ok, <<"All memory cleared">>};
                {error, Reason} -> failed(Reason)
            end;
        {error, Reason} ->
            failed(Reason)
    end.

-doc "Check the original tool deadline and cancellation without resetting either.".
-spec check(context()) -> ok | {error, cancelled | timeout}.
check(#{ref := Ref, deadline := Deadline}) ->
    anthropic_callback:check(Ref, Deadline).

-doc "Return a bounded filesystem error without exposing host filesystem paths.".
-spec failed(atom()) -> {error, {tool_error, <<_:200, _:_*8>>}}.
failed(Reason) ->
    {error, {tool_error, <<"Memory operation failed: ", (atom_to_binary(Reason))/binary>>}}.
