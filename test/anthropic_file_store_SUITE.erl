%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_file_store_SUITE).

-moduledoc "Verify confined files, digest identity and explicit root ownership for a managed store.".

-include_lib("kernel/include/file.hrl").

-export([
    all/0,
    regular_files/1,
    root_ownership/1,
    line_range/1,
    unpublished_sibling_cleanup/1,
    executable_publication/1
]).

-doc "Exercise store behavior with private fixtures and no remote request.".
-spec all() ->
    [
        regular_files
        | root_ownership
        | line_range
        | unpublished_sibling_cleanup
        | executable_publication,
        ...
    ].
all() ->
    [
        regular_files,
        root_ownership,
        line_range,
        unpublished_sibling_cleanup,
        executable_publication
    ].

-doc "Publish the owner-only execute bit, then replace the same file with the non-executable default.".
-spec executable_publication(list()) -> ok.
executable_publication(Config) ->
    Root = nested(Config, <<"exec-store">>),
    {ok, Open} = anthropic_file_store:open(Root, #{}),
    {ok, Store} = anthropic_file_store:create_root(Open),
    Name = <<"fixture">>,
    Path = filename:join(Root, Name),
    Context = #{ref => make_ref(), deadline => infinity},
    try
        ok = anthropic_file_store:put(Store, Name, <<"owned">>, #{executable => true}, Context),
        {ok, #file_info{mode = Exec}} = file:read_link_info(Path),
        8#700 = Exec band 8#777,
        {ok, <<"owned">>} = anthropic_file_store:get(Store, Name),
        ok = anthropic_file_store:put(Store, Name, <<"replaced">>, Context),
        {ok, #file_info{mode = Private}} = file:read_link_info(Path),
        8#600 = Private band 8#777,
        {ok, <<"replaced">>} = anthropic_file_store:get(Store, Name),
        ok
    after
        ok = anthropic_file_store:dispose(Store, Context)
    end.

-doc "Keep the original bytes and parent after cancellation at the staged file boundary and after owner death.".
-spec unpublished_sibling_cleanup(list()) -> ok.
unpublished_sibling_cleanup(Config) ->
    Root = nested(Config, <<"staged-sink">>),
    ok = file:make_dir(Root),
    Target = filename:join(Root, <<"old.txt">>),
    ok = file:write_file(Target, <<"original">>),
    Proposed = <<"replacement">>,
    {error,
        {sink_error, #{
            reason := cancelled,
            cleanup := confirmed,
            partial := #{bytes_written := 11}
        }}} =
        anthropic_body_sink:publish_bytes(Proposed, Target, #{
            overwrite => true,
            before_publish => fun() ->
                {ok, <<"original">>} = file:read_file(Target),
                {ok, Names} = file:list_dir(Root),
                2 = length(Names),
                {error, cancelled}
            end
        }),
    {ok, ["old.txt"]} = file:list_dir(Root),
    Parent = self(),
    {Owner, Monitor} = spawn_monitor(fun() ->
        anthropic_body_sink:publish_bytes(Proposed, Target, #{
            overwrite => true,
            before_publish => fun() ->
                Parent ! staging_complete,
                receive
                    finish_publication -> ok
                end
            end
        })
    end),
    try
        receive
            staging_complete -> ok
        after 1000 -> ct:fail(missing_staged_sibling)
        end,
        {monitors, [{process, Guard}]} = process_info(Owner, monitors),
        GuardMonitor = monitor(process, Guard),
        exit(Owner, kill),
        receive
            {'DOWN', Monitor, process, Owner, killed} -> ok
        after 1000 -> ct:fail(writer_survived)
        end,
        receive
            {'DOWN', GuardMonitor, process, Guard, _} -> ok
        after 1000 -> ct:fail(sibling_owner_survived)
        end,
        {ok, ["old.txt"]} = file:list_dir(Root),
        {ok, <<"original">>} = file:read_file(Target),
        ok
    after
        exit(Owner, kill)
    end.

-doc "Read UTF-8 across a chunk boundary, preserving CRLF and charging only selected bytes.".
-spec line_range(list()) -> ok.
line_range(Config) ->
    Path = nested(Config, <<"ranges">>),
    Prefix = binary:copy(<<"x">>, 65533),
    Utf8 = <<"é\r"/utf8>>,
    ok = file:write_file(Path, <<Prefix/binary, 10, $z, Utf8/binary, 10, 255>>),
    Context = #{ref => make_ref(), deadline => infinity},
    Read = fun(First, Last, Bytes) ->
        anthropic_file_store:read_range(
            Path,
            #{
                start => First, 'end' => Last, max_bytes => Bytes
            },
            Context
        )
    end,
    {ok, <<$z, Utf8/binary>>} = Read(2, 2, 4),
    {error, file_limit} = Read(2, 2, 3),
    {ok, <<>>} = Read(3, 2, 4),
    {error, invalid_utf8} = Read(3, 0, 4),
    {error, timeout} = anthropic_file_store:read_range(
        Path,
        #{start => 1, 'end' => 1, max_bytes => 70000},
        Context#{deadline := erlang:monotonic_time(millisecond)}
    ),
    ok.

-doc "Check bounded UTF-8 bytes, exact SHA-256, paths, ordering, link refusal and collision behavior.".
-spec regular_files(list()) -> ok.
regular_files(Config) ->
    Root = nested(Config, <<"store">>),
    Context = #{ref => make_ref(), deadline => infinity},
    {ok, Open} = anthropic_file_store:open(Root, #{utf8_only => true, max_file_bytes => 8}),
    {error, enoent} = anthropic_file_store:put(Open, <<"nested/a">>, <<"no root">>, Context),
    {ok, Store} = anthropic_file_store:create_root(Open),
    try
        Data = <<"hé\r\n"/utf8>>,
        ok = anthropic_file_store:put(Store, <<"/nested/a">>, Data, Context),
        {ok, Data} = anthropic_file_store:get(Store, <<"nested/a">>),
        ok = file:make_dir(filename:join(Root, <<"destination-dir">>)),
        ok = file:write_file(filename:join(Root, <<"destination-dir/marker">>), <<"unchanged">>),
        {error, {sink_error, #{reason := {io, eisdir}, cleanup := confirmed}}} =
            anthropic_file_store:put(Store, <<"destination-dir">>, <<"fixture">>, Context),
        {ok, <<"unchanged">>} = file:read_file(filename:join(Root, <<"destination-dir/marker">>)),
        {ok, RootEntries} = file:list_dir(Root),
        ["destination-dir", "nested"] = lists:sort(RootEntries),
        ok = anthropic_file_store:remove(Store, <<"destination-dir">>, Context),
        {ok, undefined} = anthropic_file_store:get(Store, <<"missing/child">>),
        {error, invalid_utf8} = anthropic_file_store:put(Store, <<"nested/a">>, <<255>>, Context),
        {error, file_limit} = anthropic_file_store:put(Store, <<"nested/a">>, <<0:72>>, Context),
        {ok, Data} = anthropic_file_store:get(Store, <<"nested/a">>),
        Hash = binary:encode_hex(crypto:hash(sha256, Data), lowercase),
        {ok, #{<<"nested/a">> := Hash}} = anthropic_file_store:hashtree(Store, <<"/">>, Context),
        {ok, Hash} = anthropic_file_store:hash_file(Store, <<"nested/a">>, Context),
        Source = filename:join(Root, <<"nested/a">>),
        Link = filename:join(Root, <<"link">>),
        ok = file:make_symlink(Source, Link),
        ok = file:make_link(Source, filename:join(Root, <<"same">>)),
        {ok, true} = anthropic_file_store:same_file(Store, <<"nested/a">>, <<"same">>),
        {ok, [<<"nested/a">>, <<"same">>]} = anthropic_file_store:paths(
            Store, #{under => <<"/">>, kind => regular}, Context
        ),
        {ok, [<<"link">>]} = anthropic_file_store:paths(
            Store, #{under => <<"/">>, kind => symlink}, Context
        ),
        {error, unsupported_file_type} = anthropic_file_store:get(Store, <<"link">>),
        ok = anthropic_file_store:put(Store, <<"link">>, <<"new leaf">>, Context),
        {ok, #file_info{type = regular}} = file:read_link_info(Link),
        {ok, <<"new leaf">>} = anthropic_file_store:get(Store, <<"link">>),
        {ok, Data} = file:read_file(Source),
        ParentLink = filename:join(Root, <<"linked-parent">>),
        ok = file:make_symlink(filename:dirname(Source), ParentLink),
        {error, unsupported_file_type} =
            anthropic_file_store:put(
                Store, <<"linked-parent/refused">>, <<"refused">>, Context
            ),
        {error, enoent} = file:read_link_info(
            filename:join(filename:dirname(Source), <<"refused">>)
        ),
        {error, invalid_path} = anthropic_file_store:get(Store, <<"nested/../a">>),
        {error, eexist} = anthropic_file_store:move(Store, <<"nested/a">>, <<"same">>),
        ok = anthropic_file_store:remove(Store, <<"link">>, Context),
        {ok, Data} = file:read_file(Source),
        ok = anthropic_file_store:move(Store, <<"nested/a">>, <<"moved/b">>),
        {ok, Data} = anthropic_file_store:get(Store, <<"moved/b">>),
        ok = anthropic_file_store:remove(Store, <<"moved">>, Context),
        {ok, undefined} = anthropic_file_store:get(Store, <<"moved/b">>),
        ok
    after
        ok = anthropic_file_store:dispose(Store, Context)
    end.

-doc "Preserve a borrowed directory and refuse cleanup if a created root was exchanged for another directory.".
-spec root_ownership(list()) -> ok.
root_ownership(Config) ->
    Root = nested(Config, <<"replacement">>),
    Renamed = <<Root/binary, "-previous">>,
    Context = #{ref => make_ref(), deadline => infinity},
    {ok, Open} = anthropic_file_store:open(Root, #{}),
    #{ownership := uncreated} = anthropic_file_store:root_info(Open),
    {ok, Original} = anthropic_file_store:create_root(Open),
    try
        ok = file:rename(Root, Renamed),
        ok = file:make_dir(Root),
        {ok, Borrowed} = anthropic_file_store:open(Root, #{}),
        #{ownership := borrowed} = anthropic_file_store:root_info(Borrowed),
        ok = anthropic_file_store:put(Borrowed, <<"marker">>, <<"owned by application">>, Context),
        ok = anthropic_file_store:dispose(Borrowed, Context),
        {error, replaced_root} = anthropic_file_store:get(Original, <<"marker">>),
        {error, replaced_root} =
            anthropic_file_store:put(Original, <<"marker">>, <<"wrong root">>, Context),
        {error, replaced_root} =
            anthropic_file_store:paths(Original, #{under => <<"/">>, kind => regular}, Context),
        {error, replaced_root} = anthropic_file_store:dispose(Original, Context),
        {ok, <<"owned by application">>} = anthropic_file_store:get(Borrowed, <<"marker">>),
        ok
    after
        ok = file:del_dir_r(Root),
        ok = file:rename(Renamed, Root),
        ok = anthropic_file_store:dispose(Original, Context)
    end.

-doc "Build an unused child under the Common Test private root.".
-spec nested(list(), binary()) -> binary().
nested(Config, Name) ->
    Priv = unicode:characters_to_binary(proplists:get_value(priv_dir, Config)),
    filename:join(Priv, Name).
