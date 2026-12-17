# Context editing

Beta Messages can send a named `context_management` configuration. Use the service guide for edit types, triggers and beta requirements. A response can report applied edits. Sending configuration alone does not show that a trigger was reached.

The [Memory example](../../examples/README.md#memorybasicerl) shows context-editing configuration with application-owned storage. Clearing a service-side context block is separate from deleting local files.

Use the `context-management-2025-06-27` flag where the service requires it. Tool result clearing and thinking block clearing have different conditions. Inspect the response's applied edits and keep any data the application needs independently of the service's context window.

## Inspect applied edits

Use a conversation with prior tool results. A history that has not reached the trigger can return no applied edits.

Add `src/context_edit_guide.erl` to your application. Its caller owns the Client.

```erlang
-module(context_edit_guide).
-export([run/2]).

run(Client, History) ->
    {ok, Reply} = anthropic_client_beta_messages:create(Client, #{
        model => <<"claude-sonnet-5-5">>, max_tokens => 512, messages => History,
        betas => [<<"context-management-2025-06-27">>],
        context_management => #{edits => [#{
            type => <<"clear_tool_uses_20250919">>,
            trigger => #{type => <<"input_tokens">>, value => 30000},
            keep => #{type => <<"tool_uses">>, value => 3}
        }]}
    }),
    maps:get(<<"context_management">>, Reply, #{}).
```

## Related documentation

- [Context editing (Claude documentation)](https://platform.claude.com/docs/en/build-with-claude/context-editing)
- [Erlang documentation index](../README.md)
- [Messages parameters](../building-with-claude/messages.md#params)
