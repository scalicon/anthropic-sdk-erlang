%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_session_memory_SUITE).

-moduledoc "Verify confined managed memory mounts and actual conditional mutations on a local fixture.".

-export([
    all/0,
    init_per_suite/1,
    end_per_suite/1,
    reconciles_trusted_mount/1,
    refuses_unsafe_mount/1,
    settles_late_write/1,
    settles_committed_timeout/1,
    recovers_wiped_mount/1,
    restores_interrupted_move/1,
    deletion_modes/1,
    managed_agent_writes/1
]).

-type expected() :: #{method := <<_:24>> | <<_:32>> | <<_:48>>, query => binary()}.
-type response() :: #{
    expect := expected(),
    response := #{status := 200, headers := #{<<_:96>> := <<_:128>>}, body := binary()}
}.
-type fixture_record() :: #{<<_:16, _:_*8>> => binary()}.

-doc "Exercise verified memory mutations and rejection before network I/O.".
-spec all() ->
    [
        reconciles_trusted_mount
        | refuses_unsafe_mount
        | settles_late_write
        | settles_committed_timeout
        | recovers_wiped_mount
        | restores_interrupted_move
        | deletion_modes
        | managed_agent_writes,
        ...
    ].
all() ->
    [
        reconciles_trusted_mount,
        refuses_unsafe_mount,
        settles_late_write,
        settles_committed_timeout,
        recovers_wiped_mount,
        restores_interrupted_move,
        deletion_modes,
        managed_agent_writes
    ].

-doc "Pull an absent file marked by a stopped tool without committing a remote deletion during final reconcile.".
-spec restores_interrupted_move(list()) -> ok.
restores_interrupted_move(Config) ->
    Workdir = unicode:characters_to_binary(proplists:get_value(priv_dir, Config)),
    A = entry(<<"a">>, <<"/a">>, <<"keep a">>),
    B = entry(<<"b">>, <<"/b">>, <<"restore b">>),
    List = <<"/v1/memory_stores/store_fixture/memories">>,
    File = filename:join(Workdir, <<"memory/store_fixture/b">>),
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        routes => #{
            List => [
                page(<<"limit=20&view=full">>, [A, B]),
                page(<<"limit=100&view=basic">>, without_content([A, B]))
            ],
            <<List/binary, "/b">> => [reply(#{method => <<"GET">>, query => <<"view=full">>}, B)]
        }
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)), api_key => "fixture"
        }),
        try
            {ok, Mount} = anthropic_session_memory:mount(
                Client, #{workdir => Workdir, session => snapshot(null)}, #{}, fun(_) -> ok end
            ),
            try
                ok = file:delete(File),
                ok = anthropic_session_memory:restore_missing(Mount, #{
                    ref => make_ref(), deadline => infinity
                }),
                {error, enoent} = file:read_file(File),
                ok = anthropic_session_memory:reconcile(Client, Mount, final),
                {ok, <<"restore b">>} = file:read_file(File),
                ok = anthropic_https_fixture:assert_complete(Fixture)
            after
                ok = anthropic_session_memory:close(Mount, 3000)
            end
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Require remote acceptance before the Agent write or edit alters local managed bytes.".
-spec managed_agent_writes(list()) -> ok.
managed_agent_writes(Config) ->
    Workdir = unicode:characters_to_binary(proplists:get_value(priv_dir, Config)),
    List = <<"/v1/memory_stores/store_fixture/memories">>,
    Item = <<List/binary, "/note">>,
    File = filename:join(Workdir, <<"memory/store_fixture/note">>),
    Original = entry(<<"note">>, <<"/note">>, <<"original">>),
    Updated = entry(<<"note">>, <<"/note">>, <<"updated">>),
    #{<<"content_sha256">> := OriginalSha} = Original,
    #{<<"content_sha256">> := UpdatedSha} = Updated,
    #{response := Response} = Accepted = reply(#{method => <<"POST">>}, Updated),
    Conflict = Accepted#{response := Response#{status := 409, body := <<"{\"error\":{}}">>}},
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        observer => self(),
        routes => #{
            List => [
                page(<<"limit=20&view=full">>, [Original]),
                page(<<"limit=100&view=basic">>, without_content([Updated])),
                page(<<"limit=100&view=basic">>, without_content([Updated]))
            ],
            Item => [Accepted, Conflict]
        }
    }),
    RequestCount = atomics:new(1, []),
    BeforeWrite = fun(#{method := Method, path := Target} = Request, Next) ->
        _ =
            case {Method, uri_string:parse(Target)} of
                {post, #{path := Item}} ->
                    Expected =
                        case atomics:add_get(RequestCount, 1, 1) of
                            1 -> <<"original">>;
                            2 -> <<"updated">>
                        end,
                    {ok, Expected} = file:read_file(File);
                {get, #{path := List, query := <<"limit=100&view=basic">>}} ->
                    2 = atomics:get(RequestCount, 1);
                _ ->
                    ok
            end,
        Next(Request)
    end,
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)),
            api_key => "fixture",
            middleware => [BeforeWrite],
            max_retries => 0
        }),
        try
            {ok, Mount} = anthropic_session_memory:mount(
                Client, #{workdir => Workdir, session => snapshot(null)}, #{}, fun(_) -> ok end
            ),
            try
                Writer = fun(Request, Context) ->
                    anthropic_session_memory:write(Client, Mount, Request, Context)
                end,
                {ok, Workspace} = anthropic_agent_toolset:new(#{root => Workdir}, #{}, Writer),
                ok = exercise_managed_writes(Workspace, #{
                    file => File,
                    item => Item,
                    original => OriginalSha,
                    updated => UpdatedSha
                }),
                2 = atomics:get(RequestCount, 1),
                ok = anthropic_https_fixture:assert_complete(Fixture)
            after
                ok = anthropic_session_memory:close(Mount, 3000),
                {error, enoent} = file:read_file(File)
            end
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Compare exact update preconditions and leave the old local bytes intact when the second write conflicts.".
-spec exercise_managed_writes(
    anthropic_agent_toolset:workspace(),
    #{file := binary(), item := binary(), original := binary(), updated := binary()}
) -> ok.
exercise_managed_writes(Workspace, #{
    file := File, item := Item, original := OldSha, updated := NewSha
}) ->
    {ok, Registry} = anthropic_tool:registry(anthropic_agent_toolset:tools(Workspace)),
    Context = #{ref => make_ref(), deadline => infinity},
    Write = #{
        id => <<"write">>,
        name => <<"write">>,
        input => #{<<"file_path">> => File, <<"content">> => <<"updated">>}
    },
    {ok, #{content := <<"wrote 7 bytes", _/binary>>}} =
        anthropic_tool:result(Registry, Write, Context),
    ok = assert_update(Item, OldSha, <<"updated">>),
    {ok, <<"updated">>} = file:read_file(File),
    Edit = #{
        id => <<"edit">>,
        name => <<"edit">>,
        input => #{
            <<"file_path">> => File,
            <<"old_string">> => <<"updated">>,
            <<"new_string">> => <<"lost">>
        }
    },
    {ok, #{is_error := true, content := <<"edit: memory_conflict">>}} =
        anthropic_tool:result(Registry, Edit, Context),
    ok = assert_update(Item, NewSha, <<"lost">>),
    {ok, <<"updated">>} = file:read_file(File),
    ok.

-doc "Start the SDK and Cowboy explicitly so the suite also works in isolation.".
-spec init_per_suite(list()) -> list().
init_per_suite(Config) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Config.

-doc "Leave suite-wide applications available after individual tests close their Clients and listeners.".
-spec end_per_suite(list()) -> ok.
end_per_suite(_) ->
    ok.

-doc "A final reconciliation may not send DELETE when the application chooses log-only or disabled mode.".
-spec deletion_modes(list()) -> ok.
deletion_modes(Config) ->
    Workdir = unicode:characters_to_binary(proplists:get_value(priv_dir, Config)),
    Row = entry(<<"a">>, <<"/a">>, <<"original a">>),
    Full = page(<<"limit=20&view=full">>, [Row]),
    Basic = page(<<"limit=100&view=basic">>, without_content([Row])),
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        routes => #{
            <<"/v1/memory_stores/store_fixture/memories">> => [Full, Basic, Full, Basic]
        }
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)), api_key => "fixture"
        }),
        try
            check_deletion_mode(Client, Workdir, disabled),
            check_deletion_mode(Client, Workdir, log_only),
            ok = anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Check the local file remains absent until teardown and the service sees only the GETs allowed by the fixture.".
-spec check_deletion_mode(anthropic_client:client(), binary(), disabled | log_only) -> ok.
check_deletion_mode(Client, Workdir, Mode) ->
    Workspace = filename:join(Workdir, atom_to_binary(Mode)),
    ok = file:make_dir(Workspace),
    {ok, Mount} = anthropic_session_memory:mount(
        Client,
        #{workdir => Workspace, session => snapshot(null)},
        #{sync_deletions => Mode},
        fun(_) -> ok end
    ),
    try
        Path = filename:join(Workspace, <<"memory/store_fixture/a">>),
        ok = file:delete(Path),
        ok = anthropic_session_memory:reconcile(Client, Mount, final),
        {error, enoent} = file:read_file(Path),
        ok
    after
        ok = anthropic_session_memory:close(Mount, 3000)
    end.

-doc "A missing directory or an entirely wiped store triggers a fresh pull without remote DELETE requests.".
-spec recovers_wiped_mount(list()) -> ok.
recovers_wiped_mount(Config) ->
    Workdir = unicode:characters_to_binary(proplists:get_value(priv_dir, Config)),
    Root = filename:join(Workdir, <<"memory/store_fixture">>),
    A = filename:join(Root, <<"a">>),
    B = filename:join(Root, <<"b">>),
    Full = page(<<"limit=20&view=full">>, [
        entry(<<"a">>, <<"/a">>, <<"original a">>), entry(<<"b">>, <<"/b">>, <<"original b">>)
    ]),
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        routes => #{
            <<"/v1/memory_stores/store_fixture/memories">> => [Full, Full, Full]
        }
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)), api_key => "fixture"
        }),
        try
            {ok, Mount} = anthropic_session_memory:mount(
                Client, #{workdir => Workdir, session => snapshot(null)}, #{}, fun(_) -> ok end
            ),
            try
                ok = file:delete(A),
                ok = file:delete(B),
                ok = anthropic_session_memory:reconcile(Client, Mount, final),
                {ok, <<"original a">>} = file:read_file(A),
                {ok, <<"original b">>} = file:read_file(B),
                ok = file:del_dir_r(Root),
                ok = anthropic_session_memory:reconcile(Client, Mount, regular),
                {ok, <<"original a">>} = file:read_file(A),
                {ok, <<"original b">>} = file:read_file(B),
                ok = anthropic_https_fixture:assert_complete(Fixture)
            after
                ok = anthropic_session_memory:close(Mount, 3000),
                {error, enoent} = file:read_file(A)
            end
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "A late remote commit confirms the earlier local write without overwriting a newer local edit.".
-spec settles_late_write(list()) -> ok.
settles_late_write(Config) ->
    check_unacknowledged_write(Config, service_error).

-doc "Recover a committed update after a real held HTTP response exceeds the configured receive budget.".
-spec settles_committed_timeout(list()) -> ok.
settles_committed_timeout(Config) ->
    check_unacknowledged_write(Config, wire_timeout).

-doc "Leave a newer local edit intact until the service confirms the digest of an earlier write.".
-spec check_unacknowledged_write(list(), service_error | wire_timeout) -> ok.
check_unacknowledged_write(Config, Failure) ->
    Workdir = unicode:characters_to_binary(proplists:get_value(priv_dir, Config)),
    Old = entry(<<"b">>, <<"/b">>, <<"old payload">>),
    First = entry(<<"b">>, <<"/b">>, <<"first payload">>),
    Last = entry(<<"b">>, <<"/b">>, <<"newer payload">>),
    #{<<"content_sha256">> := OldSha} = Old,
    #{<<"content_sha256">> := FirstSha} = First,
    List = <<"/v1/memory_stores/store_fixture/memories">>,
    Item = <<List/binary, "/b">>,
    #{response := Response} = Ack = reply(#{method => <<"POST">>}, Last),
    {Lost, Expected, Options} =
        case Failure of
            service_error ->
                {
                    Ack#{
                        response := Response#{
                            status := 503,
                            body := <<"{\"error\":{\"message\":\"fixture timeout\"}}">>
                        }
                    },
                    {error, {http_error, #{status => 503}}},
                    #{}
                };
            wire_timeout ->
                {Ack#{response := Response#{body := <<>>, hold_open => true}}, {error, timeout}, #{
                    timeout => #{receive_ms => 300, total_ms => 2000}
                }}
        end,
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        observer => self(),
        routes => #{
            List => [
                page(<<"limit=20&view=full">>, [Old]),
                page(<<"limit=100&view=basic">>, without_content([Old])),
                page(<<"limit=100&view=basic">>, without_content([First]))
            ],
            Item => [Lost, Ack]
        }
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)),
            api_key => "fixture",
            max_retries => 0
        }),
        try
            {ok, Mount} = anthropic_session_memory:mount(
                Client, #{workdir => Workdir, session => snapshot(null)}, Options, fun(_) -> ok end
            ),
            File = filename:join(Workdir, <<"memory/store_fixture/b">>),
            try
                ok = file:write_file(File, <<"first payload">>),
                case {Expected, anthropic_session_memory:reconcile(Client, Mount, regular)} of
                    {
                        {error, {http_error, #{status := Status}}},
                        {error, {http_error, #{status := Status}}}
                    } ->
                        ok;
                    {Result, Result} ->
                        ok
                end,
                ok = assert_update(Item, OldSha, <<"first payload">>),
                ok = file:write_file(File, <<"newer payload">>),
                ok = anthropic_session_memory:reconcile(Client, Mount, regular),
                ok = assert_update(Item, FirstSha, <<"newer payload">>),
                {ok, <<"newer payload">>} = file:read_file(File),
                ok = anthropic_https_fixture:assert_complete(Fixture)
            after
                ok = anthropic_session_memory:close(Mount, 3000)
            end
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Prefer remote conflicting content and corroborate an intentional deletion with the original digest.".
-spec reconciles_trusted_mount(list()) -> ok.
reconciles_trusted_mount(Config) ->
    Workdir = unicode:characters_to_binary(proplists:get_value(priv_dir, Config)),
    A = entry(<<"a">>, <<"/a">>, <<"original a">>),
    B = entry(<<"b">>, <<"/b">>, <<"original b">>),
    Remote = entry(<<"b">>, <<"/b">>, <<"remote b">>),
    Final = entry(<<"b">>, <<"/b">>, <<"final b">>),
    #{<<"content_sha256">> := DigestA} = A,
    #{<<"content_sha256">> := DigestRemote} = Remote,
    List = <<"/v1/memory_stores/store_fixture/memories">>,
    ItemB = <<List/binary, "/b">>,
    Delete = #{method => <<"DELETE">>, query => <<"expected_content_sha256=", DigestA/binary>>},
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        observer => self(),
        routes => #{
            List => [
                page(<<"limit=20&view=full">>, [A, B]),
                page(<<"limit=100&view=basic">>, without_content([A, Remote])),
                page(<<"limit=100&view=basic">>, without_content([A, Remote]))
            ],
            <<List/binary, "/a">> => [reply(Delete, #{})],
            ItemB => [
                reply(#{method => <<"GET">>, query => <<"view=full">>}, Remote),
                reply(#{method => <<"POST">>}, Final)
            ]
        }
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)), api_key => "fixture"
        }),
        try
            exercise_merge(Client, Workdir, ItemB, DigestRemote),
            false = anthropic_client:is_closed(Client),
            ok = anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Check initial bytes, a merge conflict, delayed deletion and refusal to sync an untrusted marker.".
-spec exercise_merge(anthropic_client:client(), binary(), binary(), binary()) -> ok.
exercise_merge(Client, Workdir, ItemB, DigestRemote) ->
    Root = filename:join(Workdir, <<"memory/store_fixture">>),
    Params = #{workdir => Workdir, session => snapshot(null)},
    {ok, Mount} = anthropic_session_memory:mount(Client, Params, #{}, fun(_) -> ok end),
    A = filename:join(Root, <<"a">>),
    B = filename:join(Root, <<"b">>),
    try
        {ok, [#{path := Root, read_only := false}]} = anthropic_session_memory:roots(Mount),
        {ok, <<"original a">>} = file:read_file(A),
        {ok, <<"original b">>} = file:read_file(B),
        ok = file:delete(A),
        ok = file:write_file(B, <<"local conflicting b">>),
        ok = anthropic_session_memory:reconcile(Client, Mount, regular),
        {ok, <<"remote b">>} = file:read_file(B),
        ok = file:write_file(B, <<"final b">>),
        ok = anthropic_session_memory:reconcile(Client, Mount, final),
        ok = assert_update(ItemB, DigestRemote, <<"final b">>),
        Marker = filename:join(Root, <<".anthropic-memory-store">>),
        {ok, OriginalMarker} = file:read_file(Marker),
        ok = file:write_file(Marker, <<"wrong-store">>),
        {error, untrusted_mount} = anthropic_session_memory:reconcile(Client, Mount, flush),
        {error, cleanup_unconfirmed} = anthropic_session_memory:close(Mount, 3000),
        {ok, <<"final b">>} = file:read_file(B),
        ok = file:write_file(Marker, OriginalMarker),
        ok
    after
        ok = anthropic_session_memory:close(Mount, 3000),
        ok = anthropic_session_memory:close(Mount, 3000),
        {error, enoent} = file:read_file(B)
    end.

-doc "Verify that the update contains the exact precondition as observed on the wire.".
-spec assert_update(binary(), binary(), binary()) -> ok.
assert_update(Path, Digest, Content) ->
    receive
        {fixture_request, _, #{method := <<"POST">>, path := Path, body := Bytes}} ->
            #{
                <<"content">> := Content,
                <<"precondition">> := #{
                    <<"type">> := <<"content_sha256">>, <<"content_sha256">> := Digest
                }
            } = json:decode(Bytes),
            ok
    after 1000 ->
        ct:fail(missing_memory_update)
    end.

-doc "Refuse to mount outside a trusted workdir or replace an existing application directory.".
-spec refuses_unsafe_mount(list()) -> ok.
refuses_unsafe_mount(Config) ->
    Workdir = unicode:characters_to_binary(proplists:get_value(priv_dir, Config)),
    Existing = filename:join(Workdir, <<"existing">>),
    ok = file:make_dir(Existing),
    Marker = filename:join(Existing, <<"application">>),
    ok = file:write_file(Marker, <<"preserve">>),
    Fixture = anthropic_https_fixture:start(#{plain_http => true, routes => #{}}),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)), api_key => "fixture"
        }),
        try
            Owner = self(),
            {error, unsafe_mount} = anthropic_session_memory:mount(
                Client,
                #{
                    workdir => Workdir, session => snapshot(<<"/outside-workspace">>)
                },
                #{},
                fun(_) ->
                    Owner ! unexpected_mount,
                    ok
                end
            ),
            receive
                unexpected_mount -> ct:fail(guard_created_for_unsafe_path)
            after 0 -> ok
            end,
            {error, {mount_failed, #{reason := existing_mount, cleanup := ok}}} =
                anthropic_session_memory:mount(
                    Client,
                    #{
                        workdir => Workdir, session => snapshot(Existing)
                    },
                    #{},
                    fun(_) -> ok end
                ),
            {ok, <<"preserve">>} = file:read_file(Marker),
            ok = anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Build a single attached memory-store resource with an explicit or default mount.".
-spec snapshot(binary() | null) -> #{binary() => json:decode_value()}.
snapshot(Path) ->
    #{
        <<"resources">> => [
            #{
                <<"type">> => <<"memory_store">>,
                <<"memory_store_id">> => <<"store_fixture">>,
                <<"mount_path">> => Path,
                <<"access">> => <<"read_write">>
            }
        ]
    }.

-doc "Return a fixture record whose wire digest matches its actual bytes.".
-spec entry(<<_:8>> | <<_:32>>, <<_:16>> | <<_:40>>, <<_:48, _:_*8>>) -> fixture_record().
entry(Id, Path, Content) ->
    #{
        <<"type">> => <<"memory">>,
        <<"id">> => Id,
        <<"path">> => Path,
        <<"content_sha256">> => binary:encode_hex(crypto:hash(sha256, Content), lowercase),
        <<"content">> => Content
    }.

-doc "Omit bytes for the basic-view records.".
-spec without_content([fixture_record(), ...]) -> [fixture_record()].
without_content(Records) ->
    [maps:remove(<<"content">>, Record) || Record <- Records].

-doc "Respond with a terminal page and check the total query observed by Cowboy.".
-spec page(<<_:128, _:_*16>>, [fixture_record()]) ->
    #{
        expect := #{method := <<_:24, _:_*8>>, query => nonempty_binary()},
        response := #{status := 200, headers := #{<<_:96>> => <<_:128>>}, body := binary()}
    }.
page(Query, Values) ->
    reply(#{method => <<"GET">>, query => Query}, #{<<"data">> => Values, <<"next_page">> => null}).

-doc "Build a route assertion for the provided method and query.".
-spec reply(expected(), #{binary() => json:encode_value()}) -> response().
reply(Expect, Value) ->
    #{
        expect => Expect,
        response => #{
            status => 200,
            headers => #{<<"content-type">> => <<"application/json">>},
            body => iolist_to_binary(json:encode(Value))
        }
    }.
