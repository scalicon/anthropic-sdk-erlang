%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_tool_runner_SUITE).

-moduledoc "Verify buffered beta runner dispatch, cached effects and error publication against loopback.".

-export([
    all/0,
    publishes_mcp_error/1,
    streams_paused_turn/1,
    eager_and_deferred/1,
    scheduled_compaction/1,
    function_definition_options/1,
    structured_tool_error/1,
    incomplete_stream_is_terminal/1,
    deferred_tool_before_compaction/1,
    cancel_active_eager_tool/1,
    iteration_budget/1,
    refused_followup/1
]).

-doc "Return the local runner regression cases.".
-spec all() ->
    [
        publishes_mcp_error
        | streams_paused_turn
        | eager_and_deferred
        | scheduled_compaction
        | function_definition_options
        | structured_tool_error
        | incomplete_stream_is_terminal
        | deferred_tool_before_compaction
        | cancel_active_eager_tool
        | iteration_budget
        | refused_followup,
        ...
    ].
all() ->
    [
        publishes_mcp_error,
        streams_paused_turn,
        eager_and_deferred,
        scheduled_compaction,
        function_definition_options,
        structured_tool_error,
        incomplete_stream_is_terminal,
        deferred_tool_before_compaction,
        cancel_active_eager_tool,
        iteration_budget,
        refused_followup
    ].

-doc "After a refused follow-up preserve the observed Message and tool result without repeating the effect.".
-spec refused_followup(list()) -> ok.
refused_followup(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Initial = #{
        <<"id">> => <<"observed-tool">>,
        <<"stop_reason">> => <<"tool_use">>,
        <<"role">> => <<"assistant">>,
        <<"content">> => [
            #{
                <<"type">> => <<"tool_use">>,
                <<"name">> => <<"echo">>,
                <<"id">> => <<"effect">>,
                <<"input">> => #{}
            }
        ]
    },
    Refused = #{<<"error">> => #{<<"message">> => <<"fixture refusal">>}},
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        observer => self(),
        routes => #{
            <<"/v1/messages">> => [
                #{
                    response => #{
                        status => Status,
                        headers => #{<<"content-type">> => <<"application/json">>},
                        body => iolist_to_binary(json:encode(Value))
                    }
                }
             || {Status, Value} <- [{200, Initial}, {400, Refused}]
            ]
        }
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)), api_key => "fixture"
        }),
        try
            ok = check_refused_followup(Client),
            #{
                <<"tools">> := [
                    #{<<"name">> := <<"echo">>, <<"description">> := <<"shadowed">>},
                    #{<<"name">> := <<"echo">>}
                ]
            } = request_body(),
            #{<<"messages">> := History} = request_body(),
            #{
                <<"content">> := [
                    #{<<"tool_use_id">> := <<"effect">>, <<"content">> := <<"first-effect">>}
                ]
            } =
                lists:last(History),
            ok = anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Read the terminal runner and its result accessor repeatedly after a rejected exchange.".
-spec check_refused_followup(anthropic_client:client()) -> ok.
check_refused_followup(Client) ->
    Count = atomics:new(1, []),
    {ok, Shadowed} = anthropic_tool:new(
        #{name => <<"echo">>, input_schema => #{}, description => <<"shadowed">>},
        fun(_, _) -> {ok, <<"incorrect-shadowed-result">>} end
    ),
    {ok, Tool} = anthropic_tool:new(#{name => <<"echo">>, input_schema => #{}}, fun(_, _) ->
        case atomics:add_get(Count, 1, 1) of
            1 -> {ok, <<"first-effect">>};
            _ -> {ok, <<"repeated-effect">>}
        end
    end),
    {ok, Runner} = anthropic_client_beta_messages:tool_runner(
        Client, #{
            model => <<"fixture">>,
            max_tokens => 20,
            messages => [],
            tools => [Shadowed, Tool],
            thread => false
        }
    ),
    try
        {ok, #{message := #{<<"id">> := <<"observed-tool">>}} = First} =
            anthropic_tool_runner:next(Runner),
        {error, {request_failed, {http_error, #{status := 400}}}} =
            anthropic_tool_runner:until_done(Runner),
        1 = atomics:get(Count, 1),
        {ok, #{content := [#{content := <<"first-effect">>}]}} =
            anthropic_tool_runner:generate_tool_call_response(Runner),
        {ok, First} = anthropic_tool_runner:until_done(Runner),
        1 = atomics:get(Count, 1),
        ok
    after
        ok = anthropic_tool_runner:close(Runner)
    end.

-doc "Apply the turn limit without dropping the last reply or repeating its final tool effect.".
-spec iteration_budget(list()) -> ok.
iteration_budget(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Initial = #{
        <<"id">> => <<"bounded">>,
        <<"type">> => <<"message">>,
        <<"role">> => <<"assistant">>,
        <<"stop_reason">> => <<"tool_use">>,
        <<"content">> => [
            #{
                <<"type">> => <<"tool_use">>,
                <<"id">> => <<"effect">>,
                <<"name">> => <<"echo">>,
                <<"input">> => #{}
            }
        ]
    },
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        routes => #{
            <<"/v1/messages">> => [
                #{
                    response => #{
                        status => 200,
                        headers => #{<<"content-type">> => <<"application/json">>},
                        body => iolist_to_binary(json:encode(Initial))
                    }
                },
                stream_frames([
                    #{
                        type => <<"message_start">>,
                        message => #{id => <<"bounded">>, content => []}
                    },
                    tool_start(<<"effect">>, 0),
                    #{type => <<"content_block_stop">>, index => 0},
                    #{
                        type => <<"message_delta">>,
                        delta => #{stop_reason => <<"tool_use">>},
                        usage => #{}
                    },
                    #{type => <<"message_stop">>}
                ])
            ]
        }
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)), api_key => "fixture"
        }),
        try
            Count = atomics:new(1, []),
            {ok, Tool} = anthropic_tool:new(#{name => <<"echo">>, input_schema => #{}}, fun(_, _) ->
                _ = atomics:add_get(Count, 1, 1),
                {ok, <<"ran">>}
            end),
            Params = #{
                model => <<"fixture">>,
                max_tokens => 20,
                messages => [],
                tools => [Tool],
                thread => false
            },
            ok = empty_budget(Client, Params),
            ok = check_budget(Client, Params, Count, false),
            ok = check_budget(Client, Params, Count, true),
            ok = anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Drain the final buffered or streamed turn and compare the retained Message and single tool effect.".
-spec check_budget(
    anthropic_client:client(),
    anthropic_tool_runner:runner_params(),
    atomics:atomics_ref(),
    boolean()
) -> ok.
check_budget(Client, Params, Count, Stream) ->
    Previous = atomics:get(Count, 1),
    {ok, Runner} = anthropic_client_beta_messages:tool_runner(Client, Params, #{
        max_iterations => 1, stream => Stream
    }),
    try
        {ok, First} = anthropic_tool_runner:next(Runner),
        FirstMessage =
            case Stream of
                false ->
                    #{message := Buffered} = First,
                    Buffered;
                true ->
                    {ok, Streamed} = anthropic_message_stream:get_final_message(First),
                    Streamed
            end,
        Previous = atomics:get(Count, 1),
        #{<<"id">> := <<"bounded">>} = FirstMessage,
        {ok, #{message := FirstMessage} = Last} =
            anthropic_tool_runner:until_done(Runner),
        Expected = Previous + 1,
        Expected = atomics:get(Count, 1),
        eof = anthropic_tool_runner:next(Runner),
        {ok, Last} = anthropic_tool_runner:until_done(Runner),
        Expected = atomics:get(Count, 1),
        ok
    after
        ok = anthropic_tool_runner:close(Runner)
    end.

-doc "A zero turn budget yields EOF and never has a Message or staged tool result.".
-spec empty_budget(anthropic_client:client(), anthropic_tool_runner:runner_params()) -> ok.
empty_budget(Client, Params) ->
    {ok, Runner} = anthropic_client_beta_messages:tool_runner(Client, Params, #{max_iterations => 0}),
    try
        eof = anthropic_tool_runner:next(Runner),
        {error, empty_runner} = anthropic_tool_runner:until_done(Runner),
        none = anthropic_tool_runner:generate_tool_call_response(Runner),
        ok
    after
        ok = anthropic_tool_runner:close(Runner)
    end.

-doc "Close an active eager runner after callback entry, confirm its process exits and reacquire the sole connection slot.".
-spec cancel_active_eager_tool(list()) -> ok.
cancel_active_eager_tool(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Frames = [
        #{type => <<"message_start">>, message => #{id => <<"held">>, content => []}},
        tool_start(<<"active">>, 0),
        #{type => <<"content_block_stop">>, index => 0},
        #{type => <<"message_delta">>, delta => #{stop_reason => <<"tool_use">>}, usage => #{}},
        #{type => <<"message_stop">>}
    ],
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        routes => #{<<"/v1/messages">> => [stream_frames(Frames), stream_reply(<<"end_turn">>)]}
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)),
            api_key => "fixture",
            transport_limits => #{max_connections => 1, max_idle_connections => 1}
        }),
        try
            ok = cancel_eager(Client),
            {ok, Stream} = anthropic_client_beta_messages:stream(
                Client, #{model => <<"fixture">>, max_tokens => 20, messages => []}
            ),
            {ok, #{<<"stop_reason">> := <<"end_turn">>}} =
                anthropic_message_stream:get_final_message(Stream),
            ok = anthropic_message_stream:close(Stream),
            ok = anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Use callback entry and process monitors as barriers for cancellation and owner completion.".
-spec cancel_eager(anthropic_client:client()) -> ok.
cancel_eager(Client) ->
    Parent = self(),
    {Owner, OwnerRef} = spawn_monitor(fun() ->
        {ok, Tool} = anthropic_tool:new(#{name => <<"echo">>, input_schema => #{}}, fun(_, _) ->
            Parent ! {callback_entered, self()},
            receive
                release_eager_callback -> {ok, <<"unexpected success">>}
            end
        end),
        {ok, Runner} = anthropic_client_beta_messages:tool_runner(
            Client,
            #{
                model => <<"fixture">>,
                max_tokens => 20,
                messages => [],
                tools => [Tool],
                thread => false
            },
            #{stream => true, run_tools_eagerly => true}
        ),
        Parent ! {eager_runner, Runner},
        {ok, Cursor} = anthropic_tool_runner:next(Runner),
        Parent ! {eager_result, anthropic_message_stream:get_final_message(Cursor)}
    end),
    try
        Runner =
            receive
                {eager_runner, Ready} -> Ready
            after 2000 -> ct:fail(runner_not_ready)
            end,
        Callback =
            receive
                {callback_entered, Pid} -> Pid
            after 2000 -> ct:fail(callback_not_entered)
            end,
        CallbackRef = monitor(process, Callback),
        {ok, pending} = anthropic_tool_runner:close(Runner),
        receive
            {'DOWN', CallbackRef, process, Callback, _} -> ok
        after 2000 -> ct:fail(callback_alive)
        end,
        receive
            {eager_result, {error, #{reason := cancelled, cleanup := confirmed}}} ->
                ok;
            {eager_result, Unexpected} ->
                ct:fail({missing_cancel_or_release, Unexpected})
        after 2000 ->
            ct:fail(missing_eager_result)
        end,
        receive
            {'DOWN', OwnerRef, process, Owner, normal} -> ok
        after 2000 -> ct:fail(owner_alive)
        end
    after
        exit(Owner, kill)
    end.

-doc "Run a deferred call once, compact with its actual tool result, and send only the compacted history next.".
-spec deferred_tool_before_compaction(list()) -> ok.
deferred_tool_before_compaction(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Initial = stream_frames([
        #{type => <<"message_start">>, message => #{id => <<"tool-turn">>, content => []}},
        tool_start(<<"deferred">>, 0),
        #{type => <<"content_block_stop">>, index => 0},
        #{type => <<"message_delta">>, delta => #{stop_reason => <<"tool_use">>}, usage => #{}},
        #{type => <<"message_stop">>}
    ]),
    Summary = compaction_reply(
        #{
            <<"id">> => <<"summary">>,
            <<"stop_reason">> => <<"compaction">>,
            <<"content">> => [#{<<"type">> => <<"compaction">>, <<"content">> => <<"condensed">>}]
        },
        true
    ),
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        observer => self(),
        routes => #{
            <<"/v1/messages">> => [Initial, Summary, stream_reply(<<"end_turn">>)]
        }
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)), api_key => "fixture"
        }),
        try
            Count = atomics:new(1, []),
            {ok, Tool} = anthropic_tool:new(#{name => <<"echo">>, input_schema => #{}}, fun(_, _) ->
                _ = atomics:add_get(Count, 1, 1),
                {ok, <<"effect">>}
            end),
            {ok, Runner} = anthropic_client_beta_messages:tool_runner(
                Client,
                #{
                    model => <<"fixture">>,
                    max_tokens => 32,
                    messages => [#{role => <<"user">>, content => <<"go">>}],
                    tools => [Tool],
                    thread => false
                },
                #{stream => true, run_tools_eagerly => true}
            ),
            try
                {ok, Cursor} = anthropic_tool_runner:next(Runner),
                AfterBlock = after_tool_stop(Cursor, <<"deferred">>),
                ok = anthropic_tool_runner:defer_tool_call(Runner, <<"deferred">>),
                ok = anthropic_tool_runner:compact_before_next_turn(Runner, null),
                {ok, _} = anthropic_message_stream:get_final_message(AfterBlock),
                0 = atomics:get(Count, 1),
                {ok, [#{id := <<"deferred">>}]} = anthropic_tool_runner:deferred_tool_calls(Runner),
                {ok, Compact} = anthropic_tool_runner:next(Runner),
                {ok, #{<<"stop_reason">> := <<"compaction">>}} =
                    anthropic_message_stream:get_final_message(Compact),
                1 = atomics:get(Count, 1),
                {ok, []} = anthropic_tool_runner:deferred_tool_calls(Runner),
                {ok, #{message := #{<<"stop_reason">> := <<"end_turn">>}}} =
                    anthropic_tool_runner:until_done(Runner),
                ok = assert_compaction_after_tool([request_body(), request_body(), request_body()]),
                ok = anthropic_https_fixture:assert_complete(Fixture)
            after
                ok = anthropic_tool_runner:close(Runner)
            end
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Validate that the summary receives the unpublished tool result and determines the next message history.".
-spec assert_compaction_after_tool([json:decode_value(), ...]) -> ok.
assert_compaction_after_tool([_, Compact, Last]) ->
    #{
        <<"compaction">> := #{<<"type">> := <<"summarize">>},
        <<"messages">> := [
            _,
            _,
            #{
                <<"role">> := <<"user">>,
                <<"content">> := [
                    #{
                        <<"type">> := <<"tool_result">>,
                        <<"tool_use_id">> := <<"deferred">>,
                        <<"content">> := <<"effect">>
                    }
                ]
            }
        ]
    } = Compact,
    #{
        <<"messages">> := [
            #{
                <<"role">> := <<"assistant">>,
                <<"content">> := [
                    #{<<"type">> := <<"compaction">>, <<"content">> := <<"condensed">>}
                ]
            }
        ]
    } = Last,
    false = maps:is_key(<<"compaction">>, Last),
    ok.

-doc "A stream ending before message_stop publishes no deferred tool result and closes the runner normally.".
-spec incomplete_stream_is_terminal(list()) -> ok.
incomplete_stream_is_terminal(_) ->
    _ = ct:timetrap({seconds, 10}),
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Frames = [
        #{type => <<"message_start">>, message => #{id => <<"partial">>, content => []}},
        tool_start(<<"unfinished">>, 0),
        #{type => <<"content_block_stop">>, index => 0}
    ],
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        routes => #{
            <<"/v1/messages">> => [stream_frames(Frames)]
        }
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)), api_key => "fixture"
        }),
        try
            Parent = self(),
            {ok, Tool} = anthropic_tool:new(#{name => <<"echo">>, input_schema => #{}}, fun(_, _) ->
                Parent ! unexpected_tool_effect,
                {ok, <<"unexpected">>}
            end),
            {ok, Runner} = anthropic_client_beta_messages:tool_runner(
                Client,
                #{
                    model => <<"fixture">>,
                    max_tokens => 32,
                    messages => [#{role => <<"user">>, content => <<"go">>}],
                    tools => [Tool]
                },
                #{stream => true, run_tools_eagerly => true}
            ),
            try
                {ok, Cursor} = anthropic_tool_runner:next(Runner),
                _ = after_tool_stop(Cursor, <<"unfinished">>),
                ok = anthropic_tool_runner:defer_tool_call(Runner, <<"unfinished">>),
                {error,
                    {request_failed,
                        {thread_request, #{
                            reason := {incomplete_message, _},
                            cleanup := confirmed,
                            partial := #{message := #{<<"id">> := <<"partial">>}}
                        }}}} = anthropic_tool_runner:next(Runner),
                eof = anthropic_tool_runner:next(Runner),
                receive
                    unexpected_tool_effect -> ct:fail(unfinished_turn_executed_tool)
                after 0 -> ok
                end,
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

-doc "Publish an application tool error on the next turn with all blocks intact and encodable text.".
-spec structured_tool_error(list()) -> ok.
structured_tool_error(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Name = <<"fixture_error">>,
    Use = #{
        <<"type">> => <<"tool_use">>, <<"id">> => <<"err">>, <<"name">> => Name, <<"input">> => #{}
    },
    First = #{<<"id">> => <<"first">>, <<"content">> => [Use], <<"stop_reason">> => <<"tool_use">>},
    End = #{<<"id">> => <<"last">>, <<"content">> => [], <<"stop_reason">> => <<"end_turn">>},
    Image = #{
        type => image,
        source => #{type => base64, media_type => <<"image/png">>, data => <<"AA==">>}
    },
    BadText = #{type => text, text => <<"a", 255, "b", 226, 130>>},
    Definition = #{name => Name, input_schema => #{<<"type">> => <<"object">>}},
    {ok, Tool} = anthropic_tool:new(Definition, fun(_, _) ->
        {error, {tool_error, [BadText, Image, #{type => text, text => <<"last">>}]}}
    end),
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        observer => self(),
        routes => #{<<"/v1/messages">> => [step(First), step(End)]}
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)), api_key => "fixture"
        }),
        try
            {ok, Runner} = anthropic_client_beta_messages:tool_runner(
                Client, #{
                    model => <<"fixture-model">>,
                    max_tokens => 20,
                    messages => [],
                    tools => [Tool],
                    thread => false
                }
            ),
            try
                {ok, #{message := End}} = anthropic_tool_runner:until_done(Runner),
                _ = request_body(),
                Expected = [
                    #{
                        <<"type">> => <<"text">>,
                        <<"text">> => <<"a", 16#fffd/utf8, "b", 16#fffd/utf8>>
                    },
                    #{
                        <<"type">> => <<"image">>,
                        <<"source">> => #{
                            <<"type">> => <<"base64">>,
                            <<"media_type">> => <<"image/png">>,
                            <<"data">> => <<"AA==">>
                        }
                    },
                    #{<<"type">> => <<"text">>, <<"text">> => <<"last">>}
                ],
                #{
                    <<"messages">> := [
                        _,
                        #{
                            <<"content">> := [
                                #{
                                    <<"tool_use_id">> := <<"err">>,
                                    <<"is_error">> := true,
                                    <<"content">> := Expected
                                }
                            ]
                        }
                    ]
                } = request_body(),
                ok = anthropic_https_fixture:assert_complete(Fixture)
            after
                ok = anthropic_tool_runner:close(Runner)
            end
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Keep wire tool options, validate declared local arguments and avoid invoking a rejected callback.".
-spec function_definition_options(list()) -> ok.
function_definition_options(_) ->
    Owner = self(),
    Define = #{
        name => <<"fixture">>,
        description => <<"fixture function">>,
        input_schema => #{<<"type">> => <<"object">>},
        input_descriptor => <<"BetaMemoryTool20250818InsertCommand">>,
        defer_loading => false,
        strict => true,
        eager_input_streaming => true,
        allowed_callers => [<<"direct">>],
        input_examples => [#{<<"insert_line">> => 1}],
        cache_control => #{<<"type">> => <<"ephemeral">>}
    },
    {ok, Tool} = anthropic_tool:new(Define, fun(#{input := Input}, _) ->
        Owner ! {tool_arguments, Input},
        {ok, <<"done">>}
    end),
    Expected = maps:remove(input_descriptor, Define),
    Expected = anthropic_tool:wire(Tool),
    {ok, WithoutCache} = anthropic_tool:new(
        Define#{cache_control := null, strict := false, eager_input_streaming := false},
        fun(_, _) -> {ok, <<"unused">>} end
    ),
    #{strict := false, eager_input_streaming := false} =
        UncachedWire = anthropic_tool:wire(WithoutCache),
    false = maps:is_key(cache_control, UncachedWire),
    ok = builtin_identity(),
    {ok, Registry} = anthropic_tool:registry([Tool]),
    Context = #{ref => make_ref(), deadline => infinity},
    Input = #{
        <<"command">> => <<"insert">>,
        <<"path">> => <<"/memories/x">>,
        <<"insert_text">> => <<"line">>,
        <<"insert_line">> => 1
    },
    Call = #{id => <<"tool_fixture">>, name => <<"fixture">>, input => Input},
    {ok, #{content := <<"done">>}} = anthropic_tool:result(Registry, Call, Context),
    receive
        {tool_arguments, Input} -> ok
    after 1000 -> error(no_call)
    end,
    {ok, #{content := <<"Invalid arguments for tool">>, is_error := true}} =
        anthropic_tool:result(
            Registry, Call#{input := maps:remove(<<"insert_line">>, Input)}, Context
        ),
    receive
        {tool_arguments, Rejected} -> error({unexpected_call, Rejected})
    after 0 -> ok
    end.

-doc "Index a bound builtin by its server alias without assigning a local callback to a raw wire-only toolset.".
-spec builtin_identity() -> ok.
builtin_identity() ->
    Definition = #{type => <<"mcp_toolset">>, mcp_server_name => <<"bound">>, name => <<"unused">>},
    Tool = anthropic_tool:builtin(Definition, fun(#{input := Input}, _) ->
        #{<<"value">> := <<"observed">>} = Input,
        {ok, <<"bound result">>}
    end),
    <<"bound">> = anthropic_tool:name(Tool),
    Definition = anthropic_tool:wire(Tool),
    WireOnly = maps:remove(name, Definition),
    undefined = anthropic_tool:name(WireOnly),
    {ok, Registry} = anthropic_tool:registry([Tool, WireOnly]),
    Context = #{ref => make_ref(), deadline => infinity},
    {ok, #{tool_use_id := <<"alias-call">>, content := <<"bound result">>}} =
        anthropic_tool:result(
            Registry,
            #{
                id => <<"alias-call">>,
                name => <<"bound">>,
                input => #{<<"value">> => <<"observed">>}
            },
            Context
        ),
    ok.

-doc "Yield a scheduled summary once after a final turn, with reply-specific fields removed from its request.".
-spec scheduled_compaction(list()) -> ok.
scheduled_compaction(_) ->
    check_scheduled_compaction(false),
    check_scheduled_compaction(true).

-doc "Run the same scheduled compaction lifecycle through buffered and streamed representations.".
-spec check_scheduled_compaction(boolean()) -> ok.
check_scheduled_compaction(Streaming) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Last = #{
        <<"id">> => <<"last">>,
        <<"stop_reason">> => <<"end_turn">>,
        <<"content">> => [#{<<"type">> => <<"text">>, <<"text">> => <<"answer">>}]
    },
    Summary = #{
        <<"id">> => <<"summary">>,
        <<"stop_reason">> => <<"compaction">>,
        <<"content">> => [#{<<"type">> => <<"compaction">>, <<"content">> => <<"summary">>}]
    },
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        observer => self(),
        routes => #{
            <<"/v1/messages">> => [
                compaction_reply(Last, Streaming), compaction_reply(Summary, Streaming)
            ]
        }
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)), api_key => "fixture"
        }),
        try
            {ok, Runner} = anthropic_client_beta_messages:tool_runner(
                Client,
                #{
                    model => <<"fixture">>,
                    max_tokens => 20,
                    messages => [#{role => <<"user">>, content => <<"question">>}],
                    tools => [],
                    thread => false,
                    stop_sequences => [<<"END">>]
                },
                #{stream => Streaming}
            ),
            try
                ok = compaction_result(Runner, Last, Streaming),
                {error, invalid_compaction} = anthropic_tool_runner:compact_before_next_turn(
                    Runner, #{type => <<"invalid">>}
                ),
                ok = anthropic_tool_runner:compact_before_next_turn(Runner, #{
                    type => <<"summarize">>, instructions => <<"replaced">>
                }),
                ok = anthropic_tool_runner:compact_before_next_turn(Runner, null),
                ok = compaction_result(Runner, Summary, Streaming),
                eof = anthropic_tool_runner:next(Runner),
                #{<<"stop_sequences">> := [<<"END">>]} = request_body(),
                #{
                    <<"compaction">> := #{<<"type">> := <<"summarize">>} = Config,
                    <<"messages">> := [
                        #{<<"content">> := <<"question">>}, #{<<"role">> := <<"assistant">>}
                    ]
                } = Compaction = request_body(),
                false = maps:is_key(<<"instructions">>, Config),
                false = maps:is_key(<<"stop_sequences">>, Compaction),
                ok = anthropic_https_fixture:assert_complete(Fixture)
            after
                ok = anthropic_tool_runner:close(Runner)
            end
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Represent the same fixture message and content block in a buffered response or SSE stream.".
-spec compaction_reply(anthropic_structured_output:message(), boolean()) ->
    #{
        expect := #{method := <<_:32>>},
        response := #{status := 200, headers := #{binary() => binary()}, body := binary()}
    }.
compaction_reply(Message, false) ->
    step(Message);
compaction_reply(#{<<"content">> := [Block], <<"stop_reason">> := Reason} = Message, true) ->
    stream_frames([
        #{
            type => <<"message_start">>,
            message => Message#{<<"content">> := [], <<"stop_reason">> := null}
        },
        #{type => <<"content_block_start">>, index => 0, content_block => Block},
        #{type => <<"content_block_stop">>, index => 0},
        #{type => <<"message_delta">>, delta => #{stop_reason => Reason}, usage => #{}},
        #{type => <<"message_stop">>}
    ]).

-doc "Observe the summary or answer itself, rather than accepting a bare cursor as successful compaction.".
-spec compaction_result(
    anthropic_tool_runner:runner(), anthropic_structured_output:message(), boolean()
) -> ok.
compaction_result(Runner, Message, false) ->
    {ok, #{message := Message}} = anthropic_tool_runner:next(Runner),
    ok;
compaction_result(
    Runner, #{<<"id">> := Id, <<"content">> := Blocks, <<"stop_reason">> := Reason}, true
) ->
    {ok, Stream} = anthropic_tool_runner:next(Runner),
    {ok, #{<<"id">> := Id, <<"content">> := Blocks, <<"stop_reason">> := Reason}} =
        anthropic_message_stream:get_final_message(Stream),
    ok.

-doc "Execute an eager call at block completion, hold its deferred neighbor and reuse both results.".
-spec eager_and_deferred(list()) -> ok.
eager_and_deferred(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Blocks = [tool_start(<<"first">>, 0), tool_start(<<"second">>, 1)],
    [First, Second] = Blocks,
    Frames = [
        #{type => <<"message_start">>, message => #{id => <<"fixture-stream">>, content => []}},
        First,
        #{type => <<"content_block_stop">>, index => 0},
        Second,
        #{type => <<"content_block_stop">>, index => 1},
        #{type => <<"message_delta">>, delta => #{stop_reason => <<"tool_use">>}, usage => #{}},
        #{type => <<"message_stop">>}
    ],
    Truncated = [
        #{type => <<"message_start">>, message => #{id => <<"cutoff">>, content => []}},
        First,
        #{type => <<"content_block_stop">>, index => 0},
        #{type => <<"message_delta">>, delta => #{stop_reason => <<"max_tokens">>}, usage => #{}},
        #{type => <<"message_stop">>}
    ],
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        routes => #{
            <<"/v1/messages">> => [
                stream_frames(Frames),
                stream_frames(Truncated),
                stream_frames(Truncated),
                family_stream()
            ]
        }
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)), api_key => "fixture"
        }),
        try
            Owner = self(),
            {ok, Tool} = anthropic_tool:new(
                #{name => <<"echo">>, input_schema => #{}},
                fun(#{id := Id}, _) ->
                    Owner ! {ran, Id},
                    {ok, Id}
                end
            ),
            Params = #{
                model => <<"fixture-model">>,
                max_tokens => 20,
                messages => [],
                tools => [Tool],
                thread => false
            },
            {ok, Runner} = anthropic_client_beta_messages:tool_runner(
                Client, Params, #{stream => true, run_tools_eagerly => true, max_iterations => 1}
            ),
            try
                {ok, []} = anthropic_tool_runner:deferred_tool_calls(Runner),
                ok = anthropic_tool_runner:defer_tool_call(Runner, <<"outside-turn">>),
                {ok, Cursor} = anthropic_tool_runner:next(Runner),
                FirstClosed = after_tool_stop(Cursor, <<"first">>),
                receive
                    {ran, <<"first">>} -> ct:fail(tool_executed_before_model_advanced)
                after 0 -> ok
                end,
                ok = anthropic_tool_runner:defer_tool_call(Runner, #{id => <<"second">>}),
                {ok, #{<<"stop_reason">> := <<"tool_use">>}} = anthropic_message_stream:get_final_message(
                    FirstClosed
                ),
                receive
                    {ran, <<"first">>} -> ok
                after 0 -> ct:fail(eager_tool_not_called)
                end,
                receive
                    {ran, <<"second">>} -> ct:fail(deferred_tool_ran_early)
                after 0 -> ok
                end,
                {ok, [#{id := <<"second">>}]} = anthropic_tool_runner:deferred_tool_calls(Runner),
                {ok, Results} = anthropic_tool_runner:generate_tool_call_response(Runner),
                {ok, Results} = anthropic_tool_runner:generate_tool_call_response(Runner),
                {ok, []} = anthropic_tool_runner:deferred_tool_calls(Runner),
                ok = anthropic_tool_runner:defer_tool_call(Runner, <<"first">>),
                #{content := [#{tool_use_id := <<"first">>}, #{tool_use_id := <<"second">>}]} =
                    Results,
                receive
                    {ran, <<"second">>} -> ok
                after 1000 -> ct:fail(deferred_tool_not_called)
                end,
                receive
                    {ran, _} -> ct:fail(duplicate_tool_effect)
                after 0 -> ok
                end
            after
                ok = anthropic_tool_runner:close(Runner)
            end,
            ok = eager_cutoff(Client, Params, false),
            ok = eager_cutoff(Client, Params, true),
            ok = eager_family_order(Client, Params),
            ok = anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "A final tool block closed by max_tokens must have no eager effects.".
-spec eager_cutoff(anthropic_client:client(), anthropic_tool_runner:runner_params(), boolean()) ->
    ok.
eager_cutoff(Client, Params, Hold) ->
    {ok, Runner} = anthropic_client_beta_messages:tool_runner(
        Client, Params, #{stream => true, run_tools_eagerly => true, max_iterations => 1}
    ),
    try
        {ok, Cursor} = anthropic_tool_runner:next(Runner),
        case Hold of
            true -> ok = anthropic_tool_runner:defer_tool_call(Runner, <<"first">>);
            false -> ok
        end,
        {ok, #{<<"stop_reason">> := <<"max_tokens">>}} =
            anthropic_message_stream:get_final_message(Cursor),
        receive
            {ran, Tool} -> ct:fail({cutoff_executed_eagerly, Tool})
        after 0 -> ok
        end,
        case Hold of
            true ->
                {ok, [#{id := <<"first">>}]} = anthropic_tool_runner:deferred_tool_calls(Runner),
                {ok, #{content := [#{tool_use_id := <<"first">>}]}} =
                    anthropic_tool_runner:generate_tool_call_response(Runner),
                <<"first">> = next_tool_effect(),
                {ok, []} = anthropic_tool_runner:deferred_tool_calls(Runner),
                ok;
            false ->
                {ok, []} = anthropic_tool_runner:deferred_tool_calls(Runner),
                ok
        end
    after
        ok = anthropic_tool_runner:close(Runner)
    end.

-doc "Deliver two Computer calls followed by an independent local function in one complete reply.".
-spec family_stream() ->
    #{
        expect := #{method := <<_:32>>},
        response := #{status := 200, headers := #{binary() => binary()}, body := binary()}
    }.
family_stream() ->
    Header = #{type => <<"message_start">>, message => #{id => <<"family">>, content => []}},
    Family = fun(Id, Index) ->
        #{
            type => <<"content_block_start">>,
            index => Index,
            content_block => #{
                id => Id,
                type => <<"tool_use">>,
                input => #{},
                name => <<"screenshot">>,
                toolset_name => <<"computer">>
            }
        }
    end,
    stream_frames([
        Header,
        Family(<<"device-first">>, 0),
        #{type => <<"content_block_stop">>, index => 0},
        Family(<<"device-second">>, 1),
        #{type => <<"content_block_stop">>, index => 1},
        #{
            type => <<"content_block_start">>,
            index => 2,
            content_block => #{
                id => <<"independent">>, type => <<"tool_use">>, input => #{}, name => <<"echo">>
            }
        },
        #{type => <<"content_block_stop">>, index => 2},
        #{type => <<"message_delta">>, delta => #{stop_reason => <<"tool_use">>}, usage => #{}},
        #{type => <<"message_stop">>}
    ]).

-doc "A deferred toolset call holds later calls of its family while an independent tool runs eagerly.".
-spec eager_family_order(anthropic_client:client(), anthropic_tool_runner:runner_params()) -> ok.
eager_family_order(Client, #{tools := Tools} = Params) ->
    Parent = self(),
    {ok, Computer} = anthropic_beta_toolsets:computer(
        #{
            members => [<<"screenshot">>],
            execute => fun(#{id := Id}, _) ->
                Parent ! {ran, Id},
                {ok, #{<<"data">> => <<"AA==">>, <<"media_type">> => <<"image/png">>}}
            end
        },
        #{}
    ),
    try
        {ok, Runner} = anthropic_client_beta_messages:tool_runner(
            Client, Params#{tools := [Computer | Tools]}, #{
                stream => true, run_tools_eagerly => true, max_iterations => 1
            }
        ),
        try
            {ok, Cursor} = anthropic_tool_runner:next(Runner),
            Closed = after_tool_stop(Cursor, <<"device-first">>),
            ok = anthropic_tool_runner:defer_tool_call(Runner, <<"device-first">>),
            {ok, _} = anthropic_message_stream:get_final_message(Closed),
            <<"independent">> = next_tool_effect(),
            {ok, [#{id := <<"device-first">>}]} = anthropic_tool_runner:deferred_tool_calls(Runner),
            {ok, #{
                content := [
                    #{tool_use_id := <<"device-first">>},
                    #{tool_use_id := <<"device-second">>},
                    #{tool_use_id := <<"independent">>}
                ]
            }} =
                anthropic_tool_runner:generate_tool_call_response(Runner),
            <<"device-first">> = next_tool_effect(),
            <<"device-second">> = next_tool_effect(),
            {ok, []} = anthropic_tool_runner:deferred_tool_calls(Runner),
            receive
                {ran, Extra} -> ct:fail({unexpected_tool_effect, Extra})
            after 0 -> ok
            end
        after
            ok = anthropic_tool_runner:close(Runner)
        end
    after
        ok = anthropic_beta_toolset:close(Computer)
    end.

-doc "Wait for one concrete tool effect from the runner's owned dispatch.".
-spec next_tool_effect() -> binary().
next_tool_effect() ->
    receive
        {ran, Id} -> Id
    after 1000 -> ct:fail(no_tool_effect)
    end.

-doc "Advance the cursor through the matching tool block's stop without requesting any later events.".
-spec after_tool_stop(anthropic_message_stream:stream(), binary()) ->
    anthropic_message_stream:stream().
after_tool_stop(Stream, Id) ->
    case anthropic_message_stream:next(Stream) of
        {ok, #{type := content_block_stop, content_block := #{<<"id">> := Id}}, Next} -> Next;
        {ok, _, Next} -> after_tool_stop(Next, Id);
        Other -> ct:fail({missing_tool_stop, Id, Other})
    end.

-doc "Describe a tool-use start that can be completed without input deltas.".
-spec tool_start(<<_:40, _:_*8>>, 0 | 1) -> #{atom() => json:encode_value()}.
tool_start(Id, Index) ->
    #{
        type => <<"content_block_start">>,
        index => Index,
        content_block =>
            #{type => <<"tool_use">>, id => Id, name => <<"echo">>, input => #{}}
    }.

-doc "Yield an owned stream before finalization and carry caller edits past a paused turn.".
-spec streams_paused_turn(list()) -> ok.
streams_paused_turn(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        observer => self(),
        routes => #{
            <<"/v1/messages">> => [
                stream_reply(<<"pause_turn">>),
                stream_reply(<<"compaction">>),
                stream_reply(<<"end_turn">>)
            ]
        }
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)), api_key => "fixture"
        }),
        try
            Params = #{
                model => <<"fixture-model">>,
                max_tokens => 20,
                messages => [],
                tools => [],
                thread => false
            },
            {ok, Runner} = anthropic_client_beta_messages:tool_runner(Client, Params, #{
                stream => true
            }),
            try
                NextParams = maps:remove(thread, Params#{model := <<"updated-model">>}),
                {error, invalid_runner_params} = anthropic_tool_runner:set_messages_params(
                    Runner, NextParams#{compaction => #{type => <<"summarize">>}}
                ),
                ok = anthropic_tool_runner:set_messages_params(Runner, NextParams#{
                    compaction => null
                }),
                {ok, First} = anthropic_tool_runner:next(Runner),
                {error, busy} = anthropic_tool_runner:set_messages_params(Runner, NextParams),
                ok = anthropic_tool_runner:append_messages(Runner, [
                    #{role => <<"user">>, content => <<"during">>}
                ]),
                {ok, #{<<"stop_reason">> := <<"pause_turn">>}} = anthropic_message_stream:get_final_message(
                    First
                ),
                {ok, Compacted} = anthropic_tool_runner:next(Runner),
                {ok, #{<<"stop_reason">> := <<"compaction">>}} =
                    anthropic_message_stream:get_final_message(Compacted),
                {ok, Last} = anthropic_tool_runner:next(Runner),
                {ok, #{<<"stop_reason">> := <<"end_turn">>}} = anthropic_message_stream:get_final_message(
                    Last
                ),
                {ok, #{message := #{<<"stop_reason">> := <<"end_turn">>}}} = anthropic_tool_runner:until_done(
                    Runner
                ),
                [
                    #{
                        <<"model">> := <<"updated-model">>,
                        <<"stream">> := true,
                        <<"compaction">> := null
                    },
                    #{
                        <<"stream">> := true,
                        <<"messages">> := [_, #{<<"content">> := <<"during">>}]
                    },
                    #{<<"stream">> := true, <<"messages">> := [_, _, _]}
                ] =
                    [request_body(), request_body(), request_body()],
                ok = anthropic_https_fixture:assert_complete(Fixture)
            after
                ok = anthropic_tool_runner:close(Runner)
            end
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Serve a complete SSE turn with its distinct stop reason.".
-spec stream_reply(<<_:64, _:_*16>>) ->
    #{
        expect := #{method := <<_:32>>},
        response := #{status := 200, headers := #{binary() => binary()}, body := binary()}
    }.
stream_reply(Reason) ->
    Frames = [
        #{type => <<"message_start">>, message => #{id => <<"fixture-stream">>, content => []}},
        #{type => <<"message_delta">>, delta => #{stop_reason => Reason}, usage => #{}},
        #{type => <<"message_stop">>}
    ],
    stream_frames(Frames).

-doc "Encode fixture SSE frames before starting the loopback server.".
-spec stream_frames([#{atom() => json:encode_value()}]) ->
    #{
        expect := #{method := <<_:32>>},
        response := #{status := 200, headers := #{binary() => binary()}, body := binary()}
    }.
stream_frames(Frames) ->
    Bytes = iolist_to_binary([[<<"data: ">>, json:encode(Frame), <<"\n\n">>] || Frame <- Frames]),
    #{
        expect => #{method => <<"POST">>},
        response => #{
            status => 200,
            headers => #{<<"content-type">> => <<"text/event-stream">>},
            body => Bytes
        }
    }.

-doc "Turn a borrowed MCP protocol error into one is_error result and continue the workflow.".
-spec publishes_mcp_error(list()) -> ok.
publishes_mcp_error(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    ToolName = <<"lookup_fixture">>,
    Use = #{
        <<"type">> => <<"tool_use">>,
        <<"id">> => <<"call_1">>,
        <<"name">> => ToolName,
        <<"input">> => #{<<"word">> => <<"fixture">>}
    },
    First = #{
        <<"id">> => <<"message_1">>, <<"content">> => [Use], <<"stop_reason">> => <<"tool_use">>
    },
    Last = #{<<"id">> => <<"message_2">>, <<"content">> => [], <<"stop_reason">> => <<"end_turn">>},
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        observer => self(),
        routes => #{<<"/v1/messages">> => [step(First), step(Last)]}
    }),
    Owner = self(),
    {Adapter, Monitor} = spawn_monitor(fun() -> adapter(Owner) end),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)), api_key => "fixture"
        }),
        try
            Definition = #{name => ToolName, input_schema => #{<<"type">> => <<"object">>}},
            Definitions = [
                Definition,
                Definition#{name := <<"null_description">>, description => null},
                Definition#{name := <<"empty_description">>, description => <<>>},
                Definition#{name := <<"named_description">>, description => <<"A fixture tool">>}
            ],
            Tools = [
                begin
                    {ok, Tool} = anthropic_mcp:mcp_tool(
                        Source, #{adapter => Adapter}, #{
                            strict => false,
                            allowed_callers => [direct],
                            defer_loading => true,
                            eager_input_streaming => true,
                            cache_control => #{type => <<"ephemeral">>, ttl => <<"5m">>},
                            input_examples => [#{<<"word">> => <<"fixture">>}]
                        }
                    ),
                    Tool
                end
             || Source <- Definitions
            ],
            Params = #{
                model => <<"fixture-model">>,
                max_tokens => 20,
                messages => [],
                tools => Tools,
                thread => false
            },
            {ok, Runner} = anthropic_client_beta_messages:tool_runner(Client, Params),
            try
                {ok, #{message := First}} = anthropic_tool_runner:next(Runner),
                {ok, ErrorResult} = anthropic_tool_runner:generate_tool_call_response(Runner),
                {ok, ErrorResult} = anthropic_tool_runner:generate_tool_call_response(Runner),
                ok = anthropic_tool_runner:remove_tools(Runner, [ToolName]),
                {ok, #{message := Last}} = anthropic_tool_runner:until_done(Runner),
                {ok, #{message := Last}} = anthropic_tool_runner:until_done(Runner),
                receive
                    {tool_called, #{name := ToolName, arguments := #{<<"word">> := <<"fixture">>}}} ->
                        ok
                after 1000 -> ct:fail(missing_adapter_call)
                end,
                ok = assert_publication(),
                receive
                    {tool_called, _} -> ct:fail(duplicate_effect)
                after 0 -> ok
                end,
                ok = anthropic_https_fixture:assert_complete(Fixture)
            after
                ok = anthropic_tool_runner:close(Runner)
            end,
            true = is_process_alive(Adapter),
            ok
        after
            ok = anthropic_client:close(Client)
        end
    after
        Adapter ! stop,
        receive
            {'DOWN', Monitor, process, Adapter, normal} -> ok
        after 1000 ->
            ct:fail(adapter_cleanup_timeout)
        end,
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Observe each callback and return a normal MCP protocol failure.".
-spec adapter(pid()) -> ok.
adapter(Owner) ->
    receive
        {mcp_call_tool, Call, #{ref := Ref, reply_to := Reply}} ->
            Owner ! {tool_called, Call},
            Reply ! {mcp_result, Ref, {error, {protocol_error, -32602}}},
            adapter(Owner);
        stop ->
            ok
    end.

-doc "Return the queued fixture Message.".
-spec step(anthropic_structured_output:message()) ->
    #{
        expect := #{method := <<_:32>>},
        response := #{status := 200, headers := #{binary() => binary()}, body := binary()}
    }.
step(Message) ->
    #{
        expect => #{method => <<"POST">>},
        response => #{
            status => 200,
            headers => #{<<"content-type">> => <<"application/json">>},
            body => iolist_to_binary(json:encode(Message))
        }
    }.

-doc "Confirm the next actual request carried the error result and original call identity.".
-spec assert_publication() -> ok.
assert_publication() ->
    [Initial, Result] = [request_body() || _ <- lists:seq(1, 2)],
    Expected = [
        {<<"lookup_fixture">>, <<>>},
        {<<"null_description">>, <<>>},
        {<<"empty_description">>, <<>>},
        {<<"named_description">>, <<"A fixture tool">>}
    ],
    #{<<"tools">> := Tools} = Initial,
    Expected = [
        {Name, Description}
     || #{
            <<"name">> := Name,
            <<"description">> := Description,
            <<"input_schema">> := #{<<"type">> := <<"object">>},
            <<"strict">> := false,
            <<"allowed_callers">> := [<<"direct">>],
            <<"defer_loading">> := true,
            <<"eager_input_streaming">> := true,
            <<"cache_control">> := #{<<"type">> := <<"ephemeral">>, <<"ttl">> := <<"5m">>},
            <<"input_examples">> := [#{<<"word">> := <<"fixture">>}]
        } <- Tools
    ],
    4 = length(Tools),
    #{
        <<"messages">> := [
            _,
            #{
                <<"content">> := [
                    #{
                        <<"type">> := <<"tool_result">>,
                        <<"tool_use_id">> := <<"call_1">>,
                        <<"is_error">> := true,
                        <<"content">> := <<"Error: MCP protocol error -32602">>
                    }
                ]
            },
            #{
                <<"role">> := <<"system">>,
                <<"content">> := [
                    #{
                        <<"type">> := <<"tool_removal">>,
                        <<"tool">> := #{
                            <<"type">> := <<"tool_reference">>, <<"name">> := <<"lookup_fixture">>
                        }
                    }
                ]
            }
        ]
    } = Result,
    ok.

-doc "Read one captured fixture request body with a bounded timeout.".
-spec request_body() -> json:decode_value().
request_body() ->
    receive
        {fixture_request, _, #{body := Bytes}} -> json:decode(Bytes)
    after 1000 ->
        ct:fail(missing_runner_request)
    end.
