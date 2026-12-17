# Context windows

Track input history in your application or use [message threads](message-threads.md). Estimate tokens for a candidate request with [token counting](token-counting.md) and inspect actual usage after a request. Model window sizes and model-specific input rules can change. Check the service's model guidance before selecting a history budget.

## Compare estimated and observed usage

Pass a conversation history that fits the selected model. The first request counts input. The second generates a Message and reports observed usage.

Add `src/context_budget_guide.erl` to your application. Its caller owns the Client.

```erlang
-module(context_budget_guide).
-export([run/2]).

run(Client, History) ->
    Params = #{model => <<"claude-sonnet-5-5">>, messages => History},
    {ok, #{<<"input_tokens">> := InputTokens}} =
        anthropic_client_messages:count_tokens(Client, Params),
    {ok, #{<<"usage">> := Usage} = Message} =
        anthropic_client_messages:create(Client, Params#{max_tokens => 512}),
    #{estimated_input => InputTokens, observed_usage => Usage, message => Message}.
```

## Related documentation

- [Context windows (Claude documentation)](https://platform.claude.com/docs/en/build-with-claude/context-windows)
- [Erlang documentation index](../README.md)
- [Messages parameters](../building-with-claude/messages.md#params)
