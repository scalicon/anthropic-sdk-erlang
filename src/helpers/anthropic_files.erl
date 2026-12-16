%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_files).

-moduledoc "Read local files into named byte payloads for resource requests.".

-include_lib("kernel/include/file.hrl").

-export([file_from_path/1, files_from_dir/1]).
-export_type([payload/0, file_error/0]).

-type payload() :: #{filename := binary(), content := binary()}.
-type file_error() :: file:posix() | unsupported_file_type.

-doc "Read a regular local file and return its basename and bytes. Symlinks and special files are rejected.".
-spec file_from_path(file:filename_all()) -> {ok, payload()} | {error, file_error()}.
file_from_path(Path) ->
    case file:read_link_info(Path) of
        {ok, #file_info{type = regular}} -> read_payload(Path, filename:basename(Path));
        {ok, _} -> {error, unsupported_file_type};
        {error, _} = Error -> Error
    end.

-doc "Read directory descendants in name order, prefixing paths with the root directory basename.".
-spec files_from_dir(file:filename_all()) -> {ok, [payload()]} | {error, file_error()}.
files_from_dir(Path) ->
    Root = filename:absname(Path),
    case file:read_link_info(Root) of
        {ok, #file_info{type = directory}} ->
            case collect_directory(Root, filename:basename(Root), []) of
                {ok, Files} -> {ok, lists:reverse(Files)};
                {error, _} = Error -> Error
            end;
        {ok, _} ->
            {error, unsupported_file_type};
        {error, _} = Error ->
            Error
    end.

-doc "Preserve the relative name and attach the exact file bytes.".
-spec read_payload(file:filename_all(), file:filename_all()) ->
    {ok, payload()} | {error, file_error()}.
read_payload(Path, Name) ->
    case file:read_file(Path) of
        {ok, Binary} ->
            case unicode:characters_to_binary(Name) of
                Filename when is_binary(Filename) ->
                    {ok, #{filename => Filename, content => Binary}};
                _ ->
                    {error, einval}
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Enumerate a directory once and traverse its entries deterministically.".
-spec collect_directory(file:filename_all(), file:filename_all(), [payload()]) ->
    {ok, [payload()]} | {error, file_error()}.
collect_directory(Path, Relative, Files) ->
    case file:list_dir(Path) of
        {ok, Names} -> collect(lists:sort(Names), Path, Relative, Files);
        {error, _} = Error -> Error
    end.

-doc "Carry accumulated payloads across sibling directories and stop on the first filesystem error.".
-spec collect([file:filename()], file:filename_all(), file:filename_all(), [payload()]) ->
    {ok, [payload()]} | {error, file_error()}.
collect([], _, _, Files) ->
    {ok, Files};
collect([Name | Rest], Path, Relative, Files) ->
    case collect_entry(filename:join(Path, Name), filename:join(Relative, Name), Files) of
        {ok, Next} -> collect(Rest, Path, Relative, Next);
        {error, _} = Error -> Error
    end.

-doc "Descend only into directories and read only regular files.".
-spec collect_entry(file:filename_all(), file:filename_all(), [payload()]) ->
    {ok, [payload()]} | {error, file_error()}.
collect_entry(Path, Name, Files) ->
    case file:read_link_info(Path) of
        {ok, #file_info{type = directory}} ->
            collect_directory(Path, Name, Files);
        {ok, #file_info{type = regular}} ->
            case read_payload(Path, Name) of
                {ok, File} -> {ok, [File | Files]};
                {error, _} = Error -> Error
            end;
        {ok, _} ->
            {error, unsupported_file_type};
        {error, _} = Error ->
            Error
    end.
