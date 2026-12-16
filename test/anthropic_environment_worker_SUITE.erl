%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_environment_worker_SUITE).

-moduledoc "Verify first lease heartbeat, work ownership and owner-scoped credentials.".

-export([
    all/0,
    refused_claim/1,
    expired_initial_heartbeat/1,
    cancel_pending_heartbeat/1,
    deferred_tool_factory/1,
    terminated_session/1,
    lease_lost_during_publication/1,
    lease_lost_during_installation/1
]).

-doc "Return the local worker contract tests.".
-spec all() ->
    [
        refused_claim
        | expired_initial_heartbeat
        | cancel_pending_heartbeat
        | deferred_tool_factory
        | terminated_session
        | lease_lost_during_publication
        | lease_lost_during_installation,
        ...
    ].
all() ->
    [
        refused_claim,
        expired_initial_heartbeat,
        cancel_pending_heartbeat,
        deferred_tool_factory,
        terminated_session,
        lease_lost_during_publication,
        lease_lost_during_installation
    ].

-doc "Release partially prepared Skill and memory workspaces when the service replaces the lease.".
-spec lease_lost_during_installation(list()) -> ok.
lease_lost_during_installation(Config) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Directory = unicode:characters_to_binary(proplists:get_value(priv_dir, Config)),
    ok = check_lease_installation(Directory, skill),
    ok = check_lease_installation(Directory, memory),
    ok = check_lease_installation(Directory, memory_sync).

-doc "Use the same controlled heartbeat replacement with different held setup requests.".
-spec check_lease_installation(binary(), skill | memory | memory_sync) -> ok.
check_lease_installation(Directory, Kind) ->
    Heartbeat = <<"/v1/environments/env_fixture/work/item_fixture/heartbeat">>,
    #{installed := File, download := Download, routes := Routes} =
        Scenario = installation_routes(Kind),
    Ttl =
        case Kind of
            memory_sync -> 12;
            _ -> 6
        end,
    Observer = self(),
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        observer => Observer,
        routes => Routes#{
            Heartbeat => [
                lease_reply(<<"POST">>, 200, #{
                    <<"lease_extended">> => true,
                    <<"ttl_seconds">> => Ttl,
                    <<"last_heartbeat">> => <<"issued">>
                }),
                lease_reply(<<"POST">>, 412, #{})
            ]
        }
    }),
    Counter = atomics:new(1, []),
    Gate = fun(#{method := Method, path := Target} = Request, Next) ->
        case {Method, uri_string:parse(Target)} of
            {post, #{path := Heartbeat}} ->
                case atomics:add_get(Counter, 1, 1) of
                    2 ->
                        Observer ! {awaiting_lease_replacement, self()},
                        receive
                            replace_lease -> ok
                        after 5000 -> ct:fail(missing_lease_release)
                        end;
                    _ ->
                        ok
                end;
            _ ->
                ok
        end,
        Next(Request)
    end,
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)),
            api_key => "fixture",
            middleware => [Gate]
        }),
        try
            assert_installation_revoked(Client, #{
                directory => Directory,
                installed => filename:join(Directory, File),
                download => Download,
                stream => maps:get(stream, Scenario, undefined)
            }),
            false = anthropic_client:is_closed(Client),
            ok = anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-type installation_scenario() :: #{
    installed := binary(),
    download := binary(),
    routes := anthropic_https_fixture:routes(),
    stream => binary()
}.

-doc "Prepare a valid first installation and hold the remote response for the second.".
-spec installation_routes(skill | memory | memory_sync) -> installation_scenario().
installation_routes(skill) ->
    Download = <<"/v1/skills/second/versions/v2/content">>,
    {ok, {_, Archive}} = zip:create("fixture.zip", [{"installed/SKILL.md", <<"installed">>}], [
        memory
    ]),
    Snapshot = #{
        <<"id">> => <<"session_fixture">>,
        <<"status">> => <<"running">>,
        <<"agent">> => #{
            <<"skills">> => [
                #{<<"skill_id">> => <<"first">>, <<"version">> => <<"latest">>},
                #{<<"skill_id">> => <<"second">>, <<"version">> => <<"latest">>}
            ]
        }
    },
    #{
        installed => <<"skills/installed/SKILL.md">>,
        download => Download,
        routes => #{
            <<"/v1/sessions/session_fixture">> => [lease_reply(<<"GET">>, 200, Snapshot)],
            <<"/v1/skills/first/versions/latest">> => [
                lease_reply(<<"GET">>, 200, #{<<"id">> => <<"v1">>, <<"name">> => <<"installed">>})
            ],
            <<"/v1/skills/second/versions/latest">> => [
                lease_reply(<<"GET">>, 200, #{<<"id">> => <<"v2">>, <<"name">> => <<"unfinished">>})
            ],
            <<"/v1/skills/first/versions/v1/content">> => [
                #{
                    expect => #{method => <<"GET">>},
                    response => #{
                        status => 200,
                        body => Archive,
                        headers => #{<<"content-type">> => <<"application/zip">>}
                    }
                }
            ],
            Download => [hold_installation(<<"application/zip">>)]
        }
    };
installation_routes(Kind) ->
    Entry = #{
        <<"type">> => <<"memory">>,
        <<"id">> => <<"fixture-record">>,
        <<"path">> => <<"/note">>,
        <<"content">> => <<"installed">>,
        <<"content_sha256">> => binary:encode_hex(crypto:hash(sha256, <<"installed">>), lowercase)
    },
    Stores =
        case Kind of
            memory -> [<<"first">>, <<"second">>];
            memory_sync -> [<<"first">>]
        end,
    Snapshot = #{
        <<"id">> => <<"session_fixture">>,
        <<"status">> => <<"running">>,
        <<"agent">> => #{},
        <<"resources">> => [
            #{
                <<"type">> => <<"memory_store">>,
                <<"memory_store_id">> => Store,
                <<"access">> => <<"read_only">>
            }
         || Store <- Stores
        ]
    },
    Initial = lease_reply(<<"GET">>, 200, #{<<"data">> => [Entry], <<"next_page">> => null}),
    memory_installation_routes(Kind, Snapshot, Initial).

-doc "Hold either a second initial mount or a later periodic reconciliation of the first mount.".
-spec memory_installation_routes(
    memory | memory_sync,
    #{binary() => json:encode_value()},
    anthropic_https_fixture:step()
) -> installation_scenario().
memory_installation_routes(memory, Snapshot, Initial) ->
    Download = <<"/v1/memory_stores/second/memories">>,
    #{
        installed => <<"memory/first/note">>,
        download => Download,
        routes => #{
            <<"/v1/sessions/session_fixture">> => [lease_reply(<<"GET">>, 200, Snapshot)],
            <<"/v1/memory_stores/first/memories">> => [Initial],
            Download => [hold_installation(<<"application/json">>)]
        }
    };
memory_installation_routes(memory_sync, Snapshot, Initial) ->
    Path = <<"/v1/sessions/session_fixture">>,
    Events = <<Path/binary, "/events">>,
    Stream = <<Events/binary, "/stream">>,
    Download = <<"/v1/memory_stores/first/memories">>,
    Status = lease_reply(<<"GET">>, 200, Snapshot),
    #{response := Held} = hold_installation(<<"text/event-stream">>),
    Event = #{
        <<"id">> => <<"denied">>,
        <<"type">> => <<"agent.tool_use">>,
        <<"name">> => <<"fixture">>,
        <<"input">> => #{},
        <<"evaluated_permission">> => <<"deny">>
    },
    #{
        installed => <<"memory/first/note">>,
        download => Download,
        stream => Stream,
        routes => #{
            Path => [Status, Status],
            Download => [Initial, hold_installation(<<"application/json">>)],
            Events => [lease_reply(<<"GET">>, 200, #{<<"data">> => [], <<"next_page">> => null})],
            Stream => [
                #{
                    expect => #{method => <<"GET">>},
                    response => Held#{
                        continuation => iolist_to_binary([
                            <<"data: ">>, json:encode(Event), <<"\n\n">>
                        ])
                    }
                }
            ]
        }
    }.

-doc "Send headers while leaving the response entity open until the SDK cancels the installation.".
-spec hold_installation(<<_:64, _:_*8>>) ->
    #{
        expect := #{method := <<_:24>>},
        response := #{
            status := 200,
            headers := #{<<_:96>> := <<_:64, _:_*8>>},
            body := <<>>,
            hold_open := true
        }
    }.
hold_installation(ContentType) ->
    #{
        expect => #{method => <<"GET">>},
        response => #{
            status => 200,
            headers => #{<<"content-type">> => ContentType},
            body => <<>>,
            hold_open => true
        }
    }.

-doc "Order lease replacement after actual archive download admission, then verify local and wire cleanup.".
-spec assert_installation_revoked(anthropic_client:client(), #{
    directory := binary(),
    installed := binary(),
    download := binary(),
    stream := binary() | undefined
}) -> ok.
assert_installation_revoked(Client, #{
    directory := Directory, installed := File, download := Download, stream := Stream
}) ->
    {Pid, Monitor} = spawn_monitor(fun() ->
        {ok, Worker} = anthropic_client_beta_environments_work:worker(Client, #{
            environment_id => <<"env_fixture">>,
            environment_key => <<"fixture-work-key">>,
            workdir => Directory,
            memory_sync_interval => 5000
        }),
        try
            {error, lease_lost} = anthropic_environment_worker:handle_item(Worker, #{
                work_id => <<"item_fixture">>,
                session_id => <<"session_fixture">>,
                environment_id => <<"env_fixture">>,
                work_secret => base64:encode(
                    <<"{\"sessions_token\":\"fixture-session-token\"}">>,
                    #{mode => urlsafe, padding => false}
                )
            })
        after
            ok = anthropic_environment_worker:close(Worker)
        end
    end),
    try
        Peer = held_workspace_request(Download, Stream),
        {ok, <<"installed">>} = file:read_file(File),
        PeerMonitor = monitor(process, Peer),
        receive
            {awaiting_lease_replacement, Callback} -> Callback ! replace_lease
        after 5000 ->
            ct:fail(missing_lease_renewal)
        end,
        receive
            {'DOWN', Monitor, process, Pid, normal} -> ok;
            {'DOWN', Monitor, process, Pid, Reason} -> ct:fail({worker_failed, Reason})
        after 7000 ->
            ct:fail(worker_cleanup_unconfirmed)
        end,
        {error, enoent} = file:read_file(File),
        receive
            {'DOWN', PeerMonitor, process, Peer, _} -> ok
        after 1000 -> ct:fail(archive_peer_still_open)
        end
    after
        exit(Pid, kill)
    end.

-doc "Wait for a held setup request, or release one Session dispatch after the configured sync interval.".
-spec held_workspace_request(binary(), binary() | undefined) -> pid().
held_workspace_request(Download, undefined) ->
    receive
        {fixture_request, _, #{path := Download, connection := Connection}} -> Connection
    after 5000 ->
        ct:fail(missing_second_setup_request)
    end;
held_workspace_request(Download, Stream) ->
    receive
        {fixture_request, Handler, #{path := Stream}} ->
            _ = erlang:send_after(5100, Handler, fixture_continue)
    after 5000 ->
        ct:fail(missing_memory_session_stream)
    end,
    receive
        {fixture_request, _, #{
            path := Download, query := <<"limit=100&view=basic">>, connection := Connection
        }} ->
            Connection
    after 8000 ->
        ct:fail(missing_periodic_memory_request)
    end.

-doc "Cancel a retried result at lease replacement and confirm the Session's stream and transport have exited.".
-spec lease_lost_during_publication(list()) -> ok.
lease_lost_during_publication(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Environment = <<"env_fixture">>,
    Work = <<"item_fixture">>,
    Session = <<"session_fixture">>,
    Heartbeat = <<"/v1/environments/", Environment/binary, "/work/", Work/binary, "/heartbeat">>,
    Path = <<"/v1/sessions/", Session/binary>>,
    Events = <<Path/binary, "/events">>,
    Stream = <<Events/binary, "/stream">>,
    Gate = atomics:new(2, []),
    SessionBody = #{<<"id">> => Session, <<"status">> => <<"running">>},
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        observer => self(),
        routes => #{
            Heartbeat => [
                lease_reply(<<"POST">>, 200, #{
                    <<"lease_extended">> => true,
                    <<"ttl_seconds">> => 6,
                    <<"last_heartbeat">> => <<"issued">>
                }),
                lease_reply(<<"POST">>, 412, #{})
            ],
            Path => [
                lease_reply(<<"GET">>, 200, SessionBody), lease_reply(<<"GET">>, 200, SessionBody)
            ],
            Events => [
                lease_reply(<<"GET">>, 200, #{<<"data">> => [], <<"next_page">> => null}),
                lease_reply(<<"POST">>, 503, #{}),
                #{
                    expect => #{method => <<"POST">>},
                    response => #{
                        status => 200,
                        headers => #{<<"content-type">> => <<"application/json">>},
                        body => <<>>,
                        hold_open => true
                    }
                }
            ],
            Stream => [lease_stream()]
        }
    }),
    Watch = fun(#{method := Method, path := Target, retries_taken := Retries} = Request, Next) ->
        case {Method, uri_string:parse(Target)} of
            {post, #{path := Heartbeat}} ->
                case atomics:add_get(Gate, 1, 1) of
                    2 -> await_memory_flush(Gate, erlang:monotonic_time(millisecond) + 2000);
                    _ -> ok
                end;
            {post, #{path := Events}} when Retries =:= 1 -> ok = atomics:put(Gate, 2, 1);
            _ ->
                ok
        end,
        Next(Request)
    end,
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)),
            api_key => "fixture",
            middleware => [Watch]
        }),
        try
            {ok, Tool} = anthropic_tool:new(
                #{name => <<"fixture">>, input_schema => #{}},
                fun(_, _) -> {ok, <<"observed result">>} end
            ),
            {ok, Worker} = anthropic_client_beta_environments_work:worker(Client, #{
                environment_id => Environment,
                environment_key => <<"fixture-work-key">>,
                tools => [Tool]
            }),
            try
                {error, lease_lost} = anthropic_environment_worker:handle_item(Worker, #{
                    work_id => Work,
                    session_id => Session,
                    environment_id => Environment,
                    work_secret => base64:encode(
                        <<"{\"sessions_token\":\"fixture-session-token\"}">>,
                        #{mode => urlsafe, padding => false}
                    )
                }),
                ok = assert_closed_publication(Events, Stream),
                false = anthropic_client:is_closed(Client),
                ok = anthropic_https_fixture:assert_complete(Fixture)
            after
                ok = anthropic_environment_worker:close(Worker)
            end
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Return a deterministic JSON reply for the lease or Session request.".
-spec lease_reply(
    <<_:24, _:_*8>>,
    200 | 412 | 503,
    #{binary() => json:encode_value()}
) ->
    #{
        expect := #{method := <<_:24, _:_*8>>},
        response := #{
            status := 200 | 412 | 503, headers := #{<<_:96>> := <<_:128>>}, body := binary()
        }
    }.
lease_reply(Method, Status, Body) ->
    #{
        expect => #{method => Method},
        response => #{
            status => Status,
            headers => #{<<"content-type">> => <<"application/json">>},
            body => iolist_to_binary(json:encode(Body))
        }
    }.

-doc "Keep SSE open after the server asks for the custom tool result.".
-spec lease_stream() ->
    #{
        expect := #{method := binary()},
        response := #{
            status := 200, headers := #{binary() => binary()}, body := binary(), hold_open := true
        }
    }.
lease_stream() ->
    Frames = [
        #{
            id => <<"call">>,
            type => <<"agent.custom_tool_use">>,
            name => <<"fixture">>,
            input => #{}
        },
        #{
            id => <<"wait">>,
            type => <<"session.status_idle">>,
            stop_reason => #{type => <<"requires_action">>, event_ids => [<<"call">>]}
        }
    ],
    #{
        expect => #{method => <<"GET">>},
        response => #{
            status => 200,
            headers => #{<<"content-type">> => <<"text/event-stream">>},
            hold_open => true,
            body => iolist_to_binary(
                [[<<"data: ">>, json:encode(Event), <<"\n\n">>] || Event <- Frames]
            )
        }
    }.

-doc "Observe exact result bodies on the original and retried request and prove the held connections closed.".
-spec assert_closed_publication(nonempty_binary(), nonempty_binary()) -> ok.
assert_closed_publication(Events, Stream) ->
    Peer = observation_connection(<<"GET">>, Stream),
    _ = observation_connection(<<"POST">>, Events),
    Attempt = observation_connection(<<"POST">>, Events),
    ok = wait_for_peer_exit(Peer),
    ok = wait_for_peer_exit(Attempt),
    ok.

-doc "Observe the fixture peer closing before any listener or Client teardown can mask an SDK leak.".
-spec wait_for_peer_exit(pid()) -> ok.
wait_for_peer_exit(Pid) ->
    Ref = monitor(process, Pid),
    receive
        {'DOWN', Ref, process, Pid, _} -> ok
    after 1500 -> ct:fail(sdk_left_fixture_peer_open)
    end.

-doc "Read one wire capture with a response endpoint and check the custom result identity on POST.".
-spec observation_connection(binary(), binary()) -> pid().
observation_connection(Method, Path) ->
    receive
        {fixture_request, _, #{method := Method, path := Path, connection := Pid, body := Bytes}} ->
            _ =
                case Method of
                    <<"POST">> ->
                        #{
                            <<"events">> := [
                                #{
                                    <<"custom_tool_use_id">> := <<"call">>,
                                    <<"content">> := [
                                        #{
                                            <<"type">> := <<"text">>,
                                            <<"text">> := <<"observed result">>
                                        }
                                    ]
                                }
                            ]
                        } = json:decode(Bytes);
                    _ ->
                        ok
                end,
            Pid
    after 1000 -> ct:fail({missing_loopback_request, Method, Path})
    end.

-doc "Prepare borrowed workspace tools and flush managed memory on observed idle before ending the Session.".
-spec deferred_tool_factory(list()) -> ok.
deferred_tool_factory(Config) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Workdir = unicode:characters_to_binary(proplists:get_value(priv_dir, Config)),
    Prefix = <<"/v1/environments/env_fixture/work/item_fixture">>,
    Path = <<"/v1/sessions/session_fixture">>,
    Events = <<Path/binary, "/events">>,
    MemoryPath = <<"/v1/memory_stores/attached/memories">>,
    IdleEvent = #{
        <<"id">> => <<"idle-worker">>,
        <<"type">> => <<"session.status_idle">>,
        <<"stop_reason">> => #{<<"type">> => <<"end_turn">>}
    },
    Json = fun(Method, Body) ->
        #{
            expect => #{method => Method},
            response => #{
                status => 200,
                headers => #{<<"content-type">> => <<"application/json">>},
                body => iolist_to_binary(json:encode(Body))
            }
        }
    end,
    End = #{
        expect => #{method => <<"GET">>},
        response => #{
            status => 200,
            headers => #{<<"content-type">> => <<"text/event-stream">>},
            body => <<>>,
            hold_open => true
        }
    },
    Session = #{
        <<"id">> => <<"session_fixture">>,
        <<"status">> => <<"running">>,
        <<"resources">> => [
            #{
                <<"type">> => <<"memory_store">>,
                <<"memory_store_id">> => <<"attached">>,
                <<"access">> => <<"read_only">>
            }
        ],
        <<"agent">> => #{
            <<"skills">> => [
                #{<<"skill_id">> => <<"fixture-tool">>, <<"version">> => <<"latest">>}
            ]
        }
    },
    {ok, {_, Archive}} = zip:create(
        "fixture.zip", [{"bundle/SKILL.md", <<"owned skill">>}], [memory]
    ),
    Skill = filename:join(Workdir, <<"skills/bundle">>),
    SkillFile = filename:join(Skill, <<"SKILL.md">>),
    MemoryRoot = filename:join(Workdir, <<"memory/attached">>),
    MemoryFile = filename:join(MemoryRoot, <<"note.txt">>),
    Note = <<"workspace note\r\n">>,
    Row = #{
        <<"type">> => <<"memory">>,
        <<"id">> => <<"note">>,
        <<"path">> => <<"/note.txt">>,
        <<"content_sha256">> => binary:encode_hex(crypto:hash(sha256, Note), lowercase)
    },
    Page = fun(View, Limit, Item) ->
        (Json(<<"GET">>, #{<<"data">> => [Item], <<"next_page">> => null}))#{
            expect := #{
                method => <<"GET">>,
                query => <<"limit=", Limit/binary, "&view=", View/binary>>,
                headers => #{<<"authorization">> => <<"Bearer fixture-session-token">>}
            }
        }
    end,
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        routes => #{
            <<Prefix/binary, "/heartbeat">> => [
                Json(<<"POST">>, #{
                    <<"lease_extended">> => true,
                    <<"ttl_seconds">> => 60,
                    <<"last_heartbeat">> => <<"issued">>
                })
            ],
            <<Prefix/binary, "/stop">> => [Json(<<"POST">>, #{})],
            Path => [
                Json(<<"GET">>, Session),
                Json(<<"GET">>, Session#{<<"status">> := <<"idle">>}),
                Json(<<"GET">>, Session#{<<"status">> := <<"terminated">>})
            ],
            Events => [
                Json(<<"GET">>, #{<<"data">> => [IdleEvent], <<"next_page">> => null}),
                Json(<<"GET">>, #{<<"data">> => [], <<"next_page">> => null})
            ],
            <<Events/binary, "/stream">> => [End],
            MemoryPath => [
                Page(<<"full">>, <<"20">>, Row#{<<"content">> => Note}),
                Page(<<"basic">>, <<"100">>, Row),
                Page(<<"basic">>, <<"100">>, Row),
                Page(<<"basic">>, <<"100">>, Row)
            ],
            <<"/v1/skills/fixture-tool/versions/latest">> => [
                Json(<<"GET">>, #{<<"id">> => <<"fixture-version">>, <<"name">> => <<"bundle">>})
            ],
            <<"/v1/skills/fixture-tool/versions/fixture-version/content">> => [
                #{
                    expect => #{method => <<"GET">>},
                    response => #{
                        status => 200,
                        headers => #{<<"content-type">> => <<"application/zip">>},
                        body => Archive
                    }
                }
            ]
        }
    }),
    Test = self(),
    Gate = atomics:new(2, []),
    Observe = fun(#{path := Target, method := Method} = Request, Next) ->
        case {Method, uri_string:parse(Target)} of
            {get, #{path := Path}} ->
                case atomics:add_get(Gate, 1, 1) of
                    3 -> await_memory_flush(Gate, erlang:monotonic_time(millisecond) + 2000);
                    _ -> ok
                end;
            {get, #{path := MemoryPath, query := <<"limit=100&view=basic">>}} ->
                ok = atomics:put(Gate, 2, 1);
            _ ->
                ok
        end,
        Next(Request)
    end,
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)),
            api_key => "fixture",
            middleware => [Observe]
        }),
        try
            Factory = fun(
                #{
                    client := Borrowed,
                    workdir := Directory,
                    session := Snapshot,
                    skill_directories := Directories,
                    memory_roots := Roots
                }
            ) ->
                Test ! {factory, Directory, Snapshot, anthropic_client:is_closed(Borrowed)},
                Test ! {skills, Directories, file:read_file(SkillFile)},
                Test ! {memories, Roots, file:read_file(MemoryFile)},
                []
            end,
            {ok, Worker} = anthropic_client_beta_environments_work:worker(
                Client,
                #{environment_id => <<"env_fixture">>, environment_key => <<"fixture-work-key">>},
                #{workdir => Workdir, max_idle => 1, tools => Factory}
            ),
            try
                receive
                    {factory, _, _, _} -> ct:fail(factory_called_during_construction)
                after 0 -> ok
                end,
                ok = anthropic_environment_worker:handle_item(Worker, #{
                    work_id => <<"item_fixture">>,
                    session_id => <<"session_fixture">>,
                    environment_id => <<"env_fixture">>,
                    work_secret => base64:encode(
                        <<"{\"sessions_token\":\"fixture-session-token\"}">>,
                        #{mode => urlsafe, padding => false}
                    )
                }),
                receive
                    {factory, Directory, Snapshot, Closed} ->
                        {Directory, Snapshot, Closed} =
                            {filename:absname(Workdir), Session, false}
                after 1000 -> ct:fail(factory_not_called_with_session)
                end,
                receive
                    {skills, [Skill], {ok, <<"owned skill">>}} ->
                        ok;
                    {skills, Directories, Contents} ->
                        ct:fail({unexpected_skills, Directories, Contents})
                after 1000 -> ct:fail(factory_skills_not_observed)
                end,
                {error, enoent} = file:read_file(SkillFile),
                receive
                    {memories, [#{path := MemoryRoot, read_only := true}], {ok, Note}} ->
                        ok;
                    {memories, Other, MemoryContents} ->
                        ct:fail({unexpected_memories, Other, MemoryContents})
                after 1000 -> ct:fail(factory_memory_not_observed)
                end,
                {error, enoent} = file:read_file(MemoryFile),
                receive
                    {factory, _, _, _} -> ct:fail(duplicate_factory_call)
                after 0 -> ok
                end,
                ok = anthropic_https_fixture:assert_complete(Fixture)
            after
                ok = anthropic_environment_worker:close(Worker)
            end,
            false = anthropic_client:is_closed(Client),
            ok
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Allow the final Session observation only after the idle-triggered memory request begins.".
-spec await_memory_flush(atomics:atomics_ref(), integer()) -> ok.
await_memory_flush(Gate, Deadline) ->
    case {atomics:get(Gate, 2), erlang:monotonic_time(millisecond) < Deadline} of
        {1, _} -> ok;
        {0, true} -> receive
            after 1 -> await_memory_flush(Gate, Deadline)
            end;
        {0, false} -> ct:fail(memory_flush_did_not_run_during_idle)
    end.

-doc "Retry transient Session reads beyond the normal Client budget and skip SSE for a terminated Session.".
-spec terminated_session(list()) -> ok.
terminated_session(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    Work = <<"/v1/environments/env_fixture/work/item_fixture">>,
    Session = <<"/v1/sessions/session_fixture">>,
    Reply = fun(Method, Status, Body) ->
        #{
            expect => #{
                method => Method, headers => #{<<"authorization">> => <<"Bearer fixture-work-key">>}
            },
            response => #{
                status => Status,
                headers => #{<<"content-type">> => <<"application/json">>},
                body => iolist_to_binary(json:encode(Body))
            }
        }
    end,
    Heartbeat = Reply(<<"POST">>, 200, #{
        <<"lease_extended">> => true, <<"ttl_seconds">> => 60, <<"last_heartbeat">> => <<"issued">>
    }),
    #{response := #{headers := RetryHeaders} = RetryResponse} =
        Retry = Reply(<<"GET">>, 503, #{<<"error">> => #{<<"message">> => <<"retry">>}}),
    Transient = Retry#{
        response := RetryResponse#{
            headers := RetryHeaders#{<<"retry-after-ms">> => <<"1">>}
        }
    },
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        routes => #{
            <<Work/binary, "/heartbeat">> => [Heartbeat],
            Session => [
                Transient,
                Transient,
                Transient,
                Reply(<<"GET">>, 200, #{<<"status">> => <<"terminated">>})
            ],
            <<Work/binary, "/stop">> => [Reply(<<"POST">>, 200, #{})]
        }
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)), api_key => "fixture"
        }),
        try
            {ok, Worker} = anthropic_client_beta_environments_work:worker(Client, #{
                environment_id => <<"env_fixture">>,
                environment_key => <<"fixture-work-key">>,
                tools => []
            }),
            try
                ok = anthropic_environment_worker:handle_item(Worker, #{
                    environment_id => <<"env_fixture">>,
                    work_id => <<"item_fixture">>,
                    session_id => <<"session_fixture">>
                }),
                ok = anthropic_https_fixture:assert_complete(Fixture)
            after
                ok = anthropic_environment_worker:close(Worker)
            end
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Closing a worker cancels a blocked claim callback and reports the unknown remote lease separately.".
-spec cancel_pending_heartbeat(list()) -> ok.
cancel_pending_heartbeat(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    Fixture = anthropic_https_fixture:start(#{plain_http => true, routes => #{}}),
    Parent = self(),
    Hold = fun(Request, Next) ->
        Parent ! {claim_entered, self()},
        receive
            continue_claim -> Next(Request)
        end
    end,
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)),
            api_key => "fixture",
            middleware => [Hold]
        }),
        try
            Owner = spawn(fun() ->
                {ok, Worker} = anthropic_client_beta_environments_work:worker(Client, #{
                    environment_id => <<"env_fixture">>,
                    environment_key => <<"fixture-work-key">>,
                    tools => []
                }),
                Parent ! {worker, Worker},
                receive
                    begin_work -> ok
                end,
                Result = anthropic_environment_worker:handle_item(Worker, #{
                    work_id => <<"item_fixture">>,
                    session_id => <<"session_fixture">>,
                    environment_id => <<"env_fixture">>
                }),
                Parent ! {worker_result, Result}
            end),
            try
                Worker =
                    receive
                        {worker, Handle} -> Handle
                    after 5000 -> error(no_worker)
                    end,
                {monitored_by, [WorkerPid]} = process_info(Owner, monitored_by),
                Watch = monitor(process, WorkerPid),
                Owner ! begin_work,
                Callback =
                    receive
                        {claim_entered, Pid} -> Pid
                    after 5000 -> error(no_claim)
                    end,
                CallbackWatch = monitor(process, Callback),
                {ok, pending} = anthropic_environment_worker:close(Worker),
                receive
                    {worker_result,
                        {error, #{reason := cancelled, cleanup := {error, lease_unconfirmed}}}} ->
                        ok
                after 3000 ->
                    error(no_worker_cancellation)
                end,
                receive
                    {'DOWN', Watch, process, WorkerPid, normal} -> ok
                after 3000 -> error(worker_still_running)
                end,
                receive
                    {'DOWN', CallbackWatch, process, Callback, _} -> ok
                after 3000 -> error(claim_callback_still_running)
                end,
                false = anthropic_client:is_closed(Client),
                ok = anthropic_https_fixture:assert_complete(Fixture)
            after
                exit(Owner, kill)
            end
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Do not start the Session or send stop when a successful heartbeat arrives after its lease expired.".
-spec expired_initial_heartbeat(list()) -> ok.
expired_initial_heartbeat(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Path = <<"/v1/environments/env_fixture/work/item_fixture/heartbeat">>,
    Body = json:encode(#{
        <<"lease_extended">> => true, <<"ttl_seconds">> => 1, <<"last_heartbeat">> => <<"issued">>
    }),
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        routes => #{
            Path => [
                #{
                    expect => #{
                        method => <<"POST">>, query => <<"expected_last_heartbeat=NO_HEARTBEAT">>
                    },
                    response => #{
                        status => 200,
                        headers => #{<<"content-type">> => <<"application/json">>},
                        body => iolist_to_binary(Body)
                    }
                }
            ]
        }
    }),
    Hold = fun(Request, Next) ->
        Result = Next(Request),
        timer:sleep(1100),
        Result
    end,
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)),
            api_key => "fixture",
            middleware => [Hold]
        }),
        try
            {ok, Worker} = anthropic_client_beta_environments_work:worker(Client, #{
                environment_id => <<"env_fixture">>,
                environment_key => <<"fixture-work-key">>,
                tools => []
            }),
            try
                {error, {worker_operation, lease_lost}} = anthropic_environment_worker:handle_item(
                    Worker, #{
                        work_id => <<"item_fixture">>,
                        session_id => <<"session_fixture">>,
                        environment_id => <<"env_fixture">>
                    }
                ),
                ok = anthropic_https_fixture:assert_complete(Fixture)
            after
                ok = anthropic_environment_worker:close(Worker)
            end,
            false = anthropic_client:is_closed(Client),
            ok
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "A rejected ownership precondition must not trigger Session dispatch or stop another owner's work.".
-spec refused_claim(list()) -> ok.
refused_claim(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Path = <<"/v1/environments/env_fixture/work/item_fixture/heartbeat">>,
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        routes => #{
            Path => [
                #{
                    expect => #{
                        method => <<"POST">>,
                        query => <<"expected_last_heartbeat=NO_HEARTBEAT">>,
                        headers => #{<<"authorization">> => <<"Bearer fixture-work-key">>}
                    },
                    response => #{
                        status => 412,
                        headers => #{<<"content-type">> => <<"application/json">>},
                        body => <<"{\"error\":{\"message\":\"owned elsewhere\"}}">>
                    }
                }
            ]
        }
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)), api_key => "fixture"
        }),
        try
            {ok, Worker} = anthropic_client_beta_environments_work:worker(
                Client, #{
                    environment_id => <<"env_fixture">>,
                    environment_key => <<"fixture-work-key">>,
                    tools => []
                }
            ),
            try
                Item = #{
                    work_id => <<"item_fixture">>,
                    session_id => <<"session_fixture">>,
                    environment_id => <<"env_fixture">>,
                    work_secret => <<"invalid-fixture-secret">>
                },
                {error, {worker_operation, {http_error, #{status := 412}}}} =
                    anthropic_environment_worker:handle_item(Worker, Item),
                ok = anthropic_https_fixture:assert_complete(Fixture)
            after
                ok = anthropic_environment_worker:close(Worker)
            end,
            false = anthropic_client:is_closed(Client),
            ok
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.
