%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_file_store).

-moduledoc false.

-include_lib("kernel/include/file.hrl").

-export([root/1, resolve/3, directory/2, read/2, prefix/2, read_range/3, utf8/1, entries/3]).
-export([open/2, create_root/1, root_info/1, dispose/2, put/4, get/2, paths/3, move/3, remove/3]).
-export([put/5]).
-export([hash_file/3, hashtree/3, same_file/3]).
-export([relocate/2]).
-export_type([error_reason/0, entry/0, range/0]).
-export_type([store/0, options/0]).

-type error_reason() ::
    file:posix()
    | invalid_path
    | unsupported_file_type
    | file_limit
    | invalid_utf8
    | cancelled
    | timeout
    | replaced_root.
-type path_result() :: {ok, binary()} | {error, error_reason()}.
-type range() :: #{start := integer(), 'end' := integer(), max_bytes := pos_integer()}.
-type collector() :: #{
    first := pos_integer(),
    last := pos_integer() | infinity,
    line := pos_integer(),
    remaining := non_neg_integer(),
    output := [binary()]
}.
-type entry() :: #{
    path := binary(),
    relative := [binary()],
    type := regular | directory | symlink,
    modified := file:date_time()
}.
-type scan() :: #{
    remaining := non_neg_integer(),
    skip_dirs := [binary()],
    include_symlinks := boolean(),
    context := anthropic_tool:context(),
    entries := [entry()]
}.
-type options() :: #{utf8_only => boolean(), max_file_bytes => 1..4294967295}.
-type ownership() ::
    borrowed | uncreated | #{inode := non_neg_integer(), device := non_neg_integer()}.
-type root_info() :: #{path := binary(), ownership := ownership()}.
-opaque store() :: #{root := root_info(), utf8_only := boolean(), max_file_bytes := pos_integer()}.
-type context() :: anthropic_tool:context().

-doc "Open a borrowed or not-yet-created root without altering the filesystem.".
-spec open(binary(), options()) -> {ok, store()} | {error, error_reason()}.
open(Path, Options) when is_binary(Path), Path =/= <<>>, is_map(Options) ->
    Max = maps:get(max_file_bytes, Options, 1048576),
    Utf8 = maps:get(utf8_only, Options, false),
    case
        maps:keys(Options) -- [max_file_bytes, utf8_only] =:= [] andalso
            is_boolean(Utf8) andalso is_integer(Max) andalso Max > 0 andalso Max =< 16#ffffffff
    of
        true ->
            Absolute = filename:absname(Path),
            case root(Absolute) of
                {ok, Anchored} ->
                    {ok, #{
                        root => #{path => Anchored, ownership => borrowed},
                        utf8_only => Utf8,
                        max_file_bytes => Max
                    }};
                {error, enoent} ->
                    {ok, #{
                        root => #{path => Absolute, ownership => uncreated},
                        utf8_only => Utf8,
                        max_file_bytes => Max
                    }};
                {error, _} = Error ->
                    Error
            end;
        false ->
            {error, invalid_path}
    end;
open(_, _) ->
    {error, invalid_path}.

-doc "Return the fixed filesystem root and whether this store owns its cleanup.".
-spec root_info(store()) -> root_info().
root_info(#{root := Root}) -> Root.

-doc "Rebind a moved owned root only when the destination has the exact identity recorded before the move.".
-spec relocate(store(), binary()) -> {ok, store()} | {error, error_reason()}.
relocate(#{root := #{ownership := #{inode := Inode, device := Device}} = Root} = Store, Path) ->
    case file:read_link_info(Path) of
        {ok, #file_info{type = directory, inode = Inode, major_device = Device}} ->
            {ok, Store#{root := Root#{path := Path}}};
        {ok, _} ->
            {error, replaced_root};
        {error, _} = Error ->
            Error
    end;
relocate(_, _) ->
    {error, replaced_root}.

-doc "Create required parents and own only a root that this call successfully created.".
-spec create_root(store()) -> {ok, store()} | {error, error_reason()}.
create_root(#{root := #{path := Path, ownership := uncreated}} = Store) ->
    [Volume | Parts] = filename:split(Path),
    case resolve(Volume, Parts, #{parents => create}) of
        {ok, Resolved} -> create_leaf(Resolved, Store);
        {error, _} = Error -> Error
    end;
create_root(#{root := #{path := Path}} = Store) ->
    case root(Path) of
        {ok, _} -> {ok, Store};
        {error, _} = Error -> Error
    end.

-doc "Create a private leaf or borrow a real directory that already appeared.".
-spec create_leaf(binary(), store()) -> {ok, store()} | {error, error_reason()}.
create_leaf(Path, Store) ->
    case file:make_dir(Path) of
        ok ->
            case file:change_mode(Path, 8#700) of
                ok ->
                    own_root(Store, Path);
                {error, _} = Error ->
                    _ = file:del_dir(Path),
                    Error
            end;
        {error, eexist} ->
            case directory(Path, existing) of
                ok -> {ok, Store#{root := #{path => Path, ownership => borrowed}}};
                {error, _} = Error -> Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Record the owned directory identity so disposal cannot remove a later replacement.".
-spec own_root(store(), binary()) -> {ok, store()} | {error, error_reason()}.
own_root(Store, Path) ->
    case file:read_link_info(Path) of
        {ok, #file_info{type = directory, inode = Inode, major_device = Device}} ->
            {ok, Store#{root := #{path => Path, ownership => #{inode => Inode, device => Device}}}};
        {ok, _} ->
            {error, replaced_root};
        {error, _} = Error ->
            Error
    end.

-doc "Remove the root created by this store only when it still has the recorded filesystem identity.".
-spec dispose(store(), context()) -> ok | {error, error_reason()}.
dispose(#{root := #{path := Path, ownership := #{inode := Inode, device := Device}}}, Context) ->
    case root(Path) of
        {ok, _} ->
            case file:read_link_info(Path) of
                {ok, #file_info{type = directory, inode = Inode, major_device = Device}} ->
                    remove_tree(Path, Context);
                {error, enoent} ->
                    ok;
                {error, _} = Error ->
                    Error;
                {ok, _} ->
                    {error, replaced_root}
            end;
        {error, enoent} ->
            ok;
        {error, _} = Error ->
            Error
    end;
dispose(_, _) ->
    ok.

-doc "Publish a bounded regular file, optionally requiring valid UTF-8.".
-spec put(store(), binary(), binary(), context()) ->
    ok | {error, error_reason() | anthropic_body_sink:sink_error()}.
put(Store, Relative, Bytes, Context) ->
    put(Store, Relative, Bytes, #{executable => false}, Context).

-type write_options() :: #{executable := boolean()}.

-doc "Publish bytes atomically, adding the owner execute bit only when requested.".
-spec put(store(), binary(), binary(), write_options(), context()) ->
    ok | {error, error_reason() | anthropic_body_sink:sink_error()}.
put(#{utf8_only := Utf8, max_file_bytes := Max} = Store, Relative, Bytes, Options, Context) when
    is_binary(Bytes), byte_size(Bytes) =< Max
->
    case Utf8 andalso not utf8(Bytes) of
        true -> {error, invalid_utf8};
        false -> put_checked(Store, Relative, Bytes, Options, Context)
    end;
put(_, _, _, _, _) ->
    {error, file_limit}.

-doc "Check cancellation before creating parents and again at the atomic publication boundary.".
-spec put_checked(store(), binary(), binary(), write_options(), context()) ->
    ok | {error, error_reason() | anthropic_body_sink:sink_error()}.
put_checked(Store, Relative, Bytes, Options, Context) ->
    case checked(Context) of
        ok ->
            case store_path(Store, Relative, publish) of
                {ok, Path} ->
                    case
                        anthropic_body_sink:publish_bytes(Bytes, Path, Options#{
                            overwrite => true, before_publish => fun() -> checked(Context) end
                        })
                    of
                        {ok, _} -> ok;
                        {error, _} = Error -> Error
                    end;
                {error, _} = Error ->
                    Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Return bounded file bytes, or undefined if the requested file is absent.".
-spec get(store(), binary()) -> {ok, binary() | undefined} | {error, error_reason()}.
get(#{utf8_only := Utf8, max_file_bytes := Limit} = Store, Relative) ->
    case store_path(Store, Relative, existing) of
        {ok, Path} ->
            case read(Path, Limit) of
                {ok, Bytes} ->
                    case Utf8 andalso not utf8(Bytes) of
                        true -> {error, invalid_utf8};
                        false -> {ok, Bytes}
                    end;
                {error, enoent} ->
                    {ok, undefined};
                {error, _} = Error ->
                    Error
            end;
        {error, enoent} ->
            {ok, undefined};
        {error, _} = Error ->
            Error
    end.

-type digest() :: <<_:512>>.

-doc "Hash a regular file using fixed-size reads and return undefined when it is no longer present.".
-spec hash_file(store(), binary(), context()) ->
    {ok, digest() | undefined} | {error, error_reason()}.
hash_file(Store, Relative, Context) ->
    case store_path(Store, Relative, existing) of
        {ok, Path} ->
            case file:read_link_info(Path) of
                {ok, #file_info{type = regular}} -> hash_open(Path, Context);
                {ok, _} -> {error, unsupported_file_type};
                {error, enoent} -> {ok, undefined};
                {error, _} = Error -> Error
            end;
        {error, enoent} ->
            {ok, undefined};
        {error, _} = Error ->
            Error
    end.

-doc "Return a path-to-SHA-256 map without holding entire file contents in memory.".
-spec hashtree(store(), binary(), context()) ->
    {ok, #{binary() => digest()}} | {error, error_reason()}.
hashtree(Store, Under, Context) ->
    case paths(Store, #{under => Under, kind => regular}, Context) of
        {ok, Names} -> hash_paths(Names, Store, Context, #{});
        {error, _} = Error -> Error
    end.

-doc "Hash each observed file independently and omit files that disappeared during enumeration.".
-spec hash_paths([binary()], store(), context(), #{binary() => digest()}) ->
    {ok, #{binary() => digest()}} | {error, error_reason()}.
hash_paths([], _, _, Hashes) ->
    {ok, Hashes};
hash_paths([Name | Rest], Store, Context, Hashes) ->
    case hash_file(Store, Name, Context) of
        {ok, undefined} -> hash_paths(Rest, Store, Context, Hashes);
        {ok, Digest} -> hash_paths(Rest, Store, Context, Hashes#{Name => Digest});
        {error, _} = Error -> Error
    end.

-doc "Close the hashing descriptor after output, timeout or cancellation.".
-spec hash_open(binary(), context()) -> {ok, digest() | undefined} | {error, error_reason()}.
hash_open(Path, Context) ->
    case file:open(Path, [read, binary, raw]) of
        {ok, Device} ->
            try
                hash_read(Device, crypto:hash_init(sha256), Context)
            after
                _ = file:close(Device)
            end;
        {error, enoent} ->
            {ok, undefined};
        {error, _} = Error ->
            Error
    end.

-doc "Feed each file fragment into the running hash after checking the operation deadline.".
-spec hash_read(file:io_device(), crypto:hash_state(), context()) ->
    {ok, digest()} | {error, error_reason()}.
hash_read(Device, Hash, Context) ->
    case checked(Context) of
        ok ->
            case file:read(Device, 65536) of
                {ok, Bytes} -> hash_read(Device, crypto:hash_update(Hash, Bytes), Context);
                eof -> {ok, binary:encode_hex(crypto:hash_final(Hash), lowercase)};
                {error, _} = Error -> Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Compare filesystem identity for guarded store paths, falling back to the same spelling if both are absent.".
-spec same_file(store(), binary(), binary()) -> {ok, boolean()} | {error, error_reason()}.
same_file(Store, A, B) ->
    case {file_identity(Store, A), file_identity(Store, B)} of
        {{ok, absent}, {ok, absent}} -> {ok, folded_path(A) =:= folded_path(B)};
        {{ok, Identity}, {ok, Identity}} -> {ok, true};
        {{ok, _}, {ok, _}} -> {ok, false};
        {{error, _} = Error, _} -> Error;
        {_, {error, _} = Error} -> Error
    end.

-doc "Use device and inode where available, with a normalized path for filesystems that provide no inode.".
-spec file_identity(store(), binary()) ->
    {ok, absent | binary() | {integer(), integer()}} | {error, error_reason()}.
file_identity(Store, Relative) ->
    case store_path(Store, Relative, existing) of
        {ok, Path} ->
            case file:read_link_info(Path) of
                {ok, #file_info{inode = 0}} -> {ok, folded_path(Path)};
                {ok, #file_info{inode = Inode, major_device = Device}} -> {ok, {Device, Inode}};
                {error, enoent} -> {ok, absent};
                {error, _} = Error -> Error
            end;
        {error, enoent} ->
            {ok, absent};
        {error, _} = Error ->
            Error
    end.

-doc "Apply normalized case folding when no physical file identity is available.".
-spec folded_path(binary()) -> binary().
folded_path(Path) ->
    unicode:characters_to_nfc_binary(string:casefold(Path)).

-doc "List regular file names or symlinks from the selected subtree, without traversing links.".
-spec paths(store(), #{under := binary(), kind := regular | symlink}, context()) ->
    {ok, [binary()]} | {error, error_reason()}.
paths(#{root := #{path := Root}} = Store, #{under := Under, kind := Kind}, Context) ->
    Target =
        case Under of
            <<"/">> -> verified_root(Store);
            _ -> store_path(Store, Under, existing)
        end,
    case Target of
        {ok, Path} ->
            case
                entries(
                    Path,
                    #{max_entries => 50000, skip_dirs => [], include_symlinks => true},
                    Context
                )
            of
                {ok, Found} ->
                    Prefix = length(filename:split(Root)),
                    {ok, [
                        iolist_to_binary(
                            lists:join(<<"/">>, lists:nthtail(Prefix, filename:split(Source)))
                        )
                     || #{type := Type, path := Source} <- Found, Type =:= Kind
                    ]};
                {error, enoent} ->
                    {ok, []};
                {error, _} = Error ->
                    Error
            end;
        {error, enoent} ->
            {ok, []};
        {error, _} = Error ->
            Error
    end.

-doc "Move a guarded store path without replacing an existing destination. A root operand is a no-op.".
-spec move(store(), binary(), binary()) -> ok | {error, error_reason()}.
move(_, <<"/">>, _) ->
    ok;
move(_, _, <<"/">>) ->
    ok;
move(Store, Source, Target) ->
    case store_path(Store, Source, existing) of
        {ok, From} ->
            case file:read_link_info(From) of
                {ok, _} -> move_to(Store, From, Target);
                {error, _} = Error -> Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Check target collision before renaming a previously validated source.".
-spec move_to(store(), binary(), binary()) -> ok | {error, error_reason()}.
move_to(Store, From, Target) ->
    case store_path(Store, Target, create) of
        {ok, To} ->
            case file:read_link_info(To) of
                {error, enoent} -> file:rename(From, To);
                {ok, _} -> {error, eexist};
                {error, _} = Error -> Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Remove a named store node without following links or deleting the root itself.".
-spec remove(store(), binary(), context()) -> ok | {error, error_reason()}.
remove(_, <<"/">>, _) ->
    ok;
remove(Store, Relative, Context) ->
    case leaf_parent(Store, Relative) of
        {ok, Parent, Name} -> remove_tree(filename:join(Parent, Name), Context);
        {error, enoent} -> ok;
        {error, _} = Error -> Error
    end.

-doc "Validate the parent chain while allowing removal of the leaf's symlink itself.".
-spec leaf_parent(store(), binary()) -> {ok, binary(), binary()} | {error, error_reason()}.
leaf_parent(#{root := #{path := Root}}, Relative) ->
    case store_parts(Relative) of
        {ok, Parts} ->
            [Name | Reverse] = lists:reverse(Parts),
            case resolve(Root, lists:reverse(Reverse), #{parents => existing}) of
                {ok, Parent} -> {ok, Parent, Name};
                {error, _} = Error -> Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Remove a confined subtree and check cancellation before each node.".
-spec remove_tree(binary(), context()) -> ok | {error, error_reason()}.
remove_tree(Path, Context) ->
    case checked(Context) of
        ok ->
            case file:read_link_info(Path) of
                {ok, #file_info{type = directory}} -> remove_directory(Path, Context);
                {ok, _} -> file:delete(Path);
                {error, enoent} -> ok;
                {error, _} = Error -> Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Remove a directory's children first and return the first I/O or cancellation error.".
-spec remove_directory(binary(), context()) -> ok | {error, error_reason()}.
remove_directory(Path, Context) ->
    case file:list_dir(Path) of
        {ok, Names} ->
            case
                lists:foldl(
                    fun
                        (Name, ok) -> remove_tree(filename:join(Path, Name), Context);
                        (_, Error) -> Error
                    end,
                    ok,
                    Names
                )
            of
                ok -> file:del_dir(Path);
                {error, _} = Error -> Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Resolve a relative path through the guarded walker after verifying any owned root identity.".
-spec store_path(store(), binary(), existing | create | publish) -> path_result().
store_path(Store, Relative, Mode) ->
    case {store_parts(Relative), verified_root(Store)} of
        {{ok, Parts}, {ok, Root}} when Mode =:= publish ->
            case directory(Root, existing) of
                ok -> walk(Root, Parts, publish);
                {error, _} = Error -> Error
            end;
        {{ok, Parts}, {ok, Root}} ->
            resolve(Root, Parts, #{parents => Mode});
        {{error, _} = Error, _} ->
            Error;
        {_, {error, _} = Error} ->
            Error
    end.

-doc "Refuse access through an owned root whose pathname now names a different filesystem object.".
-spec verified_root(store()) -> path_result().
verified_root(#{root := #{path := Path, ownership := #{inode := Inode, device := Device}}}) ->
    case file:read_link_info(Path) of
        {ok, #file_info{type = directory, inode = Inode, major_device = Device}} -> {ok, Path};
        {ok, _} -> {error, replaced_root};
        {error, _} = Error -> Error
    end;
verified_root(#{root := #{path := Path}}) ->
    {ok, Path}.

-doc "A leading slash denotes the store root. Empty, parent and dot components are refused.".
-spec store_parts(binary()) -> {ok, [binary(), ...]} | {error, invalid_path}.
store_parts(<<"/", Rest/binary>>) ->
    store_parts(Rest);
store_parts(Relative) when is_binary(Relative), Relative =/= <<>> ->
    Parts = binary:split(Relative, <<"/">>, [global]),
    case lists:all(fun valid_component/1, Parts) of
        true -> {ok, Parts};
        false -> {error, invalid_path}
    end;
store_parts(_) ->
    {error, invalid_path}.

-doc "Check the monotonic budget and cancellation reference before processing the next store operation.".
-spec checked(context()) -> ok | {error, cancelled | timeout}.
checked(#{ref := Ref, deadline := Deadline}) ->
    anthropic_callback:check(Ref, Deadline).

-doc "Validate an existing root and reject symbolic links in every component of its absolute path.".
-spec root(binary()) -> path_result().
root(Path) when is_binary(Path), Path =/= <<>> ->
    Absolute = filename:absname(Path),
    [Volume | Parts] = filename:split(Absolute),
    case resolve(Volume, Parts, #{parents => existing}) of
        {ok, Resolved} ->
            case directory(Resolved, existing) of
                ok -> {ok, Resolved};
                {error, _} = Error -> Error
            end;
        {error, _} = Error ->
            Error
    end;
root(_) ->
    {error, invalid_path}.

-doc "Resolve components under an existing root, rejecting dot components, links and special nodes.".
-spec resolve(binary(), [binary()], #{parents := existing | create | inspect}) -> path_result().
resolve(Root, Parts, #{parents := Mode}) ->
    case lists:all(fun valid_component/1, Parts) of
        true ->
            case directory(Root, existing) of
                ok -> walk(Root, Parts, Mode);
                {error, _} = Error -> Error
            end;
        false ->
            {error, invalid_path}
    end.

-doc "Accept one literal UTF-8 component without directory separators or NUL.".
-spec valid_component(binary()) -> boolean().
valid_component(Name) when is_binary(Name) ->
    Name =/= <<>> andalso Name =/= <<".">> andalso Name =/= <<"..">> andalso
        binary:match(Name, [<<"/">>, <<0>>]) =:= nomatch andalso utf8(Name);
valid_component(_) ->
    false.

-doc "Walk real parent directories. Only atomic publication may replace a leaf link without opening it.".
-spec walk(binary(), [binary()], existing | create | inspect | publish) -> path_result().
walk(Path, [], Mode) ->
    case file:read_link_info(Path) of
        {ok, #file_info{type = Type}} when Type =:= directory; Type =:= regular -> {ok, Path};
        {ok, #file_info{type = symlink}} when Mode =:= publish -> {ok, Path};
        {error, enoent} -> {ok, Path};
        {ok, _} -> {error, unsupported_file_type};
        {error, _} = Error -> Error
    end;
walk(Path, [Enter | Rest], inspect) ->
    case directory(Path, existing) of
        ok -> walk(filename:join(Path, Enter), Rest, inspect);
        {error, enoent} -> {ok, filename:join([Path, Enter | Rest])};
        {error, _} = Error -> Error
    end;
walk(Path, [Enter | Rest], Mode) ->
    Parents =
        case Mode of
            publish -> create;
            _ -> Mode
        end,
    case directory(Path, Parents) of
        ok -> walk(filename:join(Path, Enter), Rest, Mode);
        {error, _} = Error -> Error
    end.

-doc "Require a real directory or create a missing one with owner-only permissions.".
-spec directory(binary(), existing | create) -> ok | {error, error_reason()}.
directory(Path, Mode) ->
    case file:read_link_info(Path) of
        {ok, #file_info{type = directory}} ->
            ok;
        {ok, _} ->
            {error, unsupported_file_type};
        {error, enoent} when Mode =:= create ->
            case file:make_dir(Path) of
                ok -> file:change_mode(Path, 8#700);
                {error, eexist} -> directory(Path, existing);
                {error, _} = Error -> Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Read at most the configured number of bytes from a regular file and close its descriptor.".
-spec read(binary(), pos_integer()) -> path_result().
read(Path, Limit) ->
    case file:read_link_info(Path) of
        {ok, #file_info{type = regular, size = Size}} when Size =< Limit ->
            case file:open(Path, [read, binary]) of
                {ok, Device} -> read_open(Device, Limit);
                {error, _} = Error -> Error
            end;
        {ok, #file_info{type = regular}} ->
            {error, file_limit};
        {ok, _} ->
            {error, unsupported_file_type};
        {error, _} = Error ->
            Error
    end.

-doc "Check the bound after opening as the file can grow between the stat and read.".
-spec read_open(file:io_device(), pos_integer()) -> path_result().
read_open(Device, Limit) ->
    Result =
        case file:read(Device, Limit + 1) of
            eof -> {ok, <<>>};
            {ok, Data} when byte_size(Data) =< Limit -> {ok, Data};
            {ok, _} -> {error, file_limit};
            {error, _} = Error -> Error
        end,
    case {Result, file:close(Device)} of
        {{ok, _}, {error, _} = CloseError} -> CloseError;
        _ -> Result
    end.

-doc "Inspect the requested prefix of a regular file while leaving large payloads unread.".
-spec prefix(binary(), pos_integer()) -> path_result().
prefix(Path, Count) ->
    case file:read_link_info(Path) of
        {ok, #file_info{type = regular}} ->
            case file:open(Path, [read, binary, raw]) of
                {ok, Device} -> read_prefix(Device, Count);
                {error, _} = Error -> Error
            end;
        {ok, _} ->
            {error, unsupported_file_type};
        {error, _} = Error ->
            Error
    end.

-doc "Read exactly up to the requested prefix or return a descriptor error.".
-spec read_prefix(file:io_device(), pos_integer()) -> path_result().
read_prefix(Device, Count) ->
    try
        case file:read(Device, Count) of
            eof -> {ok, <<>>};
            Result -> Result
        end
    after
        _ = file:close(Device)
    end.

-doc "Collect an inclusive one-based line range in 64 KiB reads, bounding selected bytes and preserving CRLF.".
-spec read_range(binary(), range(), anthropic_tool:context()) -> path_result().
read_range(Path, #{start := Start, 'end' := End, max_bytes := Limit}, Context) ->
    First = max(1, Start),
    Last =
        case End > 0 of
            true -> End;
            false -> infinity
        end,
    case First > Last of
        true ->
            {ok, <<>>};
        false ->
            case file:read_link_info(Path) of
                {ok, #file_info{type = regular}} ->
                    Collector = #{
                        first => First, last => Last, line => 1, remaining => Limit, output => []
                    },
                    collect_file(Path, Collector, Context);
                {ok, _} ->
                    {error, unsupported_file_type};
                {error, _} = Error ->
                    Error
            end
    end.

-doc "Close the file descriptor after selected bytes, cancellation or failure.".
-spec collect_file(binary(), collector(), anthropic_tool:context()) -> path_result().
collect_file(Path, Collector, Context) ->
    case file:open(Path, [read, binary, raw]) of
        {ok, Device} ->
            try
                collect_chunks(Device, Collector, Context)
            after
                _ = file:close(Device)
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Check the invocation budget before each read and stop once the last selected line completes.".
-spec collect_chunks(file:io_device(), collector(), anthropic_tool:context()) -> path_result().
collect_chunks(_, #{line := Line, last := Last, output := Output}, _) when Line > Last ->
    range_output(Output);
collect_chunks(
    Device, #{output := Output} = Collector, #{ref := Ref, deadline := Deadline} = Context
) ->
    case anthropic_callback:check(Ref, Deadline) of
        ok ->
            case file:read(Device, 65536) of
                eof ->
                    range_output(Output);
                {ok, Bytes} ->
                    case collect_bytes(Bytes, Collector) of
                        {ok, Next} -> collect_chunks(Device, Next, Context);
                        {error, _} = Error -> Error
                    end;
                {error, _} = Error ->
                    Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Split only at newline boundaries and retain a fragment when a line spans chunks.".
-spec collect_bytes(binary(), collector()) -> {ok, collector()} | {error, file_limit}.
collect_bytes(<<>>, State) ->
    {ok, State};
collect_bytes(_, #{line := Line, last := Last} = State) when Line > Last -> {ok, State};
collect_bytes(Bytes, #{line := Line, last := Last} = State) ->
    case binary:match(Bytes, <<"\n">>) of
        nomatch ->
            retain(Bytes, State);
        {Offset, 1} ->
            Size =
                case Line =:= Last of
                    true -> Offset;
                    false -> Offset + 1
                end,
            <<_:Offset/binary, 10, Rest/binary>> = Bytes,
            case retain(binary:part(Bytes, 0, Size), State) of
                {ok, Next} -> collect_bytes(Rest, Next#{line := Line + 1});
                {error, _} = Error -> Error
            end
    end.

-doc "Charge only selected bytes to the limit and copy retained fragments away from their read buffer.".
-spec retain(binary(), collector()) -> {ok, collector()} | {error, file_limit}.
retain(_, #{line := Line, first := First} = State) when Line < First -> {ok, State};
retain(<<>>, State) ->
    {ok, State};
retain(Bytes, #{remaining := Remaining, output := Output} = State) when
    byte_size(Bytes) =< Remaining
->
    {ok, State#{output := [binary:copy(Bytes) | Output], remaining := Remaining - byte_size(Bytes)}};
retain(_, _) ->
    {error, file_limit}.

-doc "Join selected fragments before validating UTF-8, as a character can cross the read boundary.".
-spec range_output([binary()]) -> {ok, binary()} | {error, invalid_utf8}.
range_output(Output) ->
    Result = iolist_to_binary(lists:reverse(Output)),
    case utf8(Result) of
        true -> {ok, Result};
        false -> {error, invalid_utf8}
    end.

-doc "List regular files and directories beneath a trusted root with a traversal budget and no links.".
-spec entries(
    binary(),
    #{max_entries := pos_integer(), skip_dirs := [binary()], include_symlinks => boolean()},
    anthropic_tool:context()
) ->
    {ok, [entry()]} | {error, error_reason()}.
entries(Root, #{max_entries := Max, skip_dirs := Skip} = Options, Context) ->
    Include = maps:get(include_symlinks, Options, false),
    State = #{
        remaining => Max,
        skip_dirs => Skip,
        include_symlinks => Include,
        context => Context,
        entries => []
    },
    case file:read_link_info(Root) of
        {ok, #file_info{type = directory}} ->
            case scan_directory(Root, [], State) of
                {ok, #{entries := Entries}} -> {ok, lists:reverse(Entries)};
                {error, _} = Error -> Error
            end;
        {ok, #file_info{type = regular, mtime = Modified}} ->
            {ok, [entry(Root, [filename:basename(Root)], regular, Modified)]};
        {ok, #file_info{type = symlink, mtime = Modified}} when Include ->
            {ok, [entry(Root, [filename:basename(Root)], symlink, Modified)]};
        {ok, _} ->
            {error, unsupported_file_type};
        {error, _} = Error ->
            Error
    end.

-doc "Traverse one real directory in deterministic order, stopping when the visit budget is exhausted.".
-spec scan_directory(binary(), [binary()], scan()) -> {ok, scan()} | {error, error_reason()}.
scan_directory(_, _, #{remaining := 0} = State) ->
    {ok, State};
scan_directory(Path, Relative, State) ->
    case file:list_dir(Path) of
        {ok, Names} -> scan_entries(lists:sort(Names), Path, Relative, State);
        {error, _} = Error -> Error
    end.

-doc "Charge an entry before stat, skipping unsupported names and reacting to cancellation between visits.".
-spec scan_entries([string()], binary(), [binary()], scan()) ->
    {ok, scan()} | {error, error_reason()}.
scan_entries([], _, _, State) ->
    {ok, State};
scan_entries(_, _, _, #{remaining := 0} = State) ->
    {ok, State};
scan_entries([Name | Rest], Path, Relative, #{remaining := Remaining, context := Context} = State) ->
    #{ref := Ref, deadline := Deadline} = Context,
    case anthropic_callback:check(Ref, Deadline) of
        ok ->
            case
                scan_entry(unicode:characters_to_binary(Name), Path, Relative, State#{
                    remaining := Remaining - 1
                })
            of
                {ok, Next} -> scan_entries(Rest, Path, Relative, Next);
                {error, _} = Error -> Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Collect regular entries without descending into symlinked directories or touching special files.".
-spec scan_entry(binary() | {error | incomplete, binary(), term()}, binary(), [binary()], scan()) ->
    {ok, scan()} | {error, error_reason()}.
scan_entry(
    Name,
    Parent,
    Relative,
    #{entries := Entries, skip_dirs := Skip, include_symlinks := Include} = State
) when
    is_binary(Name)
->
    Path = filename:join(Parent, Name),
    Current = [Name | Relative],
    case file:read_link_info(Path) of
        {ok, #file_info{type = regular, mtime = Modified}} ->
            {ok, State#{entries := [entry(Path, Current, regular, Modified) | Entries]}};
        {ok, #file_info{type = symlink, mtime = Modified}} when Include ->
            {ok, State#{entries := [entry(Path, Current, symlink, Modified) | Entries]}};
        {ok, #file_info{type = directory, mtime = Modified}} ->
            case lists:member(Name, Skip) of
                true ->
                    {ok, State};
                false ->
                    scan_directory(
                        Path, Current, State#{
                            entries := [entry(Path, Current, directory, Modified) | Entries]
                        }
                    )
            end;
        _ ->
            {ok, State}
    end;
scan_entry(_, _, _, State) ->
    {ok, State}.

-doc "Record a candidate path relative to the selected search directory and its observed modification time.".
-spec entry(binary(), [binary()], regular | directory | symlink, file:date_time()) -> entry().
entry(Path, Reversed, Type, Modified) ->
    #{path => Path, relative => lists:reverse(Reversed), type => Type, modified => Modified}.

-doc "Validate a complete UTF-8 binary without translating carriage returns or other bytes.".
-spec utf8(binary()) -> boolean().
utf8(Bytes) ->
    unicode:characters_to_binary(Bytes, utf8, utf8) =:= Bytes.
