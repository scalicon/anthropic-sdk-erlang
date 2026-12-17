# Manage tool context

Keep tool results with the matching assistant turn and tool-use ID. The Messages runner tracks completed results for each turn so fetching the result again does not rerun the tool. Beta Messages context edits are service-side policy. A local thread history or cached result does not establish what the service will retain.

## Limit old tool results

Pass the conversation including tool-use and tool-result blocks. The service decides whether the trigger is reached. Retain any data your application needs outside the model history.

Add `src/tool_context_guide.erl` to your application. Its caller owns the Client.

```erlang
-module(tool_context_guide).
-export([run/2]).

run(Client, History) ->
    anthropic_client_beta_messages:create(Client, #{
        model => <<"claude-sonnet-5-5">>, max_tokens => 1024, messages => History,
        betas => [<<"context-management-2025-06-27">>],
        context_management => #{edits => [#{
            type => <<"clear_tool_uses_20250919">>,
            trigger => #{type => <<"input_tokens">>, value => 30000},
            keep => #{type => <<"tool_uses">>, value => 3}
        }]}
    }).
```

## Related documentation

- [Manage tool context (Claude documentation)](https://platform.claude.com/docs/en/agents-and-tools/tool-use/manage-tool-context)
- [Erlang documentation index](../README.md)
- [Messages runner](../tools/tool-runner.md)
