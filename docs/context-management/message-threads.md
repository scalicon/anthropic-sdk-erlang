# Message threads

## Thread operations

`anthropic_client_beta_messages:thread/2,3` constructs an immutable conversation view. The Params map requires `model` and `max_tokens`, and `messages` defaults to `[]`. After a buffered turn, use the returned next thread to continue:

```erlang
{ok, Initial} = anthropic_client_beta_messages:thread(
    Client, #{model => <<"claude-sonnet-4-6">>, max_tokens => 128}
),
Turn = #{messages => [#{role => <<"user">>, content => <<"Hello">>}]},
{ok, Message, Next} = anthropic_message_thread:send(Initial, Turn, #{}).
```

Construction and `append/2`, `update/2`, `fork/1`, `state/1` and `params/1` are local. The fork starts a new server thread on its first turn, with the copied history, staged messages and request settings. An unthreaded fork stays unthreaded. `params/1` returns `#{params := Params, options := Options}` with full staged and recorded history. The inner `params` map contains wire tool definitions. The optional outer `tools` list retains runnable bindings and wire-only definitions in order. Pass `tools` to `update/2` to replace the registered tool list. Definitions are kept in the supplied wire order. If more than one registered callable has a name, the last callable handles it. `send/3` and `parse/3` return the new view on success. A continuing thread sends staged input with the preceding Message ID. A recognized thread rejection can replay recorded history within the original total deadline. The default `unsupported_request_behavior` is `error`. Set it to `continue_unthreaded` to continue without a server thread when a specific unsupported-request response arrives or the server loses a just-recreated thread. Close the shared Client through its owner.

If local structured validation fails after a complete server reply, `parse/3` returns `{error, {thread_request, Failure}}`. `Failure.reason` contains the structured output error and successful earlier projections. `Failure.partial` holds the unmodified Message, and `Failure.thread` advances past its ID. Continue from that returned view to follow the server's conversation. The input view remains unchanged.

`anthropic_message_thread:stream/3` returns an owned message stream and a `finish` function. Pass the current cursor to `finish` to get the final parsed message and the next view. If the stream ends after a message starts, a failed `finish` can return `{error, {thread_request, Failure}}` with `reason`, `cleanup`, `partial` and a recovery `thread`. The partial snapshot contains the observed Message and the count of completed blocks. The recovery view keeps complete blocks and any unfinished text while discarding unfinished tool input. A new turn with no additional messages retries the unanswered input on a new server thread. A turn with additional messages keeps the partial reply in history. The thread passed to `stream/3` remains immutable.

## Continue from the returned thread

Keep the next thread value after every send. Use fork/1 when you need to start an independent continuation.

Add `src/thread_guide.erl` to your application. Its caller owns the Client.

```erlang
-module(thread_guide).
-export([run/1]).

run(Client) ->
    {ok, Initial} = anthropic_client_beta_messages:thread(Client, #{
        model => <<"claude-sonnet-5-5">>, max_tokens => 256
    }),
    {ok, _, Next} = anthropic_message_thread:send(Initial, #{
        messages => [#{role => <<"user">>, content => <<"Name a source of renewable energy.">>}]
    }, #{}),
    anthropic_message_thread:send(Next, #{
        messages => [#{role => <<"user">>, content => <<"Explain how it works.">>}]
    }, #{}).
```

## Related documentation

- [Message threads (Claude documentation)](https://platform.claude.com/docs/en/build-with-claude/message-threads)
- [Erlang documentation index](../README.md)
- [Messages parameters](../building-with-claude/messages.md#params)
