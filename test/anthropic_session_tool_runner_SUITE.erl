%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_session_tool_runner_SUITE).

-moduledoc "Exercise session history, permission and MCP error publication through the public Events runner.".

-export([
    all/0,
    publishes_custom_result/1,
    owner_death_during_publication/1,
    reconnects_after_eof/1,
    borrowed_client_closed/1,
    confirms_idle_with_fresh_status/1,
    owner_death_during_history/1,
    subagent_idle_revokes_only_its_tool/1,
    replaces_refused_result/1,
    repeats_transient_publication/1,
    drains_transient_publication/1,
    closes_explicit_tool_hooks/1,
    uses_last_colliding_tool_name/1
]).

-doc "List local session runner tests.".
-spec all() ->
    [
        publishes_custom_result
        | owner_death_during_publication
        | reconnects_after_eof
        | borrowed_client_closed
        | confirms_idle_with_fresh_status
        | owner_death_during_history
        | subagent_idle_revokes_only_its_tool
        | replaces_refused_result
        | repeats_transient_publication
        | drains_transient_publication
        | closes_explicit_tool_hooks
        | uses_last_colliding_tool_name,
        ...
    ].
all() ->
    [
        publishes_custom_result,
        owner_death_during_publication,
        reconnects_after_eof,
        borrowed_client_closed,
        confirms_idle_with_fresh_status,
        owner_death_during_history,
        subagent_idle_revokes_only_its_tool,
        replaces_refused_result,
        repeats_transient_publication,
        drains_transient_publication,
        closes_explicit_tool_hooks,
        uses_last_colliding_tool_name
    ].

-doc "Close every expressly registered tool hook in declaration order, even if one raises.".
-spec closes_explicit_tool_hooks(list()) -> ok.
closes_explicit_tool_hooks(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    Owner = self(),
    Definition = #{name => <<"duplicate">>, input_schema => #{}},
    Execute = fun(_, _) -> {ok, <<"unused">>} end,
    {ok, First} = anthropic_tool:new(
        Definition#{
            on_close => fun(#{deadline := Deadline}) ->
                Owner ! first_closed,
                case erlang:monotonic_time(millisecond) < Deadline of
                    true -> error(expected_cleanup_exception);
                    false -> ok
                end
            end
        },
        Execute
    ),
    {ok, Last} = anthropic_tool:new(
        Definition#{
            on_close => fun(#{deadline := Deadline}) when is_integer(Deadline) ->
                Owner ! last_closed,
                ok
            end
        },
        Execute
    ),
    false = maps:is_key(on_close, anthropic_tool:wire(First)),
    {ok, Client} = anthropic_client:new(#{base_url => "http://127.0.0.1:1", api_key => "fixture"}),
    try
        {ok, Runner} = anthropic_client_beta_sessions_events:tool_runner(
            Client, #{session_id => <<"unused">>, tools => [First, Last]}
        ),
        ok = anthropic_session_tool_runner:close(Runner),
        receive
            first_closed -> ok
        after 0 -> ct:fail(first_hook_missing)
        end,
        receive
            last_closed -> ok
        after 0 -> ct:fail(last_hook_missing)
        end,
        ok = anthropic_session_tool_runner:close(Runner),
        receive
            Again when Again =:= first_closed; Again =:= last_closed -> ct:fail(repeated_close_hook)
        after 0 -> ok
        end
    after
        ok = anthropic_client:close(Client)
    end.

-doc "Dispatch a Session name collision to the last callable and publish only its result.".
-spec uses_last_colliding_tool_name(list()) -> ok.
uses_last_colliding_tool_name(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    {ok, Plain} = anthropic_tool:new(
        #{name => <<"fixture">>, input_schema => #{}}, fun(_, _) -> {ok, <<"plain">>} end
    ),
    Builtin = anthropic_tool:builtin(
        #{name => <<"fixture">>, type => <<"memory_20250818">>}, fun(_, _) ->
            {ok, <<"builtin">>}
        end
    ),
    ok = assert_last_callable([Plain, Builtin], <<"builtin">>),
    ok = assert_last_callable([Builtin, Plain], <<"plain">>).

-doc "Run the real Session resource against a fixture and inspect its single result POST.".
-spec assert_last_callable([anthropic_tool:candidate(), ...], binary()) -> ok.
assert_last_callable(Tools, Expected) ->
    Session = <<"fixture">>,
    Path = <<"/v1/sessions/", Session/binary>>,
    Events = <<Path/binary, "/events">>,
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        observer => self(),
        routes => #{
            Path => [json_reply(<<"GET">>, #{<<"status">> => <<"running">>})],
            Events => [
                json_reply(<<"GET">>, #{<<"data">> => [], <<"next_page">> => null}),
                json_reply(<<"POST">>, #{<<"data">> => []})
            ],
            <<Events/binary, "/stream">> => [required_call_stream()]
        }
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)), api_key => "fixture"
        }),
        try
            {ok, Runner} = anthropic_client_beta_sessions_events:tool_runner(
                Client, #{session_id => Session, tools => Tools}
            ),
            try
                {ok, #{posted := true, is_error := false}} = anthropic_session_tool_runner:next(
                    Runner
                ),
                ok = assert_tool_post(Events, false, Expected),
                ok = anthropic_https_fixture:assert_complete(Fixture)
            after
                ok = anthropic_session_tool_runner:close(Runner)
            end
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Retry the publication after three transient responses without re-executing the tool.".
-spec repeats_transient_publication(list()) -> ok.
repeats_transient_publication(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    ok = check_repeated_post(valid_result),
    ok = check_repeated_post(malformed_result).

-doc "Stop after the expired send window or make one last attempt at the end of an unexpired window.".
-spec drains_transient_publication(list()) -> ok.
drains_transient_publication(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    ok = check_drain(expired),
    ok = check_drain(last_attempt).

-doc "Send a terminal SSE event when the third transient response is about to be sent.".
-spec check_drain(expired | last_attempt) -> ok.
check_drain(Scenario) ->
    {Window, AcceptLast} =
        case Scenario of
            expired -> {1, false};
            last_attempt -> {2000, true}
        end,
    Session = <<"session_drain">>,
    Path = <<"/v1/sessions/", Session/binary>>,
    Events = <<Path/binary, "/events">>,
    Stream = <<Events/binary, "/stream">>,
    #{response := StreamReply} = Required = required_call_stream(),
    End = iolist_to_binary([
        <<"data: ">>,
        json:encode(#{id => <<"end">>, type => <<"session.status_terminated">>}),
        <<"\n\n">>
    ]),
    Retry = #{
        expect => #{method => <<"POST">>},
        response => #{
            status => 503, headers => #{<<"retry-after-ms">> => <<"1">>}, body => <<>>
        }
    },
    Final =
        case AcceptLast of
            true -> [json_reply(<<"POST">>, #{<<"data">> => []})];
            false -> []
        end,
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        observer => self(),
        routes => #{
            Path => [json_reply(<<"GET">>, #{<<"status">> => <<"running">>})],
            Events => [
                json_reply(<<"GET">>, #{<<"data">> => [], <<"next_page">> => null}),
                Retry,
                Retry,
                Retry
                | Final
            ],
            Stream => [Required#{response := StreamReply#{hold_open => true, continuation => End}}]
        }
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)), api_key => "fixture"
        }),
        try
            ok = assert_drain(Client, #{
                session => Session,
                events => Events,
                stream => Stream,
                window => Window,
                accepted => AcceptLast
            }),
            ok = anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Drive the runner from its owner and wait for a real dispatch outcome after terminal SSE.".
-spec assert_drain(anthropic_client:client(), #{
    session := binary(),
    events := nonempty_binary(),
    stream := binary(),
    window := pos_integer(),
    accepted := boolean()
}) -> ok.
assert_drain(Client, #{
    session := Session,
    events := Events,
    stream := Stream,
    window := Window,
    accepted := Accepted
}) ->
    {ok, Tool} = anthropic_tool:new(
        #{name => <<"fixture">>, input_schema => #{}}, fun(_, _) -> {ok, <<"drain">>} end
    ),
    {Owner, Monitor} = spawn_monitor(fun() ->
        {ok, Runner} = anthropic_session_tool_runner:new(
            Client, #{session_id => Session, tools => [Tool]}, #{}, undefined, fun() -> Window end
        ),
        try
            {ok, #{posted := Accepted}} = anthropic_session_tool_runner:next(Runner),
            eof = anthropic_session_tool_runner:next(Runner)
        after
            ok = anthropic_session_tool_runner:close(Runner)
        end
    end),
    Handler =
        receive
            {fixture_request, Pid, #{path := Stream}} -> Pid
        after 5000 -> ct:fail(missing_drain_stream)
        end,
    ok = lists:foreach(fun(_) -> assert_tool_post(Events, false, <<"drain">>) end, [1, 2, 3]),
    Handler ! fixture_continue,
    receive
        {'DOWN', Monitor, process, Owner, normal} -> ok;
        {'DOWN', Monitor, process, Owner, Reason} -> ct:fail({drain_failed, Reason})
    after 7000 ->
        exit(Owner, kill),
        ct:fail(drain_deadline)
    end.

-doc "Exercise the same retry path for a valid result and a malformed callback return converted to an error.".
-spec check_repeated_post(valid_result | malformed_result) -> ok.
check_repeated_post(Scenario) ->
    {EncodedResult, IsError, Text, MaxRetries, ExpectedAttempts} =
        case Scenario of
            valid_result -> {<<"\"once\"">>, false, <<"once">>, 2, [0, 1, 2, 0]};
            malformed_result -> {<<"42">>, true, <<"Error: Invalid tool result">>, 0, [0, 0, 0, 0]}
        end,
    Session = <<"session_retry">>,
    Path = <<"/v1/sessions/", Session/binary>>,
    Events = <<Path/binary, "/events">>,
    #{response := StreamReply} = Required = required_call_stream(),
    Observer = self(),
    ObserveAttempt = fun(
        #{method := Method, path := Target, retries_taken := Attempt} = Request, Next
    ) ->
        case {Method, uri_string:parse(Target)} of
            {post, #{path := Events}} ->
                _ = Observer ! {publication_attempt, Attempt},
                ok;
            _ ->
                ok
        end,
        Next(Request)
    end,
    Retry = #{
        expect => #{method => <<"POST">>},
        response => #{
            status => 503, headers => #{<<"retry-after-ms">> => <<"1">>}, body => <<>>
        }
    },
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        observer => self(),
        routes => #{
            Path => [json_reply(<<"GET">>, #{<<"status">> => <<"running">>})],
            Events => [
                json_reply(<<"GET">>, #{<<"data">> => [], <<"next_page">> => null}),
                Retry,
                Retry,
                Retry,
                json_reply(<<"POST">>, #{<<"data">> => []})
            ],
            <<Events/binary, "/stream">> => [Required#{response := StreamReply#{hold_open => true}}]
        }
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)),
            api_key => "fixture",
            max_retries => MaxRetries,
            middleware => [ObserveAttempt]
        }),
        try
            Executions = atomics:new(1, []),
            {ok, Tool} = anthropic_tool:new(
                #{name => <<"fixture">>, input_schema => #{}},
                fun(_, _) ->
                    _ = atomics:add_get(Executions, 1, 1),
                    {ok, json:decode(EncodedResult)}
                end
            ),
            {ok, Runner} = anthropic_session_tool_runner:new(
                Client,
                #{session_id => Session, tools => [Tool]},
                #{timeout => #{total_ms => 5000}},
                undefined,
                fun() -> 1 end
            ),
            try
                {ok, #{posted := true, is_error := IsError}} = anthropic_session_tool_runner:next(
                    Runner
                ),
                1 = atomics:get(Executions, 1),
                ok = lists:foreach(
                    fun(_) -> assert_tool_post(Events, IsError, Text) end, lists:seq(1, 4)
                ),
                ok = lists:foreach(
                    fun(Attempt) ->
                        receive
                            {publication_attempt, Attempt} ->
                                ok;
                            {publication_attempt, Other} ->
                                ct:fail({unexpected_inner_attempt, Other, Attempt})
                        after 0 -> ct:fail(missing_inner_attempt)
                        end
                    end,
                    ExpectedAttempts
                ),
                ok = anthropic_https_fixture:assert_complete(Fixture)
            after
                ok = anthropic_session_tool_runner:close(Runner)
            end
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Replace a rejected result once and retain the original result when the replacement also fails.".
-spec replaces_refused_result(list()) -> ok.
replaces_refused_result(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    ok = check_refused_result(400, 200),
    ok = check_refused_result(413, 400).

-doc "Observe both actual publications and the resulting dispatch through the public runner.".
-spec check_refused_result(400 | 413, 200 | 400) -> ok.
check_refused_result(Status, Followup) ->
    Session = <<"session_refused">>,
    Path = <<"/v1/sessions/", Session/binary>>,
    Events = <<Path/binary, "/events">>,
    Step = fun(Code, Body) ->
        #{
            expect => #{method => <<"POST">>},
            response => #{
                status => Code, headers => #{<<"content-type">> => <<"text/plain">>}, body => Body
            }
        }
    end,
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        observer => self(),
        routes => #{
            Path => [json_reply(<<"GET">>, #{<<"status">> => <<"running">>})],
            Events => [
                json_reply(<<"GET">>, #{<<"data">> => [], <<"next_page">> => null}),
                Step(Status, <<"fixture refusal">>),
                (Step(Followup, <<"{\"data\":[]}">>))
            ],
            <<Events/binary, "/stream">> => [required_call_stream()]
        }
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)), api_key => "fixture"
        }),
        try
            {ok, Tool} = anthropic_tool:new(
                #{name => <<"fixture">>, input_schema => #{}},
                fun(_, _) -> {ok, <<"original">>} end
            ),
            {ok, Runner} = anthropic_client_beta_sessions_events:tool_runner(
                Client, #{session_id => Session, tools => [Tool]}
            ),
            try
                {ok, Dispatch} = anthropic_session_tool_runner:next(Runner),
                Replacement = <<"The API refused the result of tool 'fixture': fixture refusal">>,
                ok = assert_tool_post(Events, false, <<"original">>),
                ok = assert_tool_post(Events, true, Replacement),
                Posted = Followup =:= 200,
                ResultText =
                    case Posted of
                        true -> Replacement;
                        false -> <<"original">>
                    end,
                #{
                    posted := Posted,
                    is_error := Posted,
                    result := #{
                        content := [
                            #{type := <<"text">>, text := ResultText}
                        ]
                    }
                } = Dispatch,
                ok = anthropic_https_fixture:assert_complete(Fixture)
            after
                ok = anthropic_session_tool_runner:close(Runner)
            end
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Check the result ID, error flag and content of a captured tool-result POST.".
-spec assert_tool_post(nonempty_binary(), boolean(), nonempty_binary()) -> ok.
assert_tool_post(Path, IsError, Text) ->
    receive
        {fixture_request, _, #{method := <<"POST">>, path := Path, body := Body}} ->
            #{
                <<"events">> := [
                    #{
                        <<"custom_tool_use_id">> := <<"custom">>,
                        <<"type">> := <<"user.custom_tool_result">>,
                        <<"is_error">> := IsError,
                        <<"content">> := [#{<<"type">> := <<"text">>, <<"text">> := Text}]
                    }
                ]
            } = json:decode(Body),
            ok
    after 1000 ->
        ct:fail(missing_result_post)
    end.

-doc "Revoke an active tool on one subagent thread while a sibling worker remains able to publish.".
-spec subagent_idle_revokes_only_its_tool(list()) -> ok.
subagent_idle_revokes_only_its_tool(Config) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Root = unicode:characters_to_binary(proplists:get_value(priv_dir, Config)),
    lists:foreach(
        fun({Name, AfterIdle}) ->
            Workdir = filename:join(Root, Name),
            ok = file:make_dir(Workdir),
            ok = check_thread_revocation(Workdir, AfterIdle)
        end,
        [{<<"after-idle">>, true}, {<<"after-termination">>, false}]
    ).

-doc "Compare stopped-tool publication for an idle thread with suppression for a terminated thread.".
-spec check_thread_revocation(binary(), boolean()) -> ok.
check_thread_revocation(Workdir, PostStopped) ->
    Id = <<"session_threads">>,
    Path = <<"/v1/sessions/", Id/binary>>,
    Events = <<Path/binary, "/events">>,
    Stream = <<Events/binary, "/stream">>,
    Call = fun(Name, Thread) ->
        #{
            id => Name,
            type => <<"agent.custom_tool_use">>,
            name => <<"fixture">>,
            input => #{},
            session_thread_id => Thread
        }
    end,
    First = <<"call_a">>,
    Second = <<"call_b">>,
    Waiting = #{
        id => <<"waiting">>,
        type => <<"session.status_idle">>,
        stop_reason => #{type => <<"requires_action">>, event_ids => [First, Second]}
    },
    IdleEvent = #{
        id => <<"thread_idle">>,
        type => <<"session.thread_status_idle">>,
        session_thread_id => <<"thread_a">>,
        stop_reason => #{type => <<"end_turn">>}
    },
    Revoked =
        case PostStopped of
            true ->
                IdleEvent;
            false ->
                (maps:remove(stop_reason, IdleEvent))#{
                    type := <<"session.thread_status_terminated">>
                }
        end,
    Reply = json_reply(<<"POST">>, #{<<"data">> => []}),
    Posts =
        case PostStopped of
            true -> [Reply, Reply];
            false -> [Reply]
        end,
    MemoryPath = <<"/v1/memory_stores/stopped_tool/memories">>,
    Memory = #{
        <<"type">> => <<"memory">>,
        <<"id">> => <<"note">>,
        <<"path">> => <<"/note">>,
        <<"content">> => <<"restore after stop">>,
        <<"content_sha256">> => binary:encode_hex(
            crypto:hash(sha256, <<"restore after stop">>), lowercase
        )
    },
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        observer => self(),
        routes => #{
            Path => [json_reply(<<"GET">>, #{<<"status">> => <<"running">>})],
            MemoryPath => [
                json_reply(<<"GET">>, #{<<"data">> => [Memory]}),
                json_reply(<<"GET">>, #{<<"data">> => [maps:remove(<<"content">>, Memory)]})
            ],
            <<MemoryPath/binary, "/note">> => [json_reply(<<"GET">>, Memory)],
            Events => [json_reply(<<"GET">>, #{<<"data">> => [], <<"next_page">> => null}) | Posts],
            Stream => [
                #{
                    expect => #{method => <<"GET">>},
                    response => #{
                        status => 200,
                        headers => #{<<"content-type">> => <<"text/event-stream">>},
                        body => thread_frames([
                            Call(First, <<"thread_a">>), Call(Second, <<"thread_b">>), Waiting
                        ]),
                        hold_open => true,
                        continuation => thread_frames([Revoked])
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
            ok = exercise_thread_with_memory(Client, Workdir, #{
                session => Id, stream => Stream, posted => PostStopped
            }),
            case PostStopped of
                true ->
                    #{
                        <<"events">> := [
                            #{
                                <<"custom_tool_use_id">> := First,
                                <<"is_error">> := true,
                                <<"content">> := [
                                    #{
                                        <<"type">> := <<"text">>,
                                        <<"text">> := <<
                                            "tool 'fixture' was stopped, and may have already done some or all of its work"
                                        >>
                                    }
                                ]
                            }
                        ]
                    } = json:decode(await_session_post(Events)),
                    ok;
                false ->
                    ok
            end,
            #{
                <<"events">> := [
                    #{
                        <<"custom_tool_use_id">> := Second,
                        <<"is_error">> := false,
                        <<"content">> := [
                            #{<<"type">> := <<"text">>, <<"text">> := <<"completed">>}
                        ]
                    }
                ]
            } = json:decode(await_session_post(Events)),
            ok = anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Restore a file removed by the interrupted callback, then confirm cleanup of the owned memory mount.".
-spec exercise_thread_with_memory(
    anthropic_client:client(), binary(), #{
        session := binary(), stream := binary(), posted := boolean()
    }
) -> ok.
exercise_thread_with_memory(Client, Workdir, Request) ->
    Snapshot = #{
        <<"resources">> => [
            #{
                <<"type">> => <<"memory_store">>,
                <<"memory_store_id">> => <<"stopped_tool">>,
                <<"mount_path">> => null,
                <<"access">> => <<"read_write">>
            }
        ]
    },
    {ok, Mount} = anthropic_session_memory:mount(
        Client, #{workdir => Workdir, session => Snapshot}, #{}, fun(_) -> ok end
    ),
    File = filename:join(Workdir, <<"memory/stopped_tool/note">>),
    try
        {ok, <<"restore after stop">>} = file:read_file(File),
        ok = assert_thread_revocation(Client, Request#{path => File, memory => Mount}),
        {error, enoent} = file:read_file(File),
        ok = anthropic_session_memory:reconcile(Client, Mount, final),
        {ok, <<"restore after stop">>} = file:read_file(File),
        ok
    after
        ok = anthropic_session_memory:close(Mount, 3000),
        {error, enoent} = file:read_file(File)
    end.

-doc "Return an actually received Session event submission from the loopback fixture.".
-spec await_session_post(nonempty_binary()) -> binary().
await_session_post(Path) ->
    receive
        {fixture_request, _, #{method := <<"POST">>, path := Path, body := Sent}} -> Sent
    after 1000 ->
        ct:fail(missing_session_publication)
    end.

-doc "Encode session event objects for a controlled SSE fixture.".
-spec thread_frames([json:encode_value()]) -> binary().
thread_frames(Frames) ->
    iolist_to_binary([[<<"data: ">>, json:encode(Frame), <<"\n\n">>] || Frame <- Frames]).

-doc "Use callback admission and DOWN barriers to control thread revocation and sibling release.".
-spec assert_thread_revocation(
    anthropic_client:client(),
    #{
        session := nonempty_binary(),
        stream := nonempty_binary(),
        posted := boolean(),
        path := binary(),
        memory := anthropic_session_memory:mount()
    }
) ->
    ok.
assert_thread_revocation(Client, #{
    session := Id, stream := Stream, posted := PostStopped, path := Path, memory := Mount
}) ->
    Parent = self(),
    Execute = fun(#{id := CallId}, _) ->
        case CallId of
            <<"call_a">> -> ok = file:delete(Path);
            _ -> ok
        end,
        Parent ! {thread_tool, CallId, self()},
        receive
            finish_thread -> {ok, <<"completed">>}
        end
    end,
    {ok, Tool} = anthropic_tool:new(#{name => <<"fixture">>, input_schema => #{}}, Execute),
    {Owner, Mon} = spawn_monitor(fun() ->
        {ok, Runner} = anthropic_session_tool_runner:new(
            Client,
            #{session_id => Id, tools => [Tool]},
            #{max_concurrent_calls => 2},
            fun(Context) -> anthropic_session_memory:restore_missing(Mount, Context) end
        ),
        try
            {ok, #{tool_use_id := <<"call_a">>, posted := PostStopped, is_error := true}} = anthropic_session_tool_runner:next(
                Runner
            ),
            Parent ! thread_revoked,
            {ok, #{tool_use_id := <<"call_b">>, posted := true}} = anthropic_session_tool_runner:next(
                Runner
            )
        after
            ok = anthropic_session_tool_runner:close(Runner)
        end
    end),
    try
        Handler =
            receive
                {fixture_request, HandlerPid, #{path := Stream}} -> HandlerPid
            after 5000 -> ct:fail(missing_thread_stream)
            end,
        A = thread_tool(<<"call_a">>),
        B = thread_tool(<<"call_b">>),
        AMon = monitor(process, A),
        Handler ! fixture_continue,
        receive
            {'DOWN', AMon, process, A, _} -> ok
        after 5000 -> ct:fail(revoked_tool_not_cancelled)
        end,
        receive
            thread_revoked -> ok;
            {'DOWN', Mon, process, Owner, Failure} -> ct:fail({thread_revocation_failed, Failure})
        after 5000 -> ct:fail(no_revoked_dispatch)
        end,
        true = is_process_alive(B),
        B ! finish_thread,
        receive
            {'DOWN', Mon, process, Owner, normal} -> ok;
            {'DOWN', Mon, process, Owner, Reason} -> ct:fail({thread_runner_failed, Reason})
        after 5000 -> ct:fail(thread_runner_not_closed)
        end
    after
        exit(Owner, kill)
    end.

-doc "Observe a live tool process before releasing the fixture's next event.".
-spec thread_tool(nonempty_binary()) -> pid().
thread_tool(Id) ->
    receive
        {thread_tool, Id, Pid} -> Pid
    after 5000 -> ct:fail({tool_not_admitted, Id})
    end.

-doc "Release a held history read and its separate SSE stream after the runner loses its owner.".
-spec owner_death_during_history(list()) -> ok.
owner_death_during_history(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Id = <<"history_hold">>,
    Path = <<"/v1/sessions/", Id/binary>>,
    SSE = <<Path/binary, "/events/stream">>,
    Hold = fun(Type) ->
        #{
            expect => #{method => <<"GET">>},
            response => #{
                status => 200,
                headers => #{<<"content-type">> => Type},
                body => <<>>,
                hold_open => true
            }
        }
    end,
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        observer => self(),
        routes => #{Path => [Hold(<<"application/json">>)], SSE => [Hold(<<"text/event-stream">>)]}
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)), api_key => "fixture"
        }),
        try
            Parent = self(),
            Owner = spawn(fun() ->
                {ok, Runner} = anthropic_client_beta_sessions_events:tool_runner(
                    Client, #{session_id => Id, tools => []}
                ),
                Parent ! {history_runner, Runner},
                Parent ! {history_result, anthropic_session_tool_runner:next(Runner)}
            end),
            try
                Runner =
                    receive
                        {history_runner, Handle} -> Handle
                    after 1000 -> ct:fail(no_history_runner)
                    end,
                SsePeer = request_peer(SSE),
                HistoryPeer = request_peer(Path),
                _ = exit(Owner, kill),
                ok = anthropic_session_tool_runner:await_closed(Runner, 5000),
                ok = await_peer_closed(SsePeer),
                ok = await_peer_closed(HistoryPeer),
                false = anthropic_client:is_closed(Client),
                ok = anthropic_https_fixture:assert_complete(Fixture),
                receive
                    {history_result, _} -> ct:fail(late_history_result)
                after 0 -> ok
                end
            after
                _ = exit(Owner, kill)
            end
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Require an authoritative status and history read after idle expiry before reporting EOF.".
-spec confirms_idle_with_fresh_status(list()) -> ok.
confirms_idle_with_fresh_status(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    Id = <<"session_idle">>,
    Path = <<"/v1/sessions/", Id/binary>>,
    Events = <<Path/binary, "/events">>,
    Idle = #{
        <<"id">> => <<"idle-fixture">>,
        <<"type">> => <<"session.status_idle">>,
        <<"stop_reason">> => #{<<"type">> => <<"end_turn">>}
    },
    Empty = #{<<"data">> => [], <<"next_page">> => null},
    #{response := Response} = EmptyHistory = json_reply(<<"GET">>, Empty),
    OldHistory = EmptyHistory#{
        response := Response#{
            body := iolist_to_binary(json:encode(Empty#{<<"data">> := [Idle]}))
        }
    },
    StreamPath = <<Events/binary, "/stream">>,
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        observer => self(),
        routes => #{
            Path => [
                json_reply(<<"GET">>, #{<<"status">> => <<"idle">>}),
                json_reply(<<"GET">>, #{<<"status">> => <<"terminated">>})
            ],
            Events => [OldHistory, EmptyHistory],
            StreamPath => [
                #{
                    expect => #{method => <<"GET">>},
                    response => #{
                        status => 200,
                        headers => #{<<"content-type">> => <<"text/event-stream">>},
                        body => <<>>,
                        hold_open => true
                    }
                }
            ]
        }
    }),
    Gate = atomics:new(2, []),
    Trace = fun
        (#{event := stream_start}) -> atomics:put(Gate, 1, 1);
        (_) -> ok
    end,
    WaitForPull = fun(#{path := Target, method := Method} = Request, Next) ->
        case {Method, uri_string:parse(Target)} of
            {get, #{path := Path}} ->
                case atomics:add_get(Gate, 2, 1) of
                    1 -> ok;
                    _ -> await_pull(Gate, erlang:monotonic_time(millisecond) + 2000)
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
            tracing => Trace,
            middleware => [WaitForPull]
        }),
        try
            {ok, Runner} = anthropic_client_beta_sessions_events:tool_runner(
                Client, #{session_id => Id, tools => []}, #{max_idle => 0}
            ),
            try
                ok = anthropic_session_tool_runner:until_done(Runner),
                ok = assert_idle_peer_closed(StreamPath),
                ok = anthropic_https_fixture:assert_complete(Fixture)
            after
                ok = anthropic_session_tool_runner:close(Runner)
            end
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Allow the second status request only after the reader begins consuming the first stream.".
-spec await_pull(atomics:atomics_ref(), integer()) -> ok.
await_pull(Gate, Deadline) ->
    case {atomics:get(Gate, 1), erlang:monotonic_time(millisecond) < Deadline} of
        {1, _} -> ok;
        {0, true} -> receive
            after 1 -> await_pull(Gate, Deadline)
            end;
        {0, false} -> ct:fail(stream_pull_not_observed)
    end.

-doc "Observe closure of the unfinished SSE peer while its Client remains open.".
-spec assert_idle_peer_closed(nonempty_binary()) -> ok.
assert_idle_peer_closed(Path) ->
    await_peer_closed(request_peer(Path)).

-doc "Read the loopback connection from an observed request rather than from a socket guess.".
-spec request_peer(binary()) -> pid().
request_peer(Path) ->
    receive
        {fixture_request, _, #{path := Path, connection := Peer}} -> Peer
    after 1000 -> ct:fail({no_session_peer, Path})
    end.

-doc "Confirm peer termination before a fixture or Client close could cause it.".
-spec await_peer_closed(pid()) -> ok.
await_peer_closed(Connection) ->
    Monitor = monitor(process, Connection),
    receive
        {'DOWN', Monitor, process, Connection, _} -> ok
    after 1000 -> ct:fail(idle_peer_not_closed)
    end.

-doc "A closed borrowed Client terminates the reader without entering the reconnect loop.".
-spec borrowed_client_closed(list()) -> ok.
borrowed_client_closed(_) ->
    _ = ct:timetrap({seconds, 5}),
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, Client} = anthropic_client:new(#{base_url => "http://127.0.0.1:1", api_key => "fixture"}),
    {ok, Runner} = anthropic_client_beta_sessions_events:tool_runner(
        Client, #{session_id => <<"session_closed">>, tools => []}, #{}
    ),
    try
        ok = anthropic_client:close(Client),
        {error, {reference_stream, client_closed}} = anthropic_session_tool_runner:until_done(
            Runner
        ),
        ok
    after
        ok = anthropic_session_tool_runner:close(Runner),
        ok = anthropic_client:close(Client)
    end.

-doc "Reopen exhausted streams, ignore stale idle while status is running, and deduplicate replayed calls.".
-spec reconnects_after_eof(list()) -> ok.
reconnects_after_eof(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    Session = <<"session_reconnect">>,
    Path = <<"/v1/sessions/", Session/binary>>,
    Events = <<Path/binary, "/events">>,
    Stream = <<Events/binary, "/stream">>,
    EmptyStream = #{
        expect => #{method => <<"GET">>},
        response => #{
            status => 200,
            headers => #{<<"content-type">> => <<"text/event-stream">>},
            body => <<>>
        }
    },
    Denied = #{
        <<"id">> => <<"replayed">>,
        <<"type">> => <<"agent.tool_use">>,
        <<"name">> => <<"fixture">>,
        <<"input">> => #{},
        <<"evaluated_permission">> => <<"deny">>
    },
    StaleIdle = #{
        <<"id">> => <<"old-idle">>,
        <<"type">> => <<"session.status_idle">>,
        <<"stop_reason">> => #{<<"type">> => <<"end_turn">>}
    },
    #{response := Reply} =
        Empty = json_reply(<<"GET">>, #{<<"data">> => [], <<"next_page">> => null}),
    History = Empty#{
        response := Reply#{
            body := iolist_to_binary(
                json:encode(#{<<"data">> => [Denied, StaleIdle], <<"next_page">> => null})
            )
        }
    },
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        routes => #{
            Path => [
                json_reply(<<"GET">>, #{<<"status">> => <<"running">>}),
                json_reply(<<"GET">>, #{<<"status">> => <<"running">>}),
                json_reply(<<"GET">>, #{<<"status">> => <<"terminated">>})
            ],
            Events => [History, History, Empty],
            Stream => [EmptyStream, EmptyStream, EmptyStream]
        }
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)), api_key => "fixture"
        }),
        try
            {ok, Runner} = anthropic_client_beta_sessions_events:tool_runner(
                Client, #{session_id => Session, tools => []}, #{
                    max_idle => 0, timeout => #{receive_ms => 1000}
                }
            ),
            try
                {ok, #{tool_use_id := <<"replayed">>, confirmation := deny, posted := false}} =
                    anthropic_session_tool_runner:next(Runner),
                eof = anthropic_session_tool_runner:next(Runner),
                ok = anthropic_https_fixture:assert_complete(Fixture)
            after
                ok = anthropic_session_tool_runner:close(Runner)
            end
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Cancel a blocked Session publication when its owner exits and leave the borrowed Client open.".
-spec owner_death_during_publication(list()) -> ok.
owner_death_during_publication(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    Session = <<"session_fixture">>,
    Path = <<"/v1/sessions/", Session/binary>>,
    Events = <<Path/binary, "/events">>,
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        routes => #{
            Path => [json_reply(<<"GET">>, #{<<"status">> => <<"idle">>})],
            Events => [json_reply(<<"GET">>, #{<<"data">> => [], <<"next_page">> => null})],
            <<Events/binary, "/stream">> => [required_call_stream()]
        }
    }),
    Test = self(),
    Hold = fun(#{method := Method, path := Target} = Request, Next) ->
        case {Method, uri_string:parse(Target)} of
            {post, #{path := Events}} ->
                Test ! {publishing, self()},
                receive
                    continue_publication -> Next(Request)
                end;
            _ ->
                Next(Request)
        end
    end,
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)),
            api_key => "fixture",
            middleware => [Hold]
        }),
        try
            {ok, Tool} = anthropic_tool:new(
                #{name => <<"fixture">>, input_schema => #{}}, fun(_, _) -> {ok, <<"result">>} end
            ),
            Owner = spawn(fun() ->
                {ok, Runner} = anthropic_client_beta_sessions_events:tool_runner(
                    Client, #{session_id => Session, tools => [Tool]}
                ),
                Test ! runner_ready,
                receive
                    begin_session -> ok
                end,
                Test ! {dispatch, anthropic_session_tool_runner:next(Runner)}
            end),
            try
                receive
                    runner_ready -> ok
                after 5000 -> error(no_runner)
                end,
                {monitored_by, [RunnerPid]} = process_info(Owner, monitored_by),
                Monitor = monitor(process, RunnerPid),
                Owner ! begin_session,
                Publishing =
                    receive
                        {publishing, Pid1} -> Pid1
                    after 5000 -> error(no_publication)
                    end,
                PublicationMonitor = monitor(process, Publishing),
                exit(Owner, kill),
                receive
                    {'DOWN', PublicationMonitor, process, Publishing, _} -> ok
                after 3000 -> error(publication_not_cancelled)
                end,
                receive
                    {'DOWN', Monitor, process, RunnerPid, normal} -> ok
                after 6000 -> error(runner_still_alive)
                end,
                receive
                    {dispatch, Late} -> error({late_dispatch, Late})
                after 0 -> ok
                end,
                ok = anthropic_https_fixture:assert_complete(Fixture),
                false = anthropic_client:is_closed(Client),
                ok
            after
                exit(Owner, kill)
            end
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Send a custom call followed by the idle event that permits its result.".
-spec required_call_stream() ->
    #{
        expect := #{method := binary()},
        response := #{status := 200, headers := #{binary() => binary()}, body := binary()}
    }.
required_call_stream() ->
    Frames = [
        #{
            id => <<"custom">>,
            type => <<"agent.custom_tool_use">>,
            name => <<"fixture">>,
            input => #{}
        },
        #{
            id => <<"waiting">>,
            type => <<"session.status_idle">>,
            stop_reason => #{type => <<"requires_action">>, event_ids => [<<"custom">>]}
        }
    ],
    #{
        expect => #{method => <<"GET">>},
        response => #{
            status => 200,
            headers => #{<<"content-type">> => <<"text/event-stream">>},
            body => iolist_to_binary([
                [<<"data: ">>, json:encode(Frame), <<"\n\n">>]
             || Frame <- Frames
            ])
        }
    }.

-doc "Suppress a denied built-in tool and publish an ordinary error for the distinct required custom call.".
-spec publishes_custom_result(list()) -> ok.
publishes_custom_result(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Session = <<"session_fixture">>,
    Path = <<"/v1/sessions/", Session/binary>>,
    Events = <<Path/binary, "/events">>,
    Stream = <<Events/binary, "/stream">>,
    Denied = #{
        <<"id">> => <<"denied">>,
        <<"type">> => <<"agent.tool_use">>,
        <<"name">> => <<"fixture">>,
        <<"input">> => #{},
        <<"evaluated_permission">> => <<"deny">>
    },
    ToolCall = #{
        <<"id">> => <<"custom_call">>,
        <<"type">> => <<"agent.custom_tool_use">>,
        <<"name">> => <<"fixture">>,
        <<"input">> => #{<<"case">> => <<"failure">>}
    },
    Wait = #{
        <<"id">> => <<"waiting">>,
        <<"type">> => <<"session.status_idle">>,
        <<"stop_reason">> => #{
            <<"type">> => <<"requires_action">>, <<"event_ids">> => [<<"custom_call">>]
        }
    },
    Bytes = iolist_to_binary([
        [<<"data: ">>, json:encode(Event), <<"\n\n">>]
     || Event <- [Denied, ToolCall, Wait]
    ]),
    Routes = #{
        Path => [json_reply(<<"GET">>, #{<<"status">> => <<"idle">>})],
        Events => [
            json_reply(<<"GET">>, #{<<"data">> => [], <<"next_page">> => null}),
            json_reply(<<"POST">>, #{<<"data">> => []})
        ],
        Stream => [
            #{
                expect => #{method => <<"GET">>},
                response => #{
                    status => 200,
                    headers => #{<<"content-type">> => <<"text/event-stream">>},
                    body => Bytes
                }
            }
        ]
    },
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true, observer => self(), routes => Routes
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)), api_key => "fixture"
        }),
        try
            Owner = self(),
            Execute = fun(Call, _) ->
                _ = Owner ! {called, Call},
                {error, {tool_error, <<"fixture tool failure">>}}
            end,
            {ok, Tool} = anthropic_tool:new(#{name => <<"fixture">>, input_schema => #{}}, Execute),
            {ok, Runner} = anthropic_client_beta_sessions_events:tool_runner(
                Client, #{session_id => Session, tools => [Tool]}, #{
                    timeout => #{receive_ms => 500}
                }
            ),
            try
                {ok, #{
                    tool_use_id := <<"denied">>,
                    confirmation := deny,
                    posted := false,
                    result := undefined
                }} =
                    anthropic_session_tool_runner:next(Runner),
                {ok, #{tool_use_id := <<"custom_call">>, posted := true, is_error := true}} =
                    anthropic_session_tool_runner:next(Runner),
                receive
                    {called, #{id := <<"custom_call">>, input := #{<<"case">> := <<"failure">>}}} ->
                        ok
                after 1000 -> ct:fail(missing_tool_invocation)
                end,
                receive
                    {called, _} -> ct:fail(unexpected_additional_invocation)
                after 0 -> ok
                end,
                ok = assert_result(Events),
                ok = anthropic_https_fixture:assert_complete(Fixture)
            after
                ok = anthropic_session_tool_runner:close(Runner)
            end
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Serve a JSON reply for the named HTTP method.".
-spec json_reply(<<_:24>> | <<_:32>>, #{<<_:32, _:_*8>> => null | <<_:32, _:_*24>> | []}) ->
    #{
        expect := #{method := <<_:24>> | <<_:32>>},
        response := #{status := 200, headers := #{<<_:96>> => <<_:128>>}, body := binary()}
    }.
json_reply(Method, Value) ->
    #{
        expect => #{method => Method},
        response => #{
            status => 200,
            headers => #{<<"content-type">> => <<"application/json">>},
            body => iolist_to_binary(json:encode(Value))
        }
    }.

-doc "Assert the published event has the custom tool ID and exact tool error content.".
-spec assert_result(binary()) -> ok.
assert_result(Events) ->
    receive
        {fixture_request, _, #{method := <<"POST">>, path := Events, body := Bytes}} ->
            #{
                <<"events">> := [
                    #{
                        <<"type">> := <<"user.custom_tool_result">>,
                        <<"custom_tool_use_id">> := <<"custom_call">>,
                        <<"is_error">> := true,
                        <<"content">> := [
                            #{<<"type">> := <<"text">>, <<"text">> := <<"fixture tool failure">>}
                        ]
                    }
                ]
            } =
                json:decode(Bytes),
            ok
    after 1000 ->
        ct:fail(missing_result_publication)
    end.
