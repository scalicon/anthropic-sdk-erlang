%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_skill_archive_SUITE).

-moduledoc "Check bounded archive decoding and confinement before installing a managed skill.".

-export([
    all/0,
    zip_bundle/1,
    tar_bundle/1,
    session_installation/1,
    installation_by_session_id/1,
    workspace_skills/1,
    restore_previous_destination/1
]).

-doc "Verify supported archive containers against local fixture bytes.".
-spec all() ->
    [
        zip_bundle
        | tar_bundle
        | session_installation
        | installation_by_session_id
        | workspace_skills
        | restore_previous_destination,
        ...
    ].
all() ->
    [
        zip_bundle,
        tar_bundle,
        session_installation,
        installation_by_session_id,
        workspace_skills,
        restore_previous_destination
    ].

-doc "Restore the first owned installation when the second stage disappears before its rename.".
-spec restore_previous_destination(list()) -> ok.
restore_previous_destination(Config) ->
    Root = filename:join(
        unicode:characters_to_binary(proplists:get_value(priv_dir, Config)), <<"rollback">>
    ),
    ok = file:make_dir(Root),
    {ok, Guard} = gen_server:start(
        anthropic_session_skills, {self(), Root, atomics:new(1, [])}, []
    ),
    try
        {ok, First} = gen_server:call(Guard, prepare),
        #{path := FirstPath} = anthropic_file_store:root_info(First),
        ok = file:write_file(filename:join(FirstPath, <<"SKILL.md">>), <<"original">>),
        {ok, Destination} = gen_server:call(Guard, {commit, FirstPath, <<"preserved">>}),
        {ok, Second} = gen_server:call(Guard, prepare),
        #{path := SecondPath} = anthropic_file_store:root_info(Second),
        ok = file:del_dir(SecondPath),
        {error, enoent} = gen_server:call(Guard, {commit, SecondPath, <<"preserved">>}),
        {ok, <<"original">>} = file:read_file(filename:join(Destination, <<"SKILL.md">>)),
        {ok, ["preserved"]} = file:list_dir(filename:join(Root, <<"skills">>)),
        ok
    after
        ok = gen_server:call(Guard, close)
    end.

-doc "Install Skills through the public workspace, leave a borrowed file intact, and avoid repeated setup requests.".
-spec workspace_skills(list()) -> ok.
workspace_skills(Config) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Root = unicode:characters_to_binary(proplists:get_value(priv_dir, Config)),
    Existing = filename:join(Root, <<"skills/existing.txt">>),
    ok = filelib:ensure_dir(Existing),
    ok = file:write_file(Existing, <<"borrowed">>),
    {ok, Before} = file:list_dir(filename:join(Root, <<"skills">>)),
    {ok, {_, Archive}} = zip:create("fixture.zip", [{"workspace/SKILL.md", <<"installed">>}], [
        memory
    ]),
    {ok, {_, Update}} = zip:create("fixture.zip", [{"workspace/SKILL.md", <<"replacement">>}], [
        memory
    ]),
    Session = #{
        <<"agent">> => #{
            <<"skills">> => [
                #{<<"skill_id">> => <<"work">>, <<"version">> => <<"latest">>},
                #{<<"skill_id">> => <<"update">>, <<"version">> => <<"latest">>}
            ]
        }
    },
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        routes => #{
            <<"/v1/skills/work/versions/latest">> => [
                skill_reply(
                    <<"application/json">>, <<"{\"id\":\"resolved\",\"name\":\"workspace\"}">>
                )
            ],
            <<"/v1/skills/work/versions/resolved/content">> => [
                skill_reply(<<"application/zip">>, Archive)
            ],
            <<"/v1/skills/update/versions/latest">> => [
                skill_reply(
                    <<"application/json">>, <<"{\"id\":\"resolved\",\"name\":\"workspace\"}">>
                )
            ],
            <<"/v1/skills/update/versions/resolved/content">> => [
                skill_reply(<<"application/zip">>, Update)
            ]
        }
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)), api_key => "fixture"
        }),
        try
            {ok, Workspace} = anthropic_agent_toolset:new(#{root => Root}, #{}),
            {ok, Workspace, []} = anthropic_agent_toolset:setup_skills(Workspace, #{
                session => Session
            }),
            {ok, Workspace, []} = anthropic_agent_toolset:setup_skills(Workspace, #{
                client => Client
            }),
            Setup = #{client => Client, session => Session, session_id => <<"unused">>},
            {ok, Prepared, []} = anthropic_agent_toolset:setup_skills(Workspace, Setup),
            SkillFile = <<"skills/workspace/SKILL.md">>,
            try
                {ok, Prepared, []} = anthropic_agent_toolset:setup_skills(Prepared, Setup),
                {ok, Registry} = anthropic_tool:registry(anthropic_agent_toolset:tools(Prepared)),
                {ok, #{content := <<"replacement">>}} = anthropic_tool:result(
                    Registry,
                    #{
                        id => <<"file">>,
                        name => <<"read">>,
                        input => #{<<"file_path">> => SkillFile}
                    },
                    #{ref => make_ref(), deadline => infinity}
                ),
                ok = anthropic_https_fixture:assert_complete(Fixture)
            after
                ok = anthropic_agent_toolset:close(Prepared)
            end,
            ok = anthropic_agent_toolset:close(Prepared),
            {ok, After} = file:list_dir(filename:join(Root, <<"skills">>)),
            BeforePaths = lists:sort(Before),
            BeforePaths = lists:sort(After),
            {error, enoent} = file:read_file(filename:join(Root, SkillFile)),
            {ok, <<"borrowed">>} = file:read_file(Existing),
            false = anthropic_client:is_closed(Client),
            ok
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Retrieve the deprecated Session ID and install its exact resolved skill version with confirmed cleanup.".
-spec installation_by_session_id(list()) -> ok.
installation_by_session_id(Config) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Root = unicode:characters_to_binary(proplists:get_value(priv_dir, Config)),
    {ok, {_, Archive}} = zip:create("fixture.zip", [{"by-id/SKILL.md", <<"managed">>}], [memory]),
    Skill = #{<<"skill_id">> => <<"skill_id">>, <<"version">> => <<"alias">>},
    Session = iolist_to_binary(json:encode(#{<<"agent">> => #{<<"skills">> => [Skill]}})),
    Routes = #{
        <<"/v1/sessions/session_by_id">> => [skill_reply(<<"application/json">>, Session)],
        <<"/v1/skills/skill_id/versions/alias">> => [
            skill_reply(<<"application/json">>, <<"{\"id\":\"resolved\",\"name\":\"by-id\"}">>)
        ],
        <<"/v1/skills/skill_id/versions/resolved/content">> => [
            skill_reply(<<"application/zip">>, Archive)
        ]
    },
    Fixture = anthropic_https_fixture:start(#{plain_http => true, routes => Routes}),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)), api_key => "fixture"
        }),
        try
            {ok, Install, []} = anthropic_session_skills:download(
                Client, #{workdir => Root, session_id => <<"session_by_id">>}, #{}
            ),
            Owned = filename:join(Root, <<"skills/by-id">>),
            File = filename:join(Owned, <<"SKILL.md">>),
            try
                {ok, [Owned]} = anthropic_session_skills:directories(Install),
                {ok, <<"managed">>} = file:read_file(File),
                ok
            after
                ok = anthropic_session_skills:close(Install)
            end,
            {error, enoent} = file:read_file(File),
            false = anthropic_client:is_closed(Client),
            ok = anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Serve a single successful skill lookup or download with its observed media type.".
-spec skill_reply(<<_:64, _:_*8>>, binary()) ->
    #{
        expect := #{method := <<_:24>>},
        response := #{status := 200, headers := #{<<_:96>> := <<_:64, _:_*8>>}, body := binary()}
    }.
skill_reply(Type, Body) ->
    #{
        expect => #{method => <<"GET">>},
        response => #{
            status => 200, headers => #{<<"content-type">> => Type}, body => Body
        }
    }.

-doc "Resolve the concrete skill version, install its archive and release the directory when the owner dies.".
-spec session_installation(list()) -> ok.
session_installation(Config) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    {ok, {_, Zip}} = zip:create(
        "fixture.zip", [{"bundle/SKILL.md", <<"fixture skill">>}, {"bundle/empty/", <<>>}], [memory]
    ),
    Root = unicode:characters_to_binary(proplists:get_value(priv_dir, Config)),
    Reply = fun(Status, Content, Bytes) ->
        #{
            expect => #{method => <<"GET">>},
            response => #{
                status => Status, headers => #{<<"content-type">> => Content}, body => Bytes
            }
        }
    end,
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        routes => #{
            <<"/v1/skills/first/versions/latest">> => [
                Reply(200, <<"application/json">>, <<"{\"id\":\"resolved\",\"name\":\"bundle\"}">>)
            ],
            <<"/v1/skills/first/versions/resolved/content">> => [
                Reply(200, <<"application/zip">>, Zip)
            ],
            <<"/v1/skills/missing/versions/latest">> => [
                Reply(
                    404, <<"application/json">>, <<"{\"error\":{\"message\":\"fixture missing\"}}">>
                )
            ]
        }
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)), api_key => "fixture"
        }),
        try
            install_with_owner(Client, Root),
            false = anthropic_client:is_closed(Client),
            ok = anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Verify first-version selection, partial success and owner-triggered cleanup of only the created directory.".
-spec install_with_owner(anthropic_client:client(), binary()) -> ok.
install_with_owner(Client, Root) ->
    Tester = self(),
    First = #{<<"skill_id">> => <<"first">>, <<"version">> => <<"latest">>},
    Duplicate = First#{<<"version">> := <<"unused">>},
    Missing = #{<<"skill_id">> => <<"missing">>, <<"version">> => <<"latest">>},
    Session = #{
        <<"agent">> => #{
            <<"skills">> => [First],
            <<"multiagent">> => #{
                <<"type">> => <<"coordinator">>,
                <<"agents">> => [
                    #{<<"type">> => <<"agent">>, <<"skills">> => [Duplicate, Missing]}
                ]
            }
        }
    },
    Owned = filename:join(Root, <<"skills/bundle">>),
    {Owner, Monitor} = spawn_monitor(fun() ->
        Result = anthropic_session_skills:download(
            Client, #{workdir => Root, session => Session}, #{}
        ),
        Tester ! {installed, Result},
        receive
            stop -> ok
        end
    end),
    try
        Installation =
            receive
                {installed,
                    {ok, Handle, [
                        #{skill_id := <<"missing">>, reason := {http_error, #{status := 404}}}
                    ]}} ->
                    Handle;
                {installed, Unexpected} ->
                    ct:fail({unexpected_installation, Unexpected})
            after 5000 -> ct:fail(installation_timeout)
            end,
        {ok, [Owned]} = anthropic_session_skills:directories(Installation),
        {ok, <<"fixture skill">>} = file:read_file(filename:join(Owned, <<"SKILL.md">>)),
        {ok, []} = file:list_dir(filename:join(Owned, <<"empty">>)),
        ok = file:write_file(filename:join(Root, <<"skills/borrowed">>), <<"retain">>),
        _ = exit(Owner, kill),
        receive
            {'DOWN', Monitor, process, Owner, killed} -> ok
        after 1000 -> ct:fail(owner_alive)
        end,
        ok = await_directory(Owned, erlang:monotonic_time(millisecond) + 2000),
        ok = anthropic_session_skills:close(Installation),
        ok = anthropic_session_skills:close(Installation),
        {ok, <<"retain">>} = file:read_file(filename:join(Root, <<"skills/borrowed">>)),
        ok
    after
        _ = exit(Owner, kill)
    end.

-doc "Check filesystem cleanup with a deadline and report a non-missing directory after the bound.".
-spec await_directory(binary(), integer()) -> ok.
await_directory(Path, Deadline) ->
    case file:read_link_info(Path) of
        {error, enoent} ->
            ok;
        {ok, _} ->
            case erlang:monotonic_time(millisecond) < Deadline of
                true -> receive
                    after 10 -> await_directory(Path, Deadline)
                    end;
                false -> ct:fail(directory_not_released)
            end;
        Error ->
            ct:fail({directory_cleanup, Error})
    end.

-doc "Remove a common wrapper, preserve the content bytes, and reject unsafe names and oversized output.".
-spec zip_bundle(list()) -> ok.
zip_bundle(_) ->
    Payload = binary:copy(<<"notes\n">>, 500),
    {ok, {_, Archive}} = zip:create(
        "fixture.zip",
        [
            {"skill/SKILL.md", Payload}, {"skill/scripts/fixture.txt", <<"example">>}
        ],
        [memory]
    ),
    Limits = #{max_entries => 4, max_unpacked_bytes => 4096},
    {ok, [
        #{path := [<<"SKILL.md">>], bytes := Payload, executable := false},
        #{path := [<<"scripts">>, <<"fixture.txt">>], bytes := <<"example">>}
    ]} = anthropic_skill_archive:read(Archive, Limits),
    {error, archive_limit} = anthropic_skill_archive:read(Archive, Limits#{
        max_unpacked_bytes := 2048
    }),
    {error, archive_limit} = anthropic_skill_archive:read(Archive, Limits#{max_entries := 1}),
    {ok, {_, Unsafe}} = zip:create("unsafe.zip", [{"skill/../outside", <<"fixture">>}], [memory]),
    {error, invalid_archive_path} = anthropic_skill_archive:read(Unsafe, Limits),
    {error, invalid_archive} = anthropic_skill_archive:read(binary:part(Archive, 0, 30), Limits),
    ok.

-doc "Read matching raw TAR and gzip payloads while rejecting unsupported compression formats.".
-spec tar_bundle(list()) -> ok.
tar_bundle(Config) ->
    Directory = proplists:get_value(priv_dir, Config),
    Path = filename:join(Directory, "fixture.tar"),
    Empty = filename:join(Directory, "empty"),
    ok = file:make_dir(Empty),
    ok = erl_tar:create(Path, [{"skill/SKILL.md", <<"fixture">>}, {"skill/empty", Empty}]),
    {ok, Archive} = file:read_file(Path),
    Limits = #{max_entries => 4, max_unpacked_bytes => 4096},
    {ok, [
        #{path := [<<"empty">>], kind := directory},
        #{path := [<<"SKILL.md">>], bytes := <<"fixture">>, executable := false}
    ]} =
        anthropic_skill_archive:read(Archive, Limits),
    {ok, [#{kind := directory}, #{path := [<<"SKILL.md">>], bytes := <<"fixture">>}]} =
        anthropic_skill_archive:read(zlib:gzip(Archive), Limits),
    {error, unsupported_archive} = anthropic_skill_archive:read(<<"BZh", 0>>, Limits),
    {error, unsupported_archive} = anthropic_skill_archive:read(<<253, "7zXZ", 0>>, Limits),
    ok.
