%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT

-module(anthropic_message_stream).

-moduledoc """
A streamed message, read one item at a time and accumulated along the way.

This is the Erlang counterpart of `MessageStream` in the Python SDK, which
`client.messages.stream` yields. It wraps an `anthropic_stream:stream()` and
folds every raw event into the snapshot of the message with
`anthropic_message_accumulator`, so the stream ends with the same message a
request without `stream` returns.

```erlang
{ok, Stream} = anthropic_client_messages:stream(Client, Params),
{ok, Item, Stream1} = anthropic_message_stream:next(Stream),
...
{ok, Message} = anthropic_message_stream:get_final_message(StreamN).
```

The functions are named after the
[streaming helpers](https://platform.claude.com/docs/en/cli-sdks-libraries/sdks/python#streaming-helpers)
of the Python SDK: `text_stream/3`, `get_final_message/1`, `get_final_text/1`
and `current_message_snapshot/1`.

`next/1` hands out the raw events, each `content_block_delta` followed by the
event derived from it, except `content_block_stop` and `message_stop`, which
are replaced by derived events that carry the complete block or message, see
`anthropic_message_accumulator:build_events/2`. Raw events have binary keys
and derived ones atom keys, so a clause can only match the kind it means.

Like `anthropic_stream`, it must be read from the process that opened it.

Unlike `MessageStream`, the stream is a value, not a mutable object: each
`next/1` returns the stream to continue with, and the stream is read once.
`text_stream/3`, `get_final_message/1` and `get_final_text/1` read it to the
end, so it cannot be read again after them.
""".

-export([
    new/1,
    next/1,
    current_message_snapshot/1,
    get_final_message/1,
    get_final_text/1,
    text_stream/3,
    close/1
]).

-export_type([stream/0, item/0]).

-doc "A raw event of the API, or an event derived from it.".
-type item() :: anthropic_stream:event() | anthropic_message_accumulator:derived_event().

-doc "A message stream. Create it with `new/1` and thread it through `next/1`.".
-opaque stream() :: #{
    raw := anthropic_stream:stream(),
    snapshot := anthropic_message_accumulator:snapshot(),
    pending := [item()],
    stopped := boolean()
}.

-doc """
Wraps an open raw stream, from which no event has been read yet.

Internal to `anthropic_client_messages:stream/2`, which users open a message
stream with.
""".
-spec new(Raw :: anthropic_stream:stream()) -> stream().
new(Raw) ->
    #{raw => Raw, snapshot => undefined, pending => [], stopped => false}.

-doc """
Returns the next item of the stream.

Returns `{ok, Item, Stream}`, `eos` once the message is complete, an error of
`anthropic_stream:next/1`, or an error of
`anthropic_message_accumulator:accumulate/2` when the answer is not well
formed, such as `{error, {invalid_tool_input, Json}}`; the request is closed
then.

`eos` means `message_stop` arrived. When the HTTP body ends after some events
but before it, the answer was cut short and the result is
`{error, {incomplete_message, Snapshot}}`, where `Snapshot` is the message as
far as it got. A body without any event is `eos`, which
`get_final_message/1` reports as `{error, empty_stream}`.
""".
-spec next(Stream :: stream()) -> {ok, item(), stream()} | eos | {error, term()}.
next(#{pending := [Item | Rest]} = Stream) ->
    {ok, Item, Stream#{pending := Rest}};
next(#{raw := Raw, snapshot := Snapshot, stopped := Stopped} = Stream) ->
    case anthropic_stream:next(Raw) of
        {ok, Event, NewRaw} ->
            case anthropic_message_accumulator:accumulate(Event, Snapshot) of
                {ok, Updated} ->
                    Items = anthropic_message_accumulator:build_events(Event, Updated),
                    next(Stream#{
                        raw := NewRaw,
                        snapshot := Updated,
                        pending := Items,
                        stopped := Stopped orelse is_message_stop(Event)
                    });
                {error, _} = Error ->
                    _ = anthropic_stream:close(NewRaw),
                    Error
            end;
        eos when Stopped; Snapshot =:= undefined ->
            eos;
        eos ->
            {error, {incomplete_message, Snapshot}};
        Other ->
            Other
    end.

-doc """
The message as it stands after the items read so far, or `undefined` before
the first one. This is `current_message_snapshot` of the Python SDK.
""".
-spec current_message_snapshot(Stream :: stream()) -> anthropic_message_accumulator:snapshot().
current_message_snapshot(#{snapshot := Snapshot}) ->
    Snapshot.

-doc """
Reads the rest of the stream and returns the message it describes.

This is `get_final_message()` of the Python SDK. Returns `{ok, Message}` only
when `message_stop` arrived, an error of `next/1` such as
`{error, {incomplete_message, Snapshot}}` when the answer ended before it, or
`{error, empty_stream}` when the answer carried no event at all.
""".
-spec get_final_message(Stream :: stream()) ->
    {ok, anthropic_message_accumulator:message()} | {error, term()}.
get_final_message(Stream) ->
    case next(Stream) of
        {ok, _, NewStream} -> get_final_message(NewStream);
        eos -> final_snapshot(current_message_snapshot(Stream));
        {error, _} = Error -> Error
    end.

-doc """
Reads the rest of the stream and returns the text of the message.

This is `get_final_text()` of the Python SDK: the `text` of every text block of
the message, joined. Returns `{ok, Text}`, an error of `get_final_message/1`,
or `{error, no_text_content}` when the message carries no text block at all,
because the turn was a tool call or a thinking block only.
""".
-spec get_final_text(Stream :: stream()) -> {ok, binary()} | {error, term()}.
get_final_text(Stream) ->
    case get_final_message(Stream) of
        {ok, #{<<"content">> := Content}} ->
            case [Text || #{<<"type">> := <<"text">>, <<"text">> := Text} <- Content] of
                [] -> {error, no_text_content};
                Texts -> {ok, iolist_to_binary(Texts)}
            end;
        {error, _} = Error ->
            Error
    end.

-doc """
Reads the rest of the stream and folds `Fun` over the text of it.

This is `text_stream` of the Python SDK: `Fun` is called with each fragment of
text and the accumulator, and everything else the answer carries is passed
over. Returns `{ok, Acc}` or an error of `next/1`.

```erlang
Print = fun(Text, ok) -> io:format("~ts", [Text]), ok end,
{ok, ok} = anthropic_message_stream:text_stream(Print, ok, Stream).
```

An exception of `Fun` closes the stream and is raised again as it is, with
its class, reason and stacktrace, so `Fun` can also stop the stream early
with `throw/1`.

Unlike the Python SDK, the stream cannot be read again afterwards, so it gives
only the text. To print the text and keep the message too, read the stream
with `next/1` and take `current_message_snapshot/1` at `eos`.
""".
-spec text_stream(
    Fun :: fun((Text :: binary(), Acc :: term()) -> term()), Acc :: term(), Stream :: stream()
) ->
    {ok, term()} | {error, term()}.
text_stream(Fun, Acc, Stream) ->
    case next(Stream) of
        {ok, #{type := text, text := Text}, NewStream} ->
            try Fun(Text, Acc) of
                NewAcc -> text_stream(Fun, NewAcc, NewStream)
            catch
                Class:Reason:Stacktrace ->
                    _ = close(NewStream),
                    erlang:raise(Class, Reason, Stacktrace)
            end;
        {ok, _, NewStream} ->
            text_stream(Fun, Acc, NewStream);
        eos ->
            {ok, Acc};
        {error, _} = Error ->
            Error
    end.

-doc "Closes the stream before it has ended, see `anthropic_stream:close/1`.".
-spec close(Stream :: stream()) -> ok | {error, cleanup_timeout | invalid_stream_owner}.
close(#{raw := Raw}) ->
    anthropic_stream:close(Raw).

%% ===================
%% Internal functions
%% ===================

-doc "Whether the raw event is the `message_stop` that completes the message.".
-spec is_message_stop(anthropic_stream:event()) -> boolean().
is_message_stop(#{<<"type">> := <<"message_stop">>}) ->
    true;
is_message_stop(_) ->
    false.

-doc "The snapshot of an ended stream as its result.".
-spec final_snapshot(anthropic_message_accumulator:snapshot()) ->
    {ok, anthropic_message_accumulator:message()} | {error, empty_stream}.
final_snapshot(undefined) ->
    {error, empty_stream};
final_snapshot(Message) ->
    {ok, Message}.
