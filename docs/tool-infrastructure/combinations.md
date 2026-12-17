# Tool combinations

A Messages runner can take local callables, wire-only definitions and MCP tools in one `tools` list. Use distinct callable names and match each result to its call ID. Wire-only definitions can describe what the service runs but do not give Erlang a local callback. Service compatibility between tool families still depends on model, version and flags.

## Combine a local tool with server search

Pass a runnable weather tool registered by your application. The runner dispatches that callable. Anthropic runs the versioned search tool when the service allows the combination.

Add `src/combine_tools_guide.erl` to your application. Its caller owns the Client.

```erlang
-module(combine_tools_guide).
-export([run/2]).

run(Client, WeatherTool) ->
    {ok, Runner} = anthropic_client_beta_messages:tool_runner(Client, #{
        model => <<"claude-sonnet-5-5">>, max_tokens => 2048,
        tools => [WeatherTool, #{type => <<"web_search_20250305">>, name => <<"web_search">>}],
        messages => [#{role => <<"user">>,
            content => <<"Compare my local weather data against recent public reports.">>}]
    }, #{max_iterations => 4}),
    Outcome = anthropic_tool_runner:until_done(Runner),
    ok = anthropic_tool_runner:close(Runner),
    Outcome.
```

## Related documentation

- [Tool combinations (Claude documentation)](https://platform.claude.com/docs/en/agents-and-tools/tool-use/tool-combinations)
- [Erlang documentation index](../README.md)
- [Messages runner](../tools/tool-runner.md)
