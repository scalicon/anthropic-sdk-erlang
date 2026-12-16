%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(tools).

-moduledoc """
Handle a tool call manually and send its result in the next Messages request.

From the project root:

```text
$ export ANTHROPIC_API_KEY='your-api-key'
$ rebar3 shell
1> {ok, _} = application:ensure_all_started(anthropic).
2> c("examples/tools.erl").
3> tools:run().
```

Copy the Erlang commands into the shell:

```erlang
{ok, _} = application:ensure_all_started(anthropic).
c("examples/tools.erl").
tools:run().
```

Output from one run

```erlang
Initial response: {"container":null,"content":[{"caller":{"type":"direct"},"id":"toolu_011PtgWcNVQKje6HqEd1ZBk9","input":{"location":"San Francisco, CA"},"name":"get_weather","type":"tool_use"}],"diagnostics":null,"id":"msg_011Ci6BoezkdojQH1uBUTxqq","model":"claude-sonnet-5-5","role":"assistant","stop_details":null,"stop_reason":"tool_use","stop_sequence":null,"type":"message","usage":{"cache_creation":{"ephemeral_1h_input_tokens":0,"ephemeral_5m_input_tokens":0},"cache_creation_input_tokens":0,"cache_read_input_tokens":0,"inference_geo":"global","input_tokens":396,"output_tokens":55,"output_tokens_details":{"thinking_tokens":0},"service_tier":"standard","speed":"standard"}}
Final response: {"container":null,"content":[{"text":"It's currently 73°F in San Francisco, CA.","type":"text"}],"diagnostics":null,"id":"msg_011Ci6BoiW6KjACp7CtvZE2q","model":"claude-sonnet-5-5","role":"assistant","stop_details":null,"stop_reason":"end_turn","stop_sequence":null,"type":"message","usage":{"cache_creation":{"ephemeral_1h_input_tokens":0,"ephemeral_5m_input_tokens":0},"cache_creation_input_tokens":0,"cache_read_input_tokens":0,"inference_geo":"global","input_tokens":463,"output_tokens":20,"output_tokens_details":{"thinking_tokens":0},"service_tier":"standard","speed":"standard"}}
ok
```
""".

-export([run/0]).

-doc "Request a weather tool call and send its demonstration result in a second turn.".
-spec run() -> ok.
run() ->
    {ok, Client} = anthropic_client:new(#{
        api_key => os:getenv("ANTHROPIC_API_KEY") % Default; this option can be omitted.
    }),
    User = #{role => <<"user">>, content => <<"What is the weather in SF?">>},
    Params = #{
        model => <<"claude-sonnet-5-5">>,
        max_tokens => 256,
        messages => [User],
        tools => [
            #{
                name => <<"get_weather">>,
                description => <<"Get the weather for a specific location">>,
                input_schema => #{
                    <<"type">> => <<"object">>,
                    <<"properties">> => #{
                        <<"location">> => #{
                            <<"type">> => <<"string">>,
                            <<"description">> => <<"City and state, e.g. San Francisco, CA">>
                        }
                    },
                    <<"required">> => [<<"location">>]
                }
            }
        ]
    },
    {ok,
        #{
            <<"stop_reason">> := <<"tool_use">>,
            <<"role">> := Role,
            <<"content">> := Content
        } = Initial} = anthropic_client_messages:create(Client, Params),
    io:format("Initial response: ~ts~n", [json:encode(Initial)]),
    [#{<<"id">> := Id} | _] = [B || #{<<"type">> := <<"tool_use">>} = B <- Content],
    % Reply with the observed tool-use ID. This is demonstration weather data.
    History = [
        User,
        #{role => Role, content => Content},
        #{
            role => <<"user">>,
            content => [
                #{
                    type => <<"tool_result">>,
                    tool_use_id => Id,
                    content => [#{type => <<"text">>, text => <<"The weather is 73f">>}]
                }
            ]
        }
    ],
    {ok, Final} = anthropic_client_messages:create(Client, Params#{messages => History}),
    io:format("Final response: ~ts~n", [json:encode(Final)]),
    ok = anthropic_client:close(Client).
