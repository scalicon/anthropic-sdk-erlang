%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT

-module(anthropic_session_tool_runner_SUITE).

-moduledoc "Exercise session history, permission and MCP error publication through the public Events runner.".

-export([all/0, publishes_custom_result/1]).

-doc "List local session runner tests.".
-spec all() -> [publishes_custom_result, ...].
all() -> [publishes_custom_result].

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
-spec json_reply(<<_:24>> | <<_:32>>, #{<<_:32, _:_*8>> => null | <<_:32>> | []}) ->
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
