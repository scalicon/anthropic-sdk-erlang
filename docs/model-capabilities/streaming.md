# Stream a Message

## Streaming

Without streaming, `anthropic_client_messages:create/2` returns only when the whole message has been generated, which can take a long time for a long answer. With streaming, the API sends the message in small parts while it is being written, as [server-sent events](https://platform.claude.com/docs/en/api/messages-streaming). Your code gets the first words almost at once and can show them to the user straight away.

There are two ways to stream a message, the same two as in the [Python SDK](../PYTHON-ERLANG-API-MAPPING.md#messages):

| Erlang | Python | You get |
|--------|--------|---------|
| `anthropic_client_messages:create(Client, Params#{stream => true})` | `client.messages.create(stream=True)` | An `anthropic_stream:stream()`. It hands out the raw events of the API one by one and keeps nothing. |
| `anthropic_client_messages:stream(Client, Params)` | `client.messages.stream()` | An `anthropic_message_stream:stream()`. It hands out the same events, adds easier events on top of them (for example, the text added so far), and builds the complete message while you read. |

Which one to use:

- Use **`stream/2`** in most cases. It gives you the final message, its text, and tool calls with their input already decoded, without any work on your side.
- Use **`create/2` with `stream => true`** when you only need to pass the raw events on, for example to forward them to a browser, and don't need the final message.

### Step by step: print an answer while it is written

Open [messages_stream.erl](https://github.com/scalicon/anthropic-sdk-erlang/blob/main/examples/messages_stream.erl) for the complete example. From the project root, export `ANTHROPIC_API_KEY` and start `rebar3 shell`, then run:

```erlang
{ok, _} = application:ensure_all_started(anthropic).
c("examples/messages_stream.erl").
messages_stream:run().
```

`run/0` reads typed text and completed blocks, prints the accumulated Message from the same stream, then closes the stream and Client. `run_text/0` prints only text, and `run_final/0` returns the final Message.

### Use cases

These snippets assume an open `Client`. Blocks with function definitions are module fragments. Maps shown as results are illustrative. For complete runnable commands, see the [example index](../../examples/README.md#contents).

The snippets use this `Params`, and a `Client` from [`anthropic_client:new/1`](../reference/client.md#anthropic_clientnew1):

```erlang
Params = #{
    model => <<"claude-haiku-4-5-20251001">>,
    max_tokens => 1024,
    messages => [#{role => <<"user">>, content => <<"What is 2+2?">>}]
}.
```

#### Get the whole message, or only its text

When you don't need the pieces, but still want the answer to start arriving early (for example, to avoid a timeout on a long answer):

```erlang
{ok, Stream} = anthropic_client_messages:stream(Client, Params),
Result = anthropic_message_stream:get_final_message(Stream),
ok = anthropic_message_stream:close(Stream),
{ok, Message} = Result,
maps:get(<<"stop_reason">>, Message).
```

Only the text, with the text of every text block joined:

```erlang
{ok, Stream} = anthropic_client_messages:stream(Client, Params),
TextResult = anthropic_message_stream:get_final_text(Stream),
ok = anthropic_message_stream:close(Stream),
case TextResult of
    {ok, Text} -> io:format("~ts~n", [Text]);
    {error, no_text_content} -> io:format("The answer has no text blocks.~n");
    {error, Reason} -> io:format("Failed: ~p~n", [Reason])
end.
```

#### Print the text and keep the message

The owner can print text, read the terminal result from the same handle, then close:

```erlang
-module(stream_text_guide).
-export([run/2]).

run(Client, Params) ->
    {ok, Stream} = anthropic_client_messages:stream(Client, Params),
    Print = fun(Text, ok) -> io:format("~ts", [Text]), ok end,
    {ok, ok} = anthropic_message_stream:text_stream(Print, ok, Stream),
    Result = anthropic_message_stream:get_final_message(Stream),
    ok = anthropic_message_stream:close(Stream),
    Result.
```

In [messages_stream.erl](https://github.com/scalicon/anthropic-sdk-erlang/blob/main/examples/messages_stream.erl), `run/0` prints text and completed blocks, and `run_final/0` calls the final Message accessor directly.

#### Streaming a tool call

When the model calls a tool, the input of the call arrives in pieces of JSON. You don't have to join them: the derived `content_block_stop` event carries the whole block, with `input` already decoded into a map.

```erlang
-module(stream_tool_calls_guide).
-export([run/1]).

run(Client) ->
    Tools = [#{
        name => <<"get_weather">>,
        description => <<"Get the current weather in a city">>,
        input_schema => #{
            type => <<"object">>,
            properties => #{city => #{type => <<"string">>}},
            required => [<<"city">>]
        }
    }],
    {ok, Stream} = anthropic_client_messages:stream(Client, #{
        model => <<"claude-haiku-4-5-20251001">>,
        max_tokens => 1024,
        tools => Tools,
        messages => [#{role => <<"user">>, content => <<"What is the weather in Lviv?">>}]
    }),
    CallsResult = tool_calls(Stream, []),
    ok = anthropic_message_stream:close(Stream),
    CallsResult.

%% Collects every tool call of the answer.
tool_calls(Stream, Calls) ->
    case anthropic_message_stream:next(Stream) of
        {ok, #{type := content_block_stop,
               content_block := #{<<"type">> := <<"tool_use">>} = Call}, Next} ->
            tool_calls(Next, [Call | Calls]);
        {ok, _Event, Next} ->
            tool_calls(Next, Calls);
        eos ->
            {ok, lists:reverse(Calls)};
        {error, Reason} ->
            {error, Reason}
    end.
```

Each call is a map such as:

Illustrative Erlang result.

```erlang
#{<<"type">> => <<"tool_use">>,
  <<"id">> => <<"toolu_01T1x1fJ34qAmk2tNTrN7Up6">>,
  <<"name">> => <<"get_weather">>,
  <<"input">> => #{<<"city">> => <<"Lviv">>}}
```

Run the tool, then send its result back in a new request. The [tool use guide](https://platform.claude.com/docs/en/agents-and-tools/tool-use/overview) describes that loop. If the model sends JSON that does not parse, `next/1` returns `{error, {invalid_tool_input, Json}}`.

#### Stopping early

Call `close/1` when you don't need the rest of the answer, for example when the user cancels it. The request is cancelled, so the rest is never received. `current_message_snapshot/1` still gives the message as far as it got:

```erlang
{ok, Stream} = anthropic_client_messages:stream(Client, Params),
{ok, _MessageStart, Stream1} = anthropic_message_stream:next(Stream),
ok = anthropic_message_stream:close(Stream1),
Partial = anthropic_message_stream:current_message_snapshot(Stream1).
```

Don't call `next/1` on a stream after `close/1`. Calling `close/1` on a stream that has already ended does no harm.

#### Errors in the middle of an answer

The API can fail after the answer has started, for example when it is overloaded. The events that arrived before the error are returned first, then `next/1` returns `{error, {api_error, Body}}`, where `Body` is the decoded error:

```erlang
handle(Stream) ->
    case anthropic_message_stream:next(Stream) of
        {ok, _Event, Next} ->
            handle(Next);
        eos ->
            ok;
        {error, {api_error, #{<<"error">> := #{<<"type">> := <<"overloaded_error">>}}}} ->
            %% Try again later.
            {error, overloaded};
        {error, timeout} ->
            %% No part of the answer arrived within recv_timeout.
            {error, timeout};
        {error, Reason} ->
            {error, Reason}
    end.
```

The error types are listed in [Errors](https://platform.claude.com/docs/en/api/errors). After an error the stream is over; to try again, send the request again.

#### Reading in another process

A stream belongs to the process that opened it. To read an answer in a separate process, for example to keep a `gen_server` free, open the stream in that process and send the text to whoever needs it:

```erlang
start_reader(Client, Params, Parent) ->
    spawn_link(fun() ->
        {ok, Stream} = anthropic_client_messages:stream(Client, Params),
        Send = fun(Text, ok) -> Parent ! {text, self(), Text}, ok end,
        Result = anthropic_message_stream:text_stream(Send, ok, Stream),
        Cleanup = anthropic_message_stream:close(Stream),
        Parent ! {done, self(), Result, Cleanup}
    end).
```

The parent receives `{text, Reader, Text}` for each piece of text, then `{done, Reader, Result, Cleanup}`. Check the stream outcome and cleanup independently.

## Related documentation

- [Streaming Messages (Claude documentation)](https://platform.claude.com/docs/en/build-with-claude/streaming)
- [Streaming reference](../reference/streaming.md)
- [Runnable streaming example](../../examples/README.md#messages_streamerl)
- [Erlang documentation index](../README.md)
- [Messages request and result](../building-with-claude/messages.md)
