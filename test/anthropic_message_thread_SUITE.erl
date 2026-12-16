%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_message_thread_SUITE).

-moduledoc "Capture immutable beta thread turns, stored history and bounded replay for a lost continuation.".

-export([
    all/0,
    replay_lost_thread/1,
    unthreaded_refusal/1,
    runner_from_continuation/1,
    incomplete_stream/1,
    structured_turn/1,
    structured_stream_replay/1,
    turn_request_overrides/1,
    fork_and_parameters/1,
    fallback_and_container/1
]).

-doc "List the public thread loopback scenarios.".
-spec all() ->
    [
        replay_lost_thread
        | unthreaded_refusal
        | runner_from_continuation
        | incomplete_stream
        | structured_turn
        | structured_stream_replay
        | turn_request_overrides
        | fork_and_parameters
        | fallback_and_container,
        ...
    ].
all() ->
    [
        replay_lost_thread,
        unthreaded_refusal,
        runner_from_continuation,
        incomplete_stream,
        structured_turn,
        structured_stream_replay,
        turn_request_overrides,
        fork_and_parameters,
        fallback_and_container
    ].

-doc "A fallback iteration starts a fresh thread with full history and retains the effective container.".
-spec fallback_and_container(list()) -> ok.
fallback_and_container(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    First = (reply(<<"fallback">>))#{
        <<"usage">> => #{<<"iterations">> => [#{<<"type">> => <<"fallback_message">>}]},
        <<"container">> => #{<<"id">> => <<"issued">>}
    },
    Last = reply(<<"after-fallback">>),
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        observer => self(),
        routes => #{
            <<"/v1/messages">> => [
                step(200, Response)
             || Response <- lists:append(lists:duplicate(5, [First, Last]))
            ]
        }
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)), api_key => "fixture"
        }),
        try
            Params = #{model => <<"fixture">>, max_tokens => 12, messages => []},
            ok = exercise_fallback(Client, Params, <<"issued">>),
            ok = exercise_fallback(Client, Params#{container => <<"retained">>}, <<"retained">>),
            Skills = [#{<<"type">> => <<"anthropic">>, <<"skill_id">> => <<"fixture">>}],
            Expected = #{<<"id">> => <<"issued">>, <<"skills">> => Skills},
            lists:foreach(
                fun(Container) ->
                    ok = exercise_fallback(Client, Params#{container => Container}, Expected)
                end,
                [
                    #{skills => Skills},
                    #{skills => Skills, id => null},
                    #{skills => Skills, <<"id">> => <<>>}
                ]
            ),
            ok = anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Inspect both outgoing turns to distinguish replayed history and container precedence.".
-spec exercise_fallback(
    anthropic_client:client(),
    anthropic_client_beta_messages:create_params(),
    binary() | #{binary() => binary() | [#{binary() => binary()}]}
) ->
    ok.
exercise_fallback(Client, Params, Container) ->
    {ok, Thread} = anthropic_client_beta_messages:thread(Client, Params),
    User = #{role => <<"user">>, content => <<"fixture">>},
    {ok, #{<<"id">> := <<"fallback">>}, Fresh} =
        anthropic_message_thread:send(Thread, #{messages => [User]}, #{}),
    {ok, #{<<"id">> := <<"after-fallback">>}, _} =
        anthropic_message_thread:send(Fresh, #{messages => [User]}, #{}),
    #{body := First} = capture(),
    #{<<"thread">> := #{<<"type">> := <<"create">>}, <<"messages">> := [_]} = json:decode(First),
    #{body := Last} = capture(),
    #{
        <<"thread">> := #{<<"type">> := <<"create">>},
        <<"container">> := Container,
        <<"messages">> := [
            #{<<"role">> := <<"user">>},
            #{<<"role">> := <<"assistant">>},
            #{<<"role">> := <<"user">>}
        ]
    } = json:decode(Last),
    ok.

-doc "Fork a continued conversation as a fresh thread with independent request settings and the full history.".
-spec fork_and_parameters(list()) -> ok.
fork_and_parameters(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    [First, Branch, Main] = [reply(Id) || Id <- [<<"first">>, <<"branch">>, <<"main-2">>]],
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        observer => self(),
        routes => #{
            <<"/v1/messages">> => [plain_step(Response) || Response <- [First, Branch, Main]]
        }
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)), api_key => "fixture"
        }),
        try
            {ok, Original} = anthropic_client_beta_messages:thread(
                Client,
                #{model => <<"fixture">>, max_tokens => 12}
            ),
            A = #{role => <<"user">>, content => <<"one">>},
            B = #{role => <<"user">>, content => <<"two">>},
            {ok, First, Continued} = anthropic_message_thread:send(
                Original, #{messages => [A]}, #{}
            ),
            Staged = anthropic_message_thread:append(Continued, [B]),
            Fork = anthropic_message_thread:fork(Staged),
            #{previous_message_id := undefined, messages := [A, Assistant, B]} =
                anthropic_message_thread:state(Fork),
            #{previous_message_id := <<"first">>, messages := [A, Assistant, B]} =
                anthropic_message_thread:state(Staged),
            {ok, Tool} = anthropic_tool:new(
                #{name => <<"fork_tool">>, input_schema => #{<<"type">> => <<"object">>}},
                fun(_, _) -> {ok, <<"ran">>} end
            ),
            {ok, Shadowed} = anthropic_tool:new(
                #{name => <<"fork_tool">>, input_schema => #{<<"type">> => <<"object">>}},
                fun(_, _) -> {ok, <<"shadowed">>} end
            ),
            {ok, Collision} = anthropic_message_thread:update(Fork, #{tools => [Shadowed, Tool]}),
            #{params := #{tools := [_, _]}, tools := [Winner, Winner]} =
                anthropic_message_thread:params(Collision),
            {ok, CollisionRegistry} = anthropic_tool:registry([Winner]),
            {ok, #{content := <<"ran">>}} = anthropic_tool:result(
                CollisionRegistry,
                #{id => <<"collision">>, name => <<"fork_tool">>, input => #{}},
                #{ref => make_ref(), deadline => infinity}
            ),
            {ok, Changed} = anthropic_message_thread:update(Fork, #{
                max_tokens => 24, tools => [Tool]
            }),
            #{
                params := #{messages := [A, Assistant, B], max_tokens := 24},
                options := #{unsupported_request_behavior := error},
                tools := [RetainedTool]
            } = anthropic_message_thread:params(Changed),
            #{name := <<"fork_tool">>} = anthropic_tool:wire(RetainedTool),
            {ok, Registry} = anthropic_tool:registry([RetainedTool]),
            {ok, #{content := <<"ran">>}} = anthropic_tool:result(
                Registry,
                #{id => <<"fork-test">>, name => <<"fork_tool">>, input => #{}},
                #{ref => make_ref(), deadline => infinity}
            ),
            #{params := #{max_tokens := 12}} = anthropic_message_thread:params(Staged),
            {ok, Branch, _} = anthropic_message_thread:send(Changed, #{messages => []}, #{}),
            {ok, Main, _} = anthropic_message_thread:send(Staged, #{messages => []}, #{}),
            [_, ForkCapture, MainCapture] = [
                json:decode(maps:get(body, capture()))
             || _ <- [1, 2, 3]
            ],
            #{
                <<"thread">> := #{<<"type">> := <<"create">>},
                <<"max_tokens">> := 24,
                <<"messages">> := [_, #{<<"role">> := <<"assistant">>}, _],
                <<"tools">> := [
                    #{
                        <<"name">> := <<"fork_tool">>,
                        <<"input_schema">> := #{<<"type">> := <<"object">>}
                    }
                ]
            } = ForkCapture,
            #{
                <<"thread">> := #{<<"previous_message_id">> := <<"first">>},
                <<"max_tokens">> := 12,
                <<"messages">> := [#{<<"content">> := <<"two">>}]
            } = MainCapture,
            ok = anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Replace each per-turn request option as a whole and leave base settings available on the next continuation.".
-spec turn_request_overrides(list()) -> ok.
turn_request_overrides(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Reply = reply(<<"observed">>),
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        observer => self(),
        routes => #{<<"/v1/messages">> => [step(200, Reply), step(200, Reply), step(200, Reply)]}
    }),
    Owner = self(),
    Observe = fun(#{timeout := Timeout} = Request, Next) ->
        Owner ! {observed_timeout, Timeout},
        Next(Request)
    end,
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)),
            api_key => "fixture",
            middleware => [Observe]
        }),
        try
            {ok, Thread} = anthropic_client_beta_messages:thread(
                Client,
                #{model => <<"fixture">>, max_tokens => 12},
                #{request => turn_options(<<"base">>, 500)}
            ),
            Input = #{messages => [#{role => <<"user">>, content => <<"turn">>}]},
            {ok, Reply, First} = anthropic_message_thread:send(Thread, Input, #{}),
            {ok, Reply, Second} = anthropic_message_thread:send(
                First,
                Input#{overrides => turn_options(<<"embedded">>, 1000)},
                turn_options(<<"outer">>, 1500)
            ),
            {ok, Reply, _} = anthropic_message_thread:send(Second, Input, #{}),
            ok = assert_turn_request(<<"base">>, 500),
            ok = assert_turn_request(<<"outer">>, 1500),
            ok = assert_turn_request(<<"base">>, 500),
            ok = anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Make separate header, query, extra body and receive-timeout values for each layer.".
-spec turn_options(<<_:32, _:_*8>>, 500 | 800 | 1000 | 1500) ->
    #{
        extra_json := #{<<_:32, _:_*8>> => true | #{<<_:32, _:_*8>> => <<_:32, _:_*8>>}},
        headers := [#{name := <<_:16, _:_*8>>, value := <<_:32, _:_*8>>}, ...],
        query := [#{name := <<_:24, _:_*8>>, value := <<_:32, _:_*8>>}, ...],
        timeout := #{receive_ms := 500 | 800 | 1000 | 1500}
    }.
turn_options(Value, Timeout) ->
    #{
        headers => [
            #{name => <<"x-fixture">>, value => Value},
            #{name => <<"x-", Value/binary>>, value => Value}
        ],
        query => [#{name => <<"tag">>, value => Value}, #{name => Value, value => Value}],
        extra_json => #{<<"fixture">> => #{Value => Value}, Value => true},
        timeout => #{receive_ms => Timeout}
    }.

-doc "Check middleware's timeout and the observed request exchange for the chosen layer.".
-spec assert_turn_request(<<_:32, _:_*8>>, 500 | 1500) -> ok.
assert_turn_request(Value, Timeout) ->
    receive
        {observed_timeout, #{receive_ms := Timeout}} -> ok
    after 1000 -> ct:fail(timeout_override_not_observed)
    end,
    #{
        headers := #{<<"x-fixture">> := Value} = Headers,
        query := Query,
        body := Body
    } = capture(),
    Expected = <<"tag=", Value/binary, "&", Value/binary, "=", Value/binary>>,
    Expected = Query,
    Value = maps:get(<<"x-", Value/binary>>, Headers),
    [Value] = [
        Name
     || Name <- [<<"base">>, <<"embedded">>, <<"outer">>],
        is_map_key(<<"x-", Name/binary>>, Headers)
    ],
    #{<<"fixture">> := Config} = Actual = json:decode(Body),
    Config = #{Value => Value},
    [Value] = [Name || Name <- [<<"base">>, <<"embedded">>, <<"outer">>], is_map_key(Name, Actual)],
    ok.

-doc "Keep the failing streamed projection and recovered Thread separate from the input view.".
-spec structured_stream_replay(list()) -> ok.
structured_stream_replay(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    First = reply(<<"first">>),
    Last = reply(<<"retried">>),
    Partial = (reply(<<"partial">>))#{<<"content">> := [], <<"stop_reason">> := null},
    Frames = [
        #{type => <<"message_start">>, message => Partial},
        #{
            type => <<"content_block_start">>,
            index => 0,
            content_block => #{type => <<"text">>, text => <<"\"navigate\"">>}
        },
        #{type => <<"content_block_stop">>, index => 0},
        #{
            type => <<"content_block_start">>,
            index => 1,
            content_block => #{type => <<"text">>, text => <<"\"invalid\"">>}
        },
        #{type => <<"content_block_stop">>, index => 1},
        #{type => <<"message_stop">>}
    ],
    Stream = (step(200, Partial))#{
        response := #{
            status => 200,
            headers => #{<<"content-type">> => <<"text/event-stream">>},
            body => iolist_to_binary([
                [<<"data: ">>, json:encode(Frame), <<"\n\n">>]
             || Frame <- Frames
            ])
        }
    },
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        observer => self(),
        routes => #{<<"/v1/messages">> => [step(200, First), Stream, step(200, Last)]}
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)), api_key => "fixture"
        }),
        try
            {ok, Thread} = anthropic_client_beta_messages:thread(Client, #{
                model => <<"fixture">>, max_tokens => 12
            }),
            {ok, First, Continued} = anthropic_message_thread:send(
                Thread, #{messages => [#{role => <<"user">>, content => <<"first">>}]}, #{}
            ),
            ok = check_structured_stream(Continued, Last),
            [_, _, #{body := Retry}] = [capture(), capture(), capture()],
            #{
                <<"thread">> := #{<<"type">> := <<"create">>},
                <<"messages">> := [
                    _,
                    _,
                    #{<<"role">> := <<"user">>, <<"content">> := <<"project">>}
                ]
            } = json:decode(Retry),
            ok = anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Assert the wire block index, raw content, checked projections and safe empty-input replay after failure.".
-spec check_structured_stream(
    anthropic_message_thread:thread(), anthropic_structured_output:message()
) -> ok.
check_structured_stream(Continued, Last) ->
    {ok, #{stream := Cursor, finish := Finish}} = anthropic_message_thread:stream(
        Continued,
        #{messages => [#{role => <<"user">>, content => <<"project">>}]},
        #{output_format => #{descriptor => <<"BrowserMemberName">>}}
    ),
    {error,
        {thread_request, #{
            thread := Recovered,
            cleanup := confirmed,
            reason :=
                {structured_output_error, #{
                    index := 1,
                    partial := #{parsed_output := [#{index := 0, value := <<"navigate">>}]}
                }},
            partial := #{
                message := #{
                    <<"content">> := [
                        #{<<"text">> := <<"\"navigate\"">>}, #{<<"text">> := <<"\"invalid\"">>}
                    ]
                },
                completed_blocks := 2
            }
        }}} = Finish(Cursor),
    #{previous_message_id := <<"first">>} = anthropic_message_thread:state(Continued),
    #{previous_message_id := undefined} = anthropic_message_thread:state(Recovered),
    {ok, Last, _} = anthropic_message_thread:send(Recovered, #{messages => []}, #{}),
    ok.

-doc "Keep the failed structured turn immutable and expose the original response with the committed projection.".
-spec structured_turn(list()) -> ok.
structured_turn(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    Block = #{<<"type">> => <<"text">>, <<"text">> => <<"\"navigate\"">>},
    Valid = (reply(<<"parsed">>))#{<<"content">> := [Block]},
    Invalid = (reply(<<"invalid">>))#{<<"content">> := [Block#{<<"text">> := <<"\"invalid\"">>}]},
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        observer => self(),
        routes => #{<<"/v1/messages">> => [step(200, Valid), step(200, Invalid), step(200, Valid)]}
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)), api_key => "fixture"
        }),
        try
            {ok, Initial} = anthropic_client_beta_messages:thread(Client, #{
                model => <<"fixture">>, max_tokens => 12
            }),
            Options = #{output_format => #{descriptor => <<"BrowserMemberName">>}},
            Input = #{messages => [#{role => <<"user">>, content => <<"choose">>}]},
            Projection = #{
                message => Valid, parsed_output => [#{index => 0, value => <<"navigate">>}]
            },
            {ok, Projection, Current} = anthropic_message_thread:parse(Initial, Input, Options),
            Before = anthropic_message_thread:state(Current),
            {error,
                {thread_request, #{
                    reason := {structured_output_error, #{index := 0}},
                    partial := #{message := Invalid, completed_blocks := 1},
                    cleanup := confirmed,
                    thread := AfterInvalid
                }}} = anthropic_message_thread:parse(Current, Input, Options),
            Before = anthropic_message_thread:state(Current),
            #{previous_message_id := <<"invalid">>} = anthropic_message_thread:state(AfterInvalid),
            {ok, Projection, _} = anthropic_message_thread:parse(AfterInvalid, Input, Options),
            [First, Second, Retried] = [
                json:decode(maps:get(body, capture()))
             || _ <- lists:seq(1, 3)
            ],
            #{
                <<"thread">> := #{<<"type">> := <<"create">>},
                <<"output_config">> := #{<<"format">> := _}
            } =
                First,
            #{
                <<"thread">> := #{
                    <<"type">> := <<"continue">>, <<"previous_message_id">> := <<"parsed">>
                }
            } =
                Second,
            #{
                <<"thread">> := #{
                    <<"type">> := <<"continue">>, <<"previous_message_id">> := <<"invalid">>
                }
            } =
                Retried,
            ok = anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Recover an interrupted streamed continuation without replaying its unfinished tool block or mutating the old view.".
-spec incomplete_stream(list()) -> ok.
incomplete_stream(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    First = reply(<<"first">>),
    Last = reply(<<"retry">>),
    Header = (reply(<<"partial">>))#{<<"content">> := [], <<"stop_reason">> := null},
    Frames = [
        #{type => <<"message_start">>, message => Header},
        #{
            type => <<"content_block_start">>,
            index => 0,
            content_block => #{type => <<"text">>, text => <<"kept">>}
        },
        #{type => <<"content_block_stop">>, index => 0},
        #{
            type => <<"content_block_start">>,
            index => 1,
            content_block => #{
                type => <<"tool_use">>, name => <<"unfinished">>, id => <<"tool">>, input => #{}
            }
        }
    ],
    Partial = (step(200, Header))#{
        response := #{
            status => 200,
            headers => #{<<"content-type">> => <<"text/event-stream">>},
            body => iolist_to_binary([
                [<<"data: ">>, json:encode(Frame), <<"\n\n">>]
             || Frame <- Frames
            ])
        }
    },
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        observer => self(),
        routes => #{<<"/v1/messages">> => [step(200, First), Partial, step(200, Last)]}
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)), api_key => "fixture"
        }),
        try
            {ok, Initial} = anthropic_client_beta_messages:thread(Client, #{
                model => <<"fixture">>, max_tokens => 12
            }),
            {ok, First, Current} = anthropic_message_thread:send(
                Initial, #{messages => [#{role => <<"user">>, content => <<"one">>}]}, #{}
            ),
            {ok, #{stream := Cursor, finish := Finish}} = anthropic_message_thread:stream(
                Current, #{messages => [#{role => <<"user">>, content => <<"two">>}]}, #{}
            ),
            {error,
                {thread_request, #{
                    reason := {incomplete_message, _},
                    partial := #{completed_blocks := 1, message := #{<<"content">> := [_, _]}},
                    thread := Recovery
                }}} = Finish(Cursor),
            #{previous_message_id := <<"first">>} = anthropic_message_thread:state(Current),
            #{
                previous_message_id := undefined,
                messages := [
                    _,
                    _,
                    _,
                    #{
                        content := [
                            #{<<"type">> := <<"text">>, <<"text">> := <<"kept">>}
                        ]
                    }
                ]
            } = anthropic_message_thread:state(Recovery),
            {ok, Last, _} = anthropic_message_thread:send(Recovery, #{messages => []}, #{}),
            [_, _, #{body := Sent}] = [capture(), capture(), capture()],
            #{
                <<"thread">> := #{<<"type">> := <<"create">>},
                <<"messages">> := [
                    #{<<"content">> := <<"one">>},
                    #{<<"role">> := <<"assistant">>},
                    #{<<"content">> := <<"two">>}
                ]
            } = json:decode(Sent),
            ok = anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Reuse an existing thread continuation in a runner and leave the input view immutable.".
-spec runner_from_continuation(list()) -> ok.
runner_from_continuation(_) ->
    check_runner_from_continuation(false),
    check_runner_from_continuation(true).

-doc "Advance the same continued thread through the selected buffered or SSE mode.".
-spec check_runner_from_continuation(boolean()) -> ok.
check_runner_from_continuation(Streaming) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    First = reply(<<"first">>),
    Last = reply(<<"second">>),
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        observer => self(),
        routes => #{<<"/v1/messages">> => [step(200, First), runner_step(Streaming, Last)]}
    }),
    Owner = self(),
    Observe = fun(Request, Next) ->
        case Request of
            #{timeout := #{receive_ms := 800}} -> Owner ! runner_timeout_observed;
            _ -> ok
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
            {ok, Initial} = anthropic_client_beta_messages:thread(Client, #{
                model => <<"fixture">>, max_tokens => 12
            }),
            Turn = #{messages => [#{role => <<"user">>, content => <<"one">>}]},
            {ok, First, Continued} = anthropic_message_thread:send(Initial, Turn, #{}),
            {ok, Runner} = anthropic_message_thread:tool_runner(Continued, #{
                max_iterations => 1,
                stream => Streaming,
                request => turn_options(<<"runner">>, 800)
            }),
            try
                ok = anthropic_tool_runner:append_messages(Runner, [
                    #{role => <<"user">>, content => <<"two">>}
                ]),
                ok = read_runner_turn(Runner, Last, Streaming),
                eof = anthropic_tool_runner:next(Runner),
                #{previous_message_id := <<"first">>} = anthropic_message_thread:state(Continued),
                receive
                    runner_timeout_observed -> ok
                after 1000 -> ct:fail(runner_timeout_not_observed)
                end,
                [
                    _,
                    #{
                        body := Sent,
                        query := <<"tag=runner&runner=runner">>,
                        headers := #{
                            <<"x-fixture">> := <<"runner">>, <<"x-runner">> := <<"runner">>
                        }
                    }
                ] = [capture(), capture()],
                #{
                    <<"thread">> := #{
                        <<"type">> := <<"continue">>, <<"previous_message_id">> := <<"first">>
                    },
                    <<"messages">> := [#{<<"content">> := <<"two">>}],
                    <<"fixture">> := #{<<"runner">> := <<"runner">>},
                    <<"runner">> := true
                } = json:decode(Sent),
                ok = anthropic_https_fixture:assert_complete(Fixture)
            after
                ok = anthropic_tool_runner:close(Runner)
            end,
            false = anthropic_client:is_closed(Client),
            ok
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Serve the final runner turn as JSON or a complete SSE message.".
-spec runner_step(boolean(), anthropic_structured_output:message()) ->
    #{
        expect := #{method := binary(), headers := #{binary() => binary()}},
        response := #{status := 200, headers := #{binary() => binary()}, body := binary()}
    }.
runner_step(false, Last) ->
    step(200, Last);
runner_step(true, Last) ->
    Frames = [
        #{type => <<"message_start">>, message => Last#{<<"content">> := []}},
        #{
            type => <<"content_block_start">>,
            index => 0,
            content_block => #{type => <<"text">>, text => <<"reply">>}
        },
        #{type => <<"content_block_stop">>, index => 0},
        #{type => <<"message_delta">>, delta => #{stop_reason => <<"end_turn">>}, usage => #{}},
        #{type => <<"message_stop">>}
    ],
    Response = #{
        status => 200,
        headers => #{<<"content-type">> => <<"text/event-stream">>},
        body => iolist_to_binary([[<<"data: ">>, json:encode(Frame), <<"\n\n">>] || Frame <- Frames])
    },
    Step = step(200, Last),
    Step#{response := Response}.

-doc "Read the completed Message rather than just the runner's live handle.".
-spec read_runner_turn(
    anthropic_tool_runner:runner(), anthropic_structured_output:message(), boolean()
) -> ok.
read_runner_turn(Runner, Last, false) ->
    {ok, #{message := Last}} = anthropic_tool_runner:next(Runner),
    ok;
read_runner_turn(Runner, #{<<"id">> := Id}, true) ->
    {ok, Stream} = anthropic_tool_runner:next(Runner),
    {ok, #{<<"id">> := Id, <<"stop_reason">> := <<"end_turn">>}} =
        anthropic_message_stream:get_final_message(Stream),
    ok.

-doc "Keep the thread disabled after a refusal from the unthreaded fallback exchange.".
-spec unthreaded_refusal(list()) -> ok.
unthreaded_refusal(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    Unsupported = #{
        <<"error">> => #{<<"details">> => #{<<"error_code">> => <<"thread_unsupported_request">>}}
    },
    Refused = (reply(<<"refusal">>))#{<<"stop_reason">> := <<"refusal">>},
    Continue = reply(<<"second">>),
    Responses = [
        step(400, Unsupported), step(400, Unsupported), plain_step(Refused), plain_step(Continue)
    ],
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true, observer => self(), routes => #{<<"/v1/messages">> => Responses}
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)),
            api_key => "fixture",
            max_retries => 0
        }),
        try
            {ok, StrictThread} = anthropic_client_beta_messages:thread(
                Client, #{model => <<"fixture">>, max_tokens => 12}
            ),
            Turn = #{messages => [#{role => <<"user">>, content => <<"fixture">>}]},
            {error, {thread_request, {http_error, #{status := 400, body := Unsupported}}}} =
                anthropic_message_thread:send(StrictThread, Turn, #{}),
            {ok, Thread} = anthropic_client_beta_messages:thread(
                Client,
                #{model => <<"fixture">>, max_tokens => 12},
                #{unsupported_request_behavior => continue_unthreaded}
            ),
            {ok, Refused, Unthreaded} = anthropic_message_thread:send(Thread, Turn, #{}),
            #{threading := false, previous_message_id := undefined} =
                anthropic_message_thread:state(Unthreaded),
            Search = #{type => <<"web_search_20250305">>, name => <<"web_search">>},
            AfterRefusal = #{role => <<"user">>, content => <<"revised">>},
            {ok, Continue, _} = anthropic_message_thread:send(
                Unthreaded, #{messages => [AfterRefusal], overrides => #{tools => [Search]}}, #{}
            ),
            [#{<<"thread">> := _}, #{<<"thread">> := _}, Fallback, Next] =
                [
                    json:decode(Body)
                 || #{body := Body} <- [capture(), capture(), capture(), capture()]
                ],
            false = maps:is_key(<<"thread">>, Fallback),
            false = maps:is_key(<<"thread">>, Next),
            #{
                <<"messages">> := [#{<<"role">> := <<"user">>, <<"content">> := <<"revised">>}],
                <<"tools">> := [
                    #{<<"type">> := <<"web_search_20250305">>, <<"name">> := <<"web_search">>}
                ]
            } =
                Next,
            ok = anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Provide an ordinary Messages response after the thread fallback disables threading.".
-spec plain_step(anthropic_structured_output:message()) ->
    #{
        expect := #{method := <<_:32>>},
        response := #{status := 200, headers := #{binary() => binary()}, body := binary()}
    }.
plain_step(Value) ->
    (step(200, Value))#{expect := #{method => <<"POST">>}}.

-doc "A recognized lost thread replays full history while an ordinary failure performs no new wire attempt.".
-spec replay_lost_thread(list()) -> ok.
replay_lost_thread(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    First = reply(<<"first">>),
    Second = reply(<<"second">>),
    Lost = #{<<"error">> => #{<<"details">> => #{<<"error_code">> => <<"thread_not_found">>}}},
    Other = #{<<"error">> => #{<<"details">> => #{<<"error_code">> => <<"unrecognized">>}}},
    Replies = [step(200, First), step(404, Lost), step(200, Second), step(400, Other)],
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true, observer => self(), routes => #{<<"/v1/messages">> => Replies}
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)),
            api_key => "fixture",
            max_retries => 0
        }),
        try
            {ok, Initial} = anthropic_client_beta_messages:thread(Client, #{
                model => <<"model-fixture">>, max_tokens => 12
            }),
            receive
                {fixture_request, _, _} -> ct:fail(unexpected_constructor_request)
            after 0 -> ok
            end,
            A = #{role => <<"user">>, content => <<"one">>},
            B = #{role => <<"user">>, content => <<"two">>},
            {ok, First, Continued} = anthropic_message_thread:send(
                Initial, #{messages => [A]}, #{}
            ),
            {ok, Second, Replayed} = anthropic_message_thread:send(
                Continued, #{messages => [B]}, #{timeout => #{total_ms => 3000}}
            ),
            #{previous_message_id := undefined, messages := []} = anthropic_message_thread:state(
                Initial
            ),
            #{previous_message_id := <<"first">>} = anthropic_message_thread:state(Continued),
            #{previous_message_id := <<"second">>} = anthropic_message_thread:state(Replayed),
            {error, {thread_request, {http_error, #{status := 400}}}} =
                anthropic_message_thread:send(Replayed, #{messages => []}, #{}),
            ok = assert_wire([capture() || _ <- lists:seq(1, 4)]),
            ok = anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Return a canned message with the fields used by conversation history.".
-spec reply(<<_:40, _:_*8>>) -> anthropic_structured_output:message().
reply(Id) ->
    #{
        <<"id">> => Id,
        <<"content">> => [#{<<"type">> => <<"text">>, <<"text">> => <<"reply">>}],
        <<"stop_reason">> => <<"end_turn">>,
        <<"usage">> => #{}
    }.

-doc "Expect the thread beta header and return the selected server outcome.".
-spec step(200 | 400 | 404, anthropic_structured_output:message()) ->
    #{
        expect := #{method := <<_:32>>, headers := #{binary() => binary()}},
        response := #{
            status := 200 | 400 | 404, headers := #{binary() => binary()}, body := binary()
        }
    }.
step(Status, Value) ->
    #{
        expect => #{
            method => <<"POST">>,
            headers => #{<<"anthropic-beta">> => <<"message-threads-2026-08-12">>}
        },
        response => #{
            status => Status,
            headers => #{<<"content-type">> => <<"application/json">>},
            body => iolist_to_binary(json:encode(Value))
        }
    }.

-doc "Check observed create, continuation delta, full history replay and final continuation.".
-spec assert_wire([#{body := binary()}]) -> ok.
assert_wire(Requests) ->
    [Create, Delta, Replay, Last] = [json:decode(Body) || #{body := Body} <- Requests],
    #{
        <<"thread">> := #{<<"type">> := <<"create">>},
        <<"messages">> := [#{<<"content">> := <<"one">>}]
    } = Create,
    #{
        <<"thread">> := #{<<"type">> := <<"continue">>, <<"previous_message_id">> := <<"first">>},
        <<"messages">> := [#{<<"content">> := <<"two">>}]
    } = Delta,
    #{
        <<"thread">> := #{<<"type">> := <<"create">>},
        <<"messages">> := [
            #{<<"content">> := <<"one">>},
            #{<<"role">> := <<"assistant">>},
            #{<<"content">> := <<"two">>}
        ]
    } = Replay,
    #{
        <<"thread">> := #{<<"type">> := <<"continue">>, <<"previous_message_id">> := <<"second">>},
        <<"messages">> := []
    } = Last,
    ok.

-doc "Obtain the recorded request without reading the fixture setup or keys.".
-spec capture() -> #{body := binary(), query := binary(), headers := #{binary() => binary()}}.
capture() ->
    receive
        {fixture_request, _, #{body := _, query := _} = Request} -> Request
    after 1000 -> ct:fail(missing_thread_request)
    end.
