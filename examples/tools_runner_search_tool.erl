%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(tools_runner_search_tool).

-moduledoc """
Search local tool definitions and return a reference to a deferred weather tool.

Use an account with the tool-search beta enabled.

From the project root:

```text
$ export ANTHROPIC_API_KEY='your-api-key'
$ rebar3 shell
1> {ok, _} = application:ensure_all_started(anthropic).
2> c("examples/tools_runner_search_tool.erl").
3> tools_runner_search_tool:run().
```

Copy the Erlang commands into the shell:

```erlang
{ok, _} = application:ensure_all_started(anthropic).
c("examples/tools_runner_search_tool.erl").
tools_runner_search_tool:run().
```

Output excerpt from one run

```erlang
#{<<"container">> => null,
  <<"content">> =>
      [#{<<"caller">> => #{<<"type">> => <<"direct">>},
         <<"id">> => <<"toolu_01LcEjQ1zoqNHyNKouWXz1Pb">>,
         <<"input">> => #{<<"keyword">> => <<"weather">>},
         <<"name">> => <<"search_available_tools">>,
         <<"type">> => <<"tool_use">>}],
% ...
      [#{<<"caller">> => #{<<"type">> => <<"direct">>},
         <<"id">> => <<"toolu_01Uj9EuHBKPXfUkvJthoKiLK">>,
         <<"input">> =>
             #{<<"location">> => <<"San Francisco, CA">>,
               <<"units">> => <<"f">>},
         <<"name">> => <<"get_weather">>,<<"type">> => <<"tool_use">>}],
% ...
Fetching weather for San Francisco, CA in f
#{<<"container">> => null,
  <<"content">> =>
      [#{<<"text">> =>
             <<"It's sunny in San Francisco right now, and the temperature is 68°F (20°C).">>,
         <<"type">> => <<"text">>}],
% ...
ok
```
""".

-export([run/0]).

-doc "Find the deferred weather tool and print each runner turn.".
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
    {ok, Weather} = anthropic_tool:new(Definition#{defer_loading => true}, fun weather/2),
    Tools = [Weather],
    % Return references to matching deferred tools.
    {ok, Search} = search_tool(Tools),
    {ok, Runner} = anthropic_client_beta_messages:tool_runner(
        Client,
        #{
            model => <<"claude-sonnet-5-5">>,
            max_tokens => 256,
            messages => [#{role => <<"user">>, content => <<"What is the weather in SF?">>}],
            tools => Tools ++ [Search],
            betas => [<<"tool-search-tool-2025-10-19">>]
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

-doc "Construct a tool that searches the supplied tool definitions by keyword.".
-spec search_tool([anthropic_tool:tool()]) -> {ok, anthropic_tool:tool()} | {error, term()}.
search_tool(Tools) ->
    anthropic_tool:new(
        #{
            name => <<"search_available_tools">>,
            description => <<"Search for useful tools using a query string">>,
            input_schema => #{
                <<"type">> => <<"object">>,
                <<"required">> => [<<"keyword">>],
                <<"properties">> => #{<<"keyword">> => #{<<"type">> => <<"string">>}}
            }
        },
        fun(#{input := #{<<"keyword">> := Keyword}}, _) ->
            {ok, [
                #{type => <<"tool_reference">>, tool_name => anthropic_tool:name(Tool)}
             || Tool <- Tools,
                binary:match(iolist_to_binary(json:encode(anthropic_tool:wire(Tool))), Keyword) =/=
                    nomatch
            ]}
        end
    ).
