# Mid-conversation messages

The service distinguishes a `system` role in Messages from a `system.message` event in Managed Sessions. The pinned schemas carry both representations. For Messages, use the top-level `system` field for instructions that apply from the start. To introduce a later instruction without rewriting the earlier prefix, use a `<<"system">>` entry immediately after an eligible turn. The upstream guide defines eligible placements and models.



## Send an updated instruction

Use a model that supports this role and a history ending at a service-eligible placement. The returned result can be a service validation error for an unsupported model or position.

Add `src/mid_conversation_guide.erl` to your application. Its caller owns the Client.

```erlang
-module(mid_conversation_guide).
-export([run/3]).

run(Client, Model, History) ->
    anthropic_client_messages:create(Client, #{
        model => Model, max_tokens => 512,
        messages => History ++ [
            #{role => <<"system">>, content => <<"Use metric units for the rest of this conversation.">>}
        ]
    }).
```

## Related documentation

- [Mid-conversation messages (Claude documentation)](https://platform.claude.com/docs/en/build-with-claude/mid-conversation-system-messages)
- [Erlang documentation index](../README.md)
- [Messages parameters](../building-with-claude/messages.md#params)
