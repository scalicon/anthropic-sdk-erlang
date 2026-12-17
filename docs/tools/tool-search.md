# Tool search

The [tool search example](../../examples/README.md#tools_runner_search_toolerl) shows a local search tool returning a reference to a deferred tool. The application supplies those definitions and the lookup callback. The service tool search capability is separate and requires its own versioned server definition. Closing a runner releases its local handle. The application still owns its Client.

Send deferred definitions without forcing all their full schemas into the initial working context. When the model requests search, return references that resolve to the registered definitions. A search hit establishes a reference, not a successful invocation of the referenced tool. Keep the search and subsequent call outcomes separate.

## Search tool definitions on the service

Send Regex Tool Search and defer the weather and file-search definitions. The service resolves references. Only a subsequent client tool-use block asks your application to run a tool. The example retains the server search blocks in the assistant turn, executes the local weather stub, returns its result under the original ID and requests the next Message. Weather values are demonstration data.

Add `src/server_tool_search_guide.erl` to your application. Its caller owns the Client.

```erlang
-module(server_tool_search_guide).
-export([run/1]).

run(Client) ->
    String = #{<<"type">> => <<"string">>},
    Search = #{type => <<"tool_search_tool_regex_20251119">>, name => <<"tool_search_tool_regex">>},
    Weather = #{
        name => <<"get_weather">>, description => <<"Get the weather at a specific location">>,
        defer_loading => true, input_schema => #{
            <<"type">> => <<"object">>,
            <<"properties">> => #{
                <<"location">> => String,
                <<"unit">> => String#{<<"enum">> => [<<"celsius">>, <<"fahrenheit">>]}
            },
            <<"required">> => [<<"location">>]
        }
    },
    Files = #{
        name => <<"search_files">>, description => <<"Search through files in the workspace">>,
        defer_loading => true, input_schema => #{
            <<"type">> => <<"object">>,
            <<"properties">> => #{
                <<"query">> => String,
                <<"file_types">> => #{<<"type">> => <<"array">>, <<"items">> => String}
            },
            <<"required">> => [<<"query">>]
        }
    },
    User = #{role => <<"user">>, content => <<"What is the weather in San Francisco?">>},
    Params = #{model => <<"claude-opus-5-5">>, max_tokens => 1024,
               tools => [Search, Weather, Files], messages => [User]},
    {ok, #{<<"content">> := Blocks}} = anthropic_client_messages:create(Client, Params),
    Results = [tool_result(Call) || #{<<"type">> := <<"tool_use">>} = Call <- Blocks],
    case Results of
        [] -> {error, no_client_tool_call};
        [_ | _] ->
            History = [User, #{role => <<"assistant">>, content => Blocks},
                       #{role => <<"user">>, content => Results}],
            anthropic_client_messages:create(Client, Params#{
                messages => History, tool_choice => #{type => <<"none">>}
            })
    end.

tool_result(#{<<"id">> := Id, <<"name">> := <<"get_weather">>,
              <<"input">> := #{<<"location">> := Location} = Input}) ->
    Unit = maps:get(<<"unit">>, Input, <<"fahrenheit">>),
    Temperature = case Unit of <<"celsius">> -> 18; _ -> 64 end,
    Json = json:encode(#{location => Location, temperature => Temperature, unit => Unit,
                         demonstration => true}),
    #{type => <<"tool_result">>, tool_use_id => Id, content => iolist_to_binary(Json)};
tool_result(#{<<"id">> := Id}) ->
    #{type => <<"tool_result">>, tool_use_id => Id, is_error => true,
      content => <<"No workspace file search is configured for this demo.">>}.
```

## Related documentation

- [Tool search tool (Claude documentation)](https://platform.claude.com/docs/en/agents-and-tools/tool-use/tool-search-tool)
- [Erlang documentation index](../README.md)
- [Tool overview](overview.md)
