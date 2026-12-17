# Thinking and effort

Set the supported thinking mode on Messages Params and read thinking separately from the visible answer.

## Effort

Use the model-supported `output_config.effort` selection to adjust effort independently of the output token cap. Omit it to use the service default. The upstream guide lists current model support.

## Extended thinking

With [extended thinking](https://platform.claude.com/docs/en/build-with-claude/thinking), the stream can yield `thinking` events before `text` events. Choose a configuration that the selected model supports. See the service's model-specific guidance before using legacy manual mode.

| Mode | Params value | Budget |
|---|---|---|
| Adaptive | `#{type => <<"adaptive">>}` | The model manages thinking within the request's output budget. Omit `budget_tokens`. |
| Manual | `#{type => <<"enabled">>, budget_tokens => N}` | Use at least 1024 tokens and keep the budget below `max_tokens`. Supported only on compatible models. |
| Disabled | `#{type => <<"disabled">>}` | No thinking budget. |

With a model that supports adaptive thinking, pass the prompt to this module. Close the stream after consuming the result.

```erlang
-module(thinking_guide).
-export([run/2]).

run(Client, Prompt) ->
    {ok, Stream} = anthropic_client_messages:stream(Client, #{
        model => <<"claude-sonnet-5-5">>, max_tokens => 4096,
        thinking => #{type => <<"adaptive">>},
        messages => [#{role => <<"user">>, content => Prompt}]
    }),
    Result = print_thinking(Stream),
    ok = anthropic_message_stream:close(Stream),
    Result.

print_thinking(Stream) ->
    case anthropic_message_stream:next(Stream) of
        {ok, #{type := thinking, thinking := Thinking}, Next} ->
            io:format("[thinking] ~ts", [Thinking]),
            print_thinking(Next);
        {ok, #{type := text, text := Text}, Next} ->
            io:format("~ts", [Text]),
            print_thinking(Next);
        {ok, _Event, Next} ->
            print_thinking(Next);
        eos ->
            ok;
        {error, Reason} ->
            {error, Reason}
    end.
```

## Related documentation

- [Effort (Claude documentation)](https://platform.claude.com/docs/en/build-with-claude/effort)
- [Thinking (Claude documentation)](https://platform.claude.com/docs/en/build-with-claude/thinking)
- [Adaptive thinking example](../../examples/README.md#thinking_streamerl)
- [Erlang documentation index](../README.md)
- [Messages request and result](../building-with-claude/messages.md)
