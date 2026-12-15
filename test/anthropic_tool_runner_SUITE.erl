%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT

-module(anthropic_tool_runner_SUITE).

-moduledoc "Verify buffered beta runner dispatch, cached effects and error publication against loopback.".

-export([all/0, publishes_mcp_error/1, streams_paused_turn/1, eager_and_deferred/1]).

-doc "Return the local runner regression cases.".
-spec all() -> [publishes_mcp_error | streams_paused_turn | eager_and_deferred, ...].
all() ->
    [publishes_mcp_error, streams_paused_turn, eager_and_deferred].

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
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        routes => #{<<"/v1/messages">> => [stream_frames(Frames)]}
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
                {ok, Cursor} = anthropic_tool_runner:next(Runner),
                ok = anthropic_tool_runner:defer_tool_call(Runner, <<"second">>),
                {ok, #{<<"stop_reason">> := <<"tool_use">>}} = anthropic_message_stream:get_final_message(
                    Cursor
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
                #{content := [#{tool_use_id := <<"first">>}, #{tool_use_id := <<"second">>}]} =
                    Results,
                receive
                    {ran, <<"second">>} -> ok
                after 1000 -> ct:fail(deferred_tool_not_called)
                end,
                receive
                    {ran, _} -> ct:fail(duplicate_tool_effect)
                after 0 -> ok
                end,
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
            <<"/v1/messages">> => [stream_reply(<<"pause_turn">>), stream_reply(<<"end_turn">>)]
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
                    Runner, NextParams#{compaction => null}
                ),
                ok = anthropic_tool_runner:set_messages_params(Runner, NextParams),
                {ok, First} = anthropic_tool_runner:next(Runner),
                {error, busy} = anthropic_tool_runner:set_messages_params(Runner, NextParams),
                ok = anthropic_tool_runner:append_messages(Runner, [
                    #{role => <<"user">>, content => <<"during">>}
                ]),
                {ok, #{<<"stop_reason">> := <<"pause_turn">>}} = anthropic_message_stream:get_final_message(
                    First
                ),
                {ok, Last} = anthropic_tool_runner:next(Runner),
                {ok, #{<<"stop_reason">> := <<"end_turn">>}} = anthropic_message_stream:get_final_message(
                    Last
                ),
                {ok, #{message := #{<<"stop_reason">> := <<"end_turn">>}}} = anthropic_tool_runner:until_done(
                    Runner
                ),
                [
                    #{<<"model">> := <<"updated-model">>, <<"stream">> := true},
                    #{<<"stream">> := true, <<"messages">> := [_, #{<<"content">> := <<"during">>}]}
                ] =
                    [request_body(), request_body()],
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
-spec stream_reply(<<_:64>> | <<_:80>>) ->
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
                            strict => false, allowed_callers => [direct]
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
            <<"allowed_callers">> := [<<"direct">>]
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
