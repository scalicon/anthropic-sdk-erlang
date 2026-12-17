# Server tools

Send versioned tool definitions in Messages Params. Claude runs these tools on the service. The response may contain a server tool-use block, a tool result, and later answer text. Inspect the result for tool-specific errors and inspect the final stop reason. SDK local callbacks do not dispatch service tools. Use the service guide to select a model, tool version and any required beta flag.

A server tool call can cause `pause_turn` while the service retains continuation state. Follow the tool guide's continuation requirements using the observed assistant content. Where server and client tools appear together, send results only for the calls your application owns.

## Resume after a server pause

Keep the original assistant content and send it back on pause_turn. This sample makes at most one continuation.

Add `src/server_tool_guide.erl` to your application. Its caller owns the Client.

```erlang
-module(server_tool_guide).
-export([run/1]).

run(Client) ->
    Params = #{model => <<"claude-sonnet-5-5">>, max_tokens => 4096,
               tools => [#{type => <<"web_search_20250305">>, name => <<"web_search">>}],
               messages => [#{role => <<"user">>,
                   content => <<"Search for recent advances in renewable energy.">>}]},
    case anthropic_client_messages:create(Client, Params) of
        {ok, #{<<"stop_reason">> := <<"pause_turn">>, <<"content">> := Content}} ->
            History = maps:get(messages, Params) ++ [#{role => <<"assistant">>, content => Content}],
            anthropic_client_messages:create(Client, Params#{messages => History});
        Result -> Result
    end.
```

## Related documentation

- [Server tools (Claude documentation)](https://platform.claude.com/docs/en/agents-and-tools/tool-use/server-tools)
- [Erlang documentation index](../README.md)
- [Tool overview](overview.md)
