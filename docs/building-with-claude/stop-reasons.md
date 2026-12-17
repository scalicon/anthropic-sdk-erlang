# Stop reasons and fallback

Read the stop reason before deciding to continue a conversation, run tools or treat a result as truncated. For refusal and fallback behavior, see [Refusals and fallback](fallbacks.md).

### Message completion

Inspect `maps:get(<<"stop_reason">>, Message)` on a buffered Message or on the Message returned by `anthropic_message_stream:get_final_message/1`. HTTP 200, a successful SDK return and SSE `message_stop` each describe a different layer of completion.

| Stop reason | What to do |
|---|---|
| `<<"end_turn">>` | The model ended its turn normally. Check the content your application needs. |
| `<<"max_tokens">>` | The generation budget was exhausted. Treat the result as potentially truncated. |
| `<<"tool_use">>` | Process the requested client tool calls and submit their results to continue. |
| `<<"stop_sequence">>` | A configured stop sequence ended generation. Inspect `stop_sequence` when it matters. |
| Other values | Handle service-specific reasons such as `pause_turn` and preserve unrecognized values. |

## Route a completed response

Pass the decoded Message from create or the final typed stream accessor. This application function classifies the outcome and decides no retries itself.

Add `src/stop_reason_guide.erl` to your application. This helper only inspects the decoded Message.

```erlang
-module(stop_reason_guide).
-export([run/1]).

run(#{<<"stop_reason">> := <<"end_turn">>}) -> complete;
run(#{<<"stop_reason">> := <<"max_tokens">>, <<"content">> := Content}) ->
    {truncated, Content};
run(#{<<"stop_reason">> := <<"tool_use">>, <<"content">> := Content}) ->
    {execute, [Call || #{<<"type">> := <<"tool_use">>} = Call <- Content]};
run(#{<<"stop_reason">> := <<"pause_turn">>} = Message) ->
    {resume, Message};
run(#{<<"stop_reason">> := <<"refusal">>} = Message) ->
    {refused, maps:get(<<"stop_details">>, Message, null)};
run(#{<<"stop_reason">> := Other}) -> {stop, Other}.
```

## Related documentation

- [Stop reasons and fallback (Claude documentation)](https://platform.claude.com/docs/en/build-with-claude/handling-stop-reasons)
- [Erlang documentation index](../README.md)
- [Messages request options](../reference/request-options.md)
