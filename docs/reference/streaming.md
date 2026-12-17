# Streaming reference

Read a raw SSE stream or a typed Message stream. The opening process owns both forms.

### Rules for every stream

- **One process.** The parts of the answer are delivered to the mailbox of the process that opened the stream. Call `next/1` and `close/1` from that same process. To read a stream in another process, open it in that process, see [Reading in another process](../model-capabilities/streaming.md#reading-in-another-process).
- **Read on demand.** The next part of the answer is read from the connection only when you call `next/1`. A slow reader does not fill its mailbox.
- **Timeouts.** The receive timeout bounds opening the answer and waiting for each part. An optional total request deadline also covers opening, retries and backoff through handoff. After handoff each read has its own timeout. See [Timeouts](#timeouts).
- **Close after use.** EOF normally releases the network lease. For typed streams, the owner still holds the terminal cache until `close/1` or owner exit. Close after collecting the final result, or close early to cancel and confirm release. Handle `{error, cleanup_timeout}` if cleanup cannot be confirmed. Close the Client separately.
- **One pass through events.** Each `next/1` returns the continuation. An older cursor keeps its own immutable snapshot and cannot replay events. Final accessors can reuse the cached terminal outcome on the original typed handle while it remains open.
- **Exceptions of your function.** If the function you pass to `text_stream/3` raises, the stream is closed and the exception reaches you as it was raised. You don't need to call `close/1` then.

### Events

An event is one part of the answer. `anthropic_stream:next/1` returns it as a map with binary keys, decoded from the JSON the API sent. Its `type` says what the event carries.

A typical complete Message uses this order:

1. `message_start`: the message begins. It holds the message with an empty `content`.
2. For each content block of the message (a text, a tool call, a thinking block, ...):
   1. `content_block_start`: the block begins. `index` is its position in `content`, starting from `0`.
   2. Any number of `content_block_delta`: a piece of the block.
   3. `content_block_stop`: the block is complete.
3. `message_delta`: the final details of the message, such as `stop_reason` and `usage`.
4. `message_stop`: the message is complete. The stream then reads through EOF.

Illustrative raw event sequence for a short answer, with one event per pull:

```text
#{<<"type">> => <<"message_start">>,
  <<"message">> => #{<<"id">> => <<"msg_011Cg7Y2g7E7nBAqVAqpNQau">>,
                     <<"type">> => <<"message">>,
                     <<"role">> => <<"assistant">>,
                     <<"model">> => <<"claude-haiku-4-5-20251001">>,
                     <<"content">> => [],
                     <<"stop_reason">> => null,
                     <<"stop_sequence">> => null,
                     <<"usage">> => #{<<"input_tokens">> => 13, <<"output_tokens">> => 1}}}

#{<<"type">> => <<"content_block_start">>,
  <<"index">> => 0,
  <<"content_block">> => #{<<"type">> => <<"text">>, <<"text">> => <<>>}}

#{<<"type">> => <<"content_block_delta">>,
  <<"index">> => 0,
  <<"delta">> => #{<<"type">> => <<"text_delta">>, <<"text">> => <<"2 + 2">>}}

#{<<"type">> => <<"content_block_delta">>,
  <<"index">> => 0,
  <<"delta">> => #{<<"type">> => <<"text_delta">>, <<"text">> => <<" = 4">>}}

#{<<"type">> => <<"content_block_stop">>, <<"index">> => 0}

#{<<"type">> => <<"message_delta">>,
  <<"delta">> => #{<<"stop_reason">> => <<"end_turn">>, <<"stop_sequence">> => null},
  <<"usage">> => #{<<"output_tokens">> => 13}}

#{<<"type">> => <<"message_stop">>}
```

The kind of piece a `content_block_delta` carries is the `type` of its `delta`:

| `delta` type | Block type | Carries |
|--------------|------------|---------|
| `text_delta` | `text` | `text`: a piece of the text. |
| `input_json_delta` | `tool_use` | `partial_json`: a piece of the JSON input of a tool call. The pieces only form valid JSON once the block is complete. |
| `thinking_delta` | `thinking` | `thinking`: a piece of the thinking of the model. |
| `signature_delta` | `thinking` | `signature`: the signature of the thinking block, sent once, before `content_block_stop`. |
| `citations_delta` | `text` | `citation`: a citation of the text block. |

Two kinds of events are handled for you:

- `ping` events keep the connection alive and are never returned.
- An `error` event ends the stream with `{error, {api_error, Body}}`, see [Reading a stream](#reading-a-stream).

Events of a type that this version of the SDK does not know yet are returned as they are, so new features of the API reach your code without an SDK update. All events and their fields are described in the [streaming reference](https://platform.claude.com/docs/en/api/messages-streaming).

### The message while it is written

`anthropic_client_messages:stream/2` sends the same request as `create/2` with `stream => true`. While you read the events, it also builds the message from them, so at the end you have the same message a request without streaming returns. It is the equivalent of `client.messages.stream` in the Python SDK.

`anthropic_message_stream:next/1` returns two kinds of events:

- **Raw events**, the same maps with binary keys that `anthropic_stream:next/1` returns, see [Events](#events).
- **Derived events**, maps with atom keys, built by the SDK to save you work. The `text` event, for example, carries the new piece of text and also all the text of its block so far.

Since one kind has atom keys and the other binary keys, a pattern such as `#{type := text}` can only match a derived event, and `#{<<"type">> := ...}` only a raw one.

Illustrative typed event sequence. Ellipses mark omitted fields:

```text
#{<<"type">> => <<"message_start">>, ...}                                  %% raw
#{<<"type">> => <<"content_block_start">>, <<"index">> => 0, ...}          %% raw
#{<<"type">> => <<"content_block_delta">>, <<"index">> => 0, ...}          %% raw
#{type => text, index => 0, text => <<"2 + 2">>, snapshot => <<"2 + 2">>}  %% derived
#{<<"type">> => <<"content_block_delta">>, <<"index">> => 0, ...}          %% raw
#{type => text, index => 0, text => <<" = 4">>, snapshot => <<"2 + 2 = 4">>}
#{type => content_block_stop, index => 0,
  content_block => #{<<"type">> => <<"text">>, <<"text">> => <<"2 + 2 = 4">>}}
#{<<"type">> => <<"message_delta">>, ...}                                  %% raw
#{type => message_stop, message => Message}                                %% derived
```

Each `content_block_delta` is followed by its derived event. The raw `content_block_stop` and `message_stop` are **replaced** by derived events of the same name that carry the complete block and the complete message, as in the Python SDK, so each stop arrives only once.

| Derived event | When | Carries |
|---------------|------|---------|
| `#{type => text, index, text, snapshot}` | After a `text_delta`. | `text`: the new piece. `snapshot`: all the text of the block so far. |
| `#{type => thinking, index, thinking, snapshot}` | After a `thinking_delta`. | `thinking`: the new piece. `snapshot`: all the thinking of the block so far. |
| `#{type => input_json, index, partial_json, snapshot}` | After an `input_json_delta`. | `partial_json`: the new piece of JSON. `snapshot`: all the JSON of the tool call so far, as a binary. The Python SDK gives a partially parsed object here instead; in Erlang, wait for `content_block_stop` to get the decoded input. |
| `#{type => citation, index, citation, snapshot}` | After a `citations_delta`. | `citation`: the new citation. `snapshot`: all citations of the block so far. |
| `#{type => signature, index, signature}` | After a `signature_delta`. | `signature`: the signature of the thinking block. |
| `#{type => content_block_stop, index, content_block}` | Instead of the raw `content_block_stop`. | `content_block`: the complete block. For a tool call, `input` is the decoded JSON map. |
| `#{type => message_stop, message}` | Instead of the raw `message_stop`. | `message`: the complete message, the same map as the [Response](../building-with-claude/messages.md#response) of `create/2`. |

You rarely need to call `next/1` yourself. These functions read the stream for you and are named after the [streaming helpers](../PYTHON-ERLANG-API-MAPPING.md#stream-operations) of the Python SDK:

| Erlang | Python | Does |
|--------|--------|------|
| [`next/1`](#anthropic_message_streamnext1) | `for event in stream` | Returns the next raw or derived event. |
| [`text_stream/3`](#anthropic_message_streamtext_stream3) | `stream.text_stream` | Reads the rest of the stream and calls your function with each piece of text. |
| [`get_final_message/1`](#anthropic_message_streamget_final_message1) | `stream.get_final_message()` | Reads the rest of the stream and returns the complete message. |
| [`get_final_text/1`](#anthropic_message_streamget_final_text1) | `stream.get_final_text()` | Reads the rest of the stream and returns the text of the message. |
| [`current_message_snapshot/1`](#anthropic_message_streamcurrent_message_snapshot1) | `stream.current_message_snapshot` | Returns the message as built from the events read so far. |
| [`close/1`](#anthropic_message_streamclose1) | `stream.close()` | Stops the stream before the answer is complete. |

### Python streaming reference

See the [pinned streaming mapping](../PYTHON-ERLANG-API-MAPPING.md#stream-operations) for Python v2.18.0. Erlang exposes explicit cursor continuations and owner-side close. A derived `input_json` event keeps its binary prefix as `snapshot` and can also include a decoded `parsed_snapshot`.

#### Timeouts

`recv_timeout` of the client (`60000` milliseconds by default) works differently for a stream than for a request without streaming:

| Request | `recv_timeout` is the time allowed for |
|---------|----------------------------------------|
| `create/2` without `stream` | The whole answer. |
| `create/2` with `stream => true`, `stream/2` | The answer to start, and then each next part of it. |

So a stream can run much longer than `recv_timeout`, as long as the parts keep coming. When no part arrives in time, `next/1` returns `{error, timeout}` and the request is cancelled. `connect_timeout` is the time allowed to connect, as for any request.

### Opening a stream

`create/2` with `stream => true` and `stream/2` return:

| Result | When |
|--------|------|
| `{ok, Stream}` | The answer has started. Read it with `next/1`. |
| `{error, {http_error, Error}}` | The API refused the request, for example because of a wrong API key or a missing parameter. See [HTTP errors](errors.md#http-errors). |
| `{error, timeout}` | The answer did not start within `recv_timeout`. |
| `{error, {not_a_stream, Body}}` | The server answered with a success status other than `200` and sent the whole body at once. The Anthropic API does not do this; it can happen with a proxy in between. |
| `{error, {invalid_content_type, ContentType}}` | The server answered `200` but its `Content-Type` is not `text/event-stream` (parameters such as `charset` are ignored), for example the HTML page of a proxy. An answer with no `Content-Type` is accepted as a stream. |
| `{error, Reason}` | The request did not get an answer, for example a refused connection. `Reason` is the transport error. |
| `{error, <<"Missed required fields for message API. Please provide model, max_tokens, messages.">>}` | `Params` has no `model`, `max_tokens` or `messages` key. No request is sent. |

### Reading a stream

`anthropic_stream:next/1` and `anthropic_message_stream:next/1` return:

| Result | When |
|--------|------|
| `{ok, Event, Stream}` | The next event. Pass `Stream` to the next call. |
| `eos` | The answer is complete. |
| `{error, {api_error, Body}}` | The API reported an error in the middle of the answer, for example an overloaded server. `Body` is the decoded error, such as `#{<<"type">> => <<"error">>, <<"error">> => #{<<"type">> => <<"overloaded_error">>, <<"message">> => <<"Overloaded">>}}`. The events that arrived before it are returned first. |
| `{error, {invalid_event, Data}}` | An event is not valid JSON. `Data` is the event as received. |
| `{error, timeout}` | No part of the answer arrived within `recv_timeout`. |
| `{error, Reason}` | The connection failed. `Reason` is the transport error. |

`anthropic_message_stream:next/1` also builds the message, which fails when the events of the answer do not fit together:

| Result | When |
|--------|------|
| `{error, {unexpected_event, Type}}` | The first event is not `message_start`. |
| `{error, {unknown_content_block, Index}}` | An event belongs to a content block that never started. |
| `{error, {invalid_tool_input, Json}}` | The JSON input of a tool call does not parse once the call is complete. |
| `{error, {incomplete_tool_input, Index}}` | `message_stop` arrived while the tool call at `Index` had no `content_block_stop`. |
| `{error, {incomplete_message, Snapshot}}` | The response ended before `message_stop`, so the message is cut short. `Snapshot` is the message as far as it got. |

A typed stream yields `eos` on a completed Message or an empty stream. Its final accessor distinguishes an empty stream with `{error, empty_stream}`. Once a Message starts, the final result requires `message_stop`. `get_final_message/1` and `get_final_text/1` return `{error, {incomplete_message, Snapshot}}` for a cut answer and never a partial message as `{ok, _}`. To keep the partial text after a cut or a cancellation, use the `Snapshot` of the error, or [`current_message_snapshot/1`](#anthropic_message_streamcurrent_message_snapshot1) of the stream you cancelled with `close/1`. A missing text-block stop alone does not invalidate a completed Message. Tool input has the stronger completion rules listed above. `anthropic_stream` (raw events) does not know about messages and returns `eos` at the end of the body.

After `eos` or an error, stop reading. A terminal error can carry its own cleanup result. Follow the [close rules](#rules-for-every-stream) for typed handles.

## `anthropic_client_messages:stream/2`

Erlang specification.

```erlang
-spec stream(Client :: anthropic_client:client(), Params :: message_params()) ->
    {ok, anthropic_message_stream:stream()} | {error, term()}.
```

Creates a message and streams it, building the message while it is read. It sends the same request as [`create/2`](../building-with-claude/messages.md#anthropic_client_messagescreate2) with `stream => true`. The Python SDK equivalent is `client.messages.stream`.

`Client` and `Params` are the same as for `create/2`. You don't need to put `stream` into `Params`; this function sets it.

Returns `{ok, Stream}` once the answer has started, or an error, see [Opening a stream](#opening-a-stream). Read `Stream` with the functions of `anthropic_message_stream` below, from the same process.

```erlang
{ok, Stream} = anthropic_client_messages:stream(Client, #{
    model => <<"claude-haiku-4-5-20251001">>,
    max_tokens => 1024,
    messages => [#{role => <<"user">>, content => <<"What is 2+2?">>}]
}),
{ok, Text} = anthropic_message_stream:get_final_text(Stream).
```

## `anthropic_stream:next/1`

Erlang specification.

```erlang
-spec next(Stream :: anthropic_stream:stream()) ->
    {ok, anthropic_stream:event(), anthropic_stream:stream()} | eos | {error, term()}.
```

Returns the next raw event of a stream opened with [`create/2`](../building-with-claude/messages.md#anthropic_client_messagescreate2) and `stream => true`. The event is a map with binary keys, see [Events](#events). It waits up to `recv_timeout` of the client for the next part of the answer.

Returns `{ok, Event, Next}`, `eos` when the answer is complete, or an error, see [Reading a stream](#reading-a-stream). Pass `Next` to the following call.

Malformed fields used by typed SSE processing return `{error, {stream_error, #{reason := {invalid_stream_event, Type}, cleanup := Cleanup}}}`. Unexpected internal failures use `stream_decoding_failed` or `stream_projection_failed` as the reason. `Cleanup` is `confirmed` when the lease release is acknowledged and `unconfirmed` otherwise. When release cannot be confirmed, the same envelope preserves the original processing error independently. Subsequent reads by the owner return the cached error.

```erlang
{ok, Stream} = anthropic_client_messages:create(Client, Params#{stream => true}),
{ok, #{<<"type">> := <<"message_start">>, <<"message">> := Message}, Stream1} =
    anthropic_stream:next(Stream),
io:format("message ~ts started~n", [maps:get(<<"id">>, Message)]).
```

A complete loop over all events is in [Step by step](../model-capabilities/streaming.md#step-by-step-print-an-answer-while-it-is-written).

## `anthropic_stream:next_raw/1`

Pulls one SSE event from the existing stream, returning `{ok, Event, NextStream}`, `eos` or `{error, Reason}`. The event map contains `event`, binary `data`, the last `id`, integer `retry` (or `undefined`) and original `raw` lines without delimiters. Use this for pings, comments attached to events, or data that should be inspected before JSON decoding. Invalid UTF-8 terminates either pull mode with `{error, invalid_utf8}` after release. If release cannot be confirmed, the pull returns the cleanup error. Both pull functions consume the same stream. Use the handle returned by the most recent pull and close it if stopping early.

## `anthropic_stream:close/1`

Erlang specification.

```erlang
-spec close(Stream :: anthropic_stream:stream()) -> ok | {error, cleanup_timeout | invalid_stream_owner}.
```

Stops a stream opened with `create/2` and `stream => true` before the answer is complete. The request is cancelled and the rest of the answer is not read. The driver discards late messages for this stream. Closing a stream that has already ended does no harm. An unconfirmed cancellation returns `{error, cleanup_timeout}`.

```erlang
{ok, Stream} = anthropic_client_messages:create(Client, Params#{stream => true}),
{ok, _MessageStart, Stream1} = anthropic_stream:next(Stream),
ok = anthropic_stream:close(Stream1).
```

## `anthropic_message_stream:next/1`

Erlang specification.

```erlang
-spec next(Stream :: anthropic_message_stream:stream()) ->
    {ok, anthropic_message_stream:item(), anthropic_message_stream:stream()} | eos | {error, term()}.
```

Returns the next event of a stream opened with [`stream/2`](#anthropic_client_messagesstream2): a raw event with binary keys or a derived event with atom keys, see [The message while it is written](#the-message-while-it-is-written). Every event read also updates the message the stream builds, see [`current_message_snapshot/1`](#anthropic_message_streamcurrent_message_snapshot1). The Python SDK equivalent is iterating over the stream: `for event in stream`.

Returns `{ok, Event, Next}`, `eos` when the answer is complete, or an error, see [Reading a stream](#reading-a-stream). Pass `Next` to the following call.

```erlang
{ok, Stream} = anthropic_client_messages:stream(Client, Params),
{ok, #{<<"type">> := <<"message_start">>}, Stream1} = anthropic_message_stream:next(Stream).
```

Complete loops are in [Use cases](../model-capabilities/streaming.md#use-cases).

## `anthropic_message_stream:text_stream/3`

Erlang specification.

```erlang
-spec text_stream(Fun, Acc0 :: term(), Stream :: anthropic_message_stream:stream()) ->
    {ok, Acc :: term()} | {error, term()}
    when Fun :: fun((Text :: binary(), Acc :: term()) -> NewAcc :: term()).
```

Reads the rest of the stream and calls `Fun` with each new piece of text, like `lists:foldl/3`: `Fun` gets the piece and the accumulator, and returns the new accumulator. Everything else in the answer, such as tool calls or thinking, is skipped. The Python SDK equivalent is `stream.text_stream`.

Returns `{ok, Acc}` with the last accumulator when the answer is complete, or an error of [`next/1`](#anthropic_message_streamnext1).

Print the text as it arrives:

```erlang
{ok, Stream} = anthropic_client_messages:stream(Client, Params),
Print = fun(Text, ok) -> io:format("~ts", [Text]), ok end,
PrintResult = anthropic_message_stream:text_stream(Print, ok, Stream),
ok = anthropic_message_stream:close(Stream),
PrintResult.
```

Count the pieces while printing them:

```erlang
{ok, Stream} = anthropic_client_messages:stream(Client, Params),
Count = fun(Text, N) -> io:format("~ts", [Text]), N + 1 end,
CountResult = anthropic_message_stream:text_stream(Count, 0, Stream),
ok = anthropic_message_stream:close(Stream),
CountResult.
```

If `Fun` raises, the stream is closed and the exception reaches the caller with its class, reason and stacktrace. The stream closes if the callback raises. On a normal return, close it when the final result is no longer needed.

`text_stream/3` returns only the accumulator, not the message. To get both, see [Print the text and keep the message](../model-capabilities/streaming.md#print-the-text-and-keep-the-message).

## `anthropic_message_stream:get_final_message/1`

Erlang specification.

```erlang
-spec get_final_message(Stream :: anthropic_message_stream:stream()) ->
    {ok, #{binary() => json:decode_value()}} | {error, term()}.
```

Reads the rest of the stream and returns the complete message. The message is the same map as the [Response](../building-with-claude/messages.md#response) of `create/2` without streaming: `content` holds every content block, with the input of tool calls decoded, and `usage` holds the final token counts. The Python SDK equivalent is `stream.get_final_message()`.

Returns `{ok, Message}` only once `message_stop` arrived, an error of [`next/1`](#anthropic_message_streamnext1) such as `{error, {incomplete_message, Snapshot}}` when the answer was cut short, or `{error, empty_stream}` when the answer ended without any event.

```erlang
{ok, Stream} = anthropic_client_messages:stream(Client, Params),
FinalResult = anthropic_message_stream:get_final_message(Stream),
ok = anthropic_message_stream:close(Stream),
{ok, #{<<"usage">> := #{<<"output_tokens">> := OutputTokens}}} = FinalResult.
```

## `anthropic_message_stream:get_final_text/1`

Erlang specification.

```erlang
-spec get_final_text(Stream :: anthropic_message_stream:stream()) ->
    {ok, binary()} | {error, term()}.
```

Reads the rest of the stream and returns the text of the message: the text of every text block, joined. The Python SDK equivalent is `stream.get_final_text()`.

Returns `{ok, Text}`, an error of [`get_final_message/1`](#anthropic_message_streamget_final_message1), or `{error, no_text_content}` when the message has no text block at all, because the model only called a tool or only thought. Use `get_final_message/1` to read such a message.

```erlang
{ok, Stream} = anthropic_client_messages:stream(Client, Params),
FinalText = anthropic_message_stream:get_final_text(Stream),
ok = anthropic_message_stream:close(Stream),
{ok, Text} = FinalText,
io:format("~ts~n", [Text]).
```

## `anthropic_message_stream:current_message_snapshot/1`

Erlang specification.

```erlang
-spec current_message_snapshot(Stream :: anthropic_message_stream:stream()) ->
    #{binary() => json:decode_value()} | undefined.
```

Returns the message as built from the events read so far, without reading any further. Before the first event it is `undefined`. While the answer is being written, the last block of `content` is the one being written, and `stop_reason` is `null`. The last continuation after consuming `message_stop` holds the complete Message. Earlier cursors keep their earlier snapshots, even if a final accessor can now return the cached Message. The Python SDK equivalent is `stream.current_message_snapshot`.

Use it to keep what has arrived when you stop early:

```erlang
{ok, Stream} = anthropic_client_messages:stream(Client, Params),
{ok, _, Stream1} = anthropic_message_stream:next(Stream),
{ok, _, Stream2} = anthropic_message_stream:next(Stream1),
ok = anthropic_message_stream:close(Stream2),
Partial = anthropic_message_stream:current_message_snapshot(Stream2).
```

## `anthropic_message_stream:close/1`

Erlang specification.

```erlang
-spec close(Stream :: anthropic_message_stream:stream()) ->
    ok | {error, cleanup_timeout | invalid_stream_owner}.
```

Releases the typed stream terminal cache and, if the network lease is still active, cancels and releases it. Call from the owner even after successful EOF. The message built so far stays available from [`current_message_snapshot/1`](#anthropic_message_streamcurrent_message_snapshot1). The Python SDK equivalent is `stream.close()`. A successful close returns `ok`. Handle `{error, cleanup_timeout}` if cleanup cannot be confirmed and `{error, invalid_stream_owner}` if a different process attempts the close.

## Metadata and snapshots

`anthropic_stream:metadata/1` and `anthropic_message_stream:metadata/1` expose the opening response. Use `anthropic_message_stream:until_done/1` to drain, or `anthropic_message_stream:get_final_parsed_message/1` to obtain the final structured result. `anthropic_message_stream:parsed_snapshot/1,2` parse the derived text prefix, including an unfinished value string. A tool delta's binary `snapshot` is kept and successful partial JSON appears separately as `parsed_snapshot`. Automatic tool projection and explicit prefix helpers have a configurable `snapshot_limits.max_parse_bytes` (default 1 MiB, 0–4,294,967,295, undefined inherits from the default). The budget applies per parse and leaves stream accumulation and delivery unchanged. Over-budget explicit calls return `{error, snapshot_limit}`.

Final accessors use the [typed stream terminal cache](#rules-for-every-stream).

## Related documentation

- [Streaming messages](https://platform.claude.com/docs/en/build-with-claude/streaming)
- [Erlang documentation index](../README.md)
- [Pinned API mapping](../PYTHON-ERLANG-API-MAPPING.md)
