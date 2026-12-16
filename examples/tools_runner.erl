%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(tools_runner).

-moduledoc """
Use a beta Messages runner to execute the local weather callback.

From the project root:

```text
$ export ANTHROPIC_API_KEY='your-api-key'
$ rebar3 shell
1> {ok, _} = application:ensure_all_started(anthropic).
2> c("examples/tools_runner.erl").
3> tools_runner:run().
```

Copy the Erlang commands into the shell:

```erlang
{ok, _} = application:ensure_all_started(anthropic).
c("examples/tools_runner.erl").
tools_runner:run().
```

Output excerpt from one run

```erlang
Fetching weather for San Francisco, CA in f
#{<<"container">> => null,
  <<"content">> =>
      [#{<<"text">> =>
             <<"It's sunny in San Francisco, CA right now, and the temperature is 68°F.">>,
         <<"type">> => <<"text">>}],
% ...
ok
```
""".

-export([run/0]).

-doc "Execute the local weather tool and print each runner turn.".
-spec run() -> ok.
run() ->
    {ok, Client} = anthropic_client:new(#{
        api_key => os:getenv("ANTHROPIC_API_KEY") % Default; this option can be omitted.
    }),
    Definition = #{
        name => <<"get_weather">>,
        description => <<"Look up the weather for a given city in Celsius or Fahrenheit">>,
        input_schema => #{
            <<"type">> => <<"object">>,
            <<"properties">> => #{
                <<"location">> => #{
                    <<"type">> => <<"string">>,
                    <<"description">> => <<"City and state, e.g. San Francisco, CA">>
                },
                <<"units">> => #{<<"type">> => <<"string">>, <<"enum">> => [<<"c">>, <<"f">>]}
            },
            <<"required">> => [<<"location">>, <<"units">>]
        }
    },
    {ok, Weather} = anthropic_tool:new(Definition, fun weather/2),
    Tools = [Weather],
    {ok, Runner} = anthropic_client_beta_messages:tool_runner(
        Client,
        #{
            model => <<"claude-sonnet-5-5">>,
            max_tokens => 256,
            messages => [#{role => <<"user">>, content => <<"What is the weather in SF?">>}],
            tools => Tools
        },
        #{max_iterations => 4}
    ),
    ok = print_turns(Runner),
    ok = anthropic_tool_runner:close(Runner),
    ok = anthropic_client:close(Client).

-doc "Return demonstration weather in the requested units.".
-spec weather(anthropic_tool:call(), anthropic_tool:context()) -> anthropic_tool:execution().
weather(#{input := #{<<"location">> := Location, <<"units">> := Units}}, _) ->
    io:format("Fetching weather for ~ts in ~ts~n", [Location, Units]),
    Temperature =
        case Units of
            <<"c">> -> <<"20°C"/utf8>>;
            <<"f">> -> <<"68°F"/utf8>>
        end,
    {ok,
        iolist_to_binary(
            json:encode(#{
                location => Location, temperature => Temperature, condition => <<"Sunny">>
            })
        )}.

-doc "Print each response as the runner advances, including the tool-call turn.".
-spec print_turns(anthropic_tool_runner:runner()) ->
    ok | {error, anthropic_tool_runner:runner_error()}.
print_turns(Runner) ->
    case anthropic_tool_runner:next(Runner) of
        {ok, #{message := Message}} ->
            io:format("~p~n", [Message]),
            print_turns(Runner);
        eof ->
            ok;
        {error, _} = Error ->
            Error
    end.
