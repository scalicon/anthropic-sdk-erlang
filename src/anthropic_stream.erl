%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT
%%
%% Licensed under the MIT License. See LICENSE in the project root.

-module(anthropic_stream).

-moduledoc """
A request whose answer is a `text/event-stream`, read one event at a time.

This is the Erlang counterpart of `Stream` in the Python SDK, which
`client.messages.create(stream=True)` returns, and of the `Stream.Next/Current`
loop in the Go SDK:

```erlang
{ok, Stream} = anthropic_client_messages:create(Client, Params#{stream => true}),
{ok, Event, Stream1} = anthropic_stream:next(Stream),
...
eos = anthropic_stream:next(StreamN).
```

`httpc` delivers the body of an asynchronous request to the calling process
one chunk at a time, and only the next one when `next/1` asks for it, so an
answer is read from the connection no faster than the caller consumes it.
`next/1` decodes each chunk with `anthropic_sse` and the `data` of each event
from JSON. `ping` events are dropped and an `error` event gives
`{error, {api_error, Body}}`, as in both SDKs. Every other event is handed
out, including one of a type this version does not know, which the Python SDK
drops.

The messages of `httpc` go to the process that opened the stream, so `next/1`
and `close/1` must be called from that process too.
""".

-export([open/2, next/1, close/1]).

-export_type([stream/0, event/0]).

-doc """
An error of the stream itself, as opposed to one of the request, which is
reported by `anthropic_http_client`.
""".
-type error() ::
    timeout
    | {api_error, json:decode_value() | binary()}
    | {invalid_event, binary()}
    | {invalid_content_type, string()}.

-doc "A raw stream event, decoded from the `data` field of an SSE event.".
-type event() :: #{binary() => json:decode_value()}.

-doc """
An open stream. Create it with `open/2` and thread it through `next/1`.

`handler` is the `httpc` process to ask for the next chunk. `pending` holds
what the last chunk decoded to and `next/1` has not handed out yet: events,
and at most one error, which comes last.
""".
-opaque stream() :: #{
    request_id := reference(),
    handler := pid(),
    timeout := timeout(),
    sse := anthropic_sse:decoder(),
    pending := [event() | {error, error()}]
}.

-doc """
Sends `Request` and waits for the answer to start.

Internal to `anthropic_client_messages:create/2`, which users open a stream
with by passing `stream => true`.

`Request` is the `httpc` request tuple `{Url, Headers, ContentType, Body}`.

`HttpOpts` are the `httpc` HTTP options. `timeout` is taken out of them and
used as the time allowed between two chunks of the body, so that a stream is
not cut off for taking long overall; the other options are passed to `httpc`
as they are.

A refused request fails here, before any event is read. Returns
`{ok, Stream}`, or:

  * `{error, {http_error, #{status, request_id, headers, body}}}` for a non-2xx answer,
    which the API sends in full rather than as a stream;
  * `{error, {not_a_stream, Body}}` for a 2xx answer other than `200`, which
    `httpc` does not stream;
  * `{error, {invalid_content_type, ContentType}}` for a `200` answer whose
    `Content-Type` is not `text/event-stream`, parameters such as `charset`
    aside, for example the HTML page of a proxy. An answer with no
    `Content-Type` at all is accepted as a stream;
  * `{error, timeout}` when the answer does not start in time;
  * `{error, Reason}` from `httpc` when the request itself failed.
""".
-spec open(
    Request :: {
        Url :: string(),
        Headers :: [{string(), string()}],
        ContentType :: string(),
        Body :: iodata()
    },
    HttpOpts :: [{atom(), term()}]
) -> {ok, stream()} | {error, term()}.
open(Request, HttpOpts) ->
    {Timeout, Rest} = take_timeout(HttpOpts),
    case anthropic_http_client:stream_request(post, Request, Rest) of
        {ok, RequestId} -> await_start(RequestId, Timeout);
        {error, _} = Error -> Error
    end.

-doc """
Returns the next event of the stream.

Returns `{ok, Event, Stream}`, where `Stream` is to be passed to the next call,
`eos` once the stream has ended, or:

  * `{error, {api_error, Body}}` for an `error` event in the stream;
  * `{error, {invalid_event, Data}}` when the `data` of an event is not JSON;
  * `{error, timeout}` when the next chunk does not arrive in time;
  * `{error, Reason}` from `httpc` when the connection failed.

After `eos` or an error the stream is over and the request is closed; do not
call `next/1` on it again.
""".
-spec next(Stream :: stream()) -> {ok, event(), stream()} | eos | {error, term()}.
next(#{pending := [{error, _} = Error | _]} = Stream) ->
    cancel(Stream, Error);
next(#{pending := [Event | Rest]} = Stream) ->
    {ok, Event, Stream#{pending := Rest}};
next(#{request_id := RequestId, handler := Handler, timeout := Timeout, sse := Sse} = Stream) ->
    ok = anthropic_http_client:stream_next(Handler),
    receive
        {http, {RequestId, stream, Chunk}} ->
            {SseEvents, NewSse} = anthropic_sse:decode(Chunk, Sse),
            next(Stream#{sse := NewSse, pending := decode_events(SseEvents)});
        {http, {RequestId, stream_end, _}} ->
            eos;
        {http, {RequestId, {error, Reason}}} ->
            {error, Reason}
    after Timeout ->
        cancel(Stream, {error, timeout})
    end.

-doc """
Closes the stream before it has ended.

The request is cancelled, so the rest of the answer is never received, and
what `httpc` already sent for it is dropped from the mailbox. Closing a stream
that has already ended does no harm.
""".
-spec close(Stream :: stream()) -> ok.
close(Stream) ->
    cancel(Stream, ok).

%% ===================
%% Internal functions
%% ===================

-doc """
Splits the `timeout` option off the `httpc` HTTP options.

`httpc` applies its own `timeout` to the request as a whole, which would end a
long but healthy stream, so `next/1` applies it to each chunk.
""".
-spec take_timeout(HttpOpts :: [{atom(), term()}]) -> {timeout(), [{atom(), term()}]}.
take_timeout(HttpOpts) ->
    {proplists:get_value(timeout, HttpOpts, infinity), proplists:delete(timeout, HttpOpts)}.

-doc """
Waits for the first message `httpc` sends for the request.

A streamed answer starts with `stream_start`, which names the `httpc` process
that holds the body; `next/1` asks it for one chunk at a time. An answer that
is not streamed, which is what the API sends for an error, arrives as a single
message holding the whole response instead.
""".
-spec await_start(RequestId :: reference(), Timeout :: timeout()) ->
    {ok, stream()} | {error, term()}.
await_start(RequestId, Timeout) ->
    receive
        {http, {RequestId, stream_start, Headers, Handler}} ->
            case proplists:get_value("content-type", Headers) of
                undefined ->
                    start(RequestId, Handler, Timeout);
                ContentType ->
                    case media_type(ContentType) of
                        "text/event-stream" ->
                            start(RequestId, Handler, Timeout);
                        _ ->
                            {ok, Stream} = start(RequestId, Handler, Timeout),
                            cancel(Stream, {error, {invalid_content_type, ContentType}})
                    end
            end;
        {http, {RequestId, {error, Reason}}} ->
            {error, Reason};
        {http, {RequestId, Response}} ->
            case anthropic_http_client:process_response({ok, Response}) of
                {ok, Body} -> {error, {not_a_stream, Body}};
                {error, {invalid_response, Body}} -> {error, {not_a_stream, Body}};
                {error, _} = Error -> Error
            end
    after Timeout ->
        ok = anthropic_http_client:cancel_request(RequestId),
        flush(RequestId),
        {error, timeout}
    end.

-doc "Builds the stream of a request whose answer has started.".
-spec start(RequestId :: reference(), Handler :: pid(), Timeout :: timeout()) -> {ok, stream()}.
start(RequestId, Handler, Timeout) ->
    {ok, #{
        request_id => RequestId,
        handler => Handler,
        timeout => Timeout,
        sse => anthropic_sse:new(),
        pending => []
    }}.

-doc """
Returns the media type of a `Content-Type` header value, lowercased and
without parameters, so `Text/Event-Stream; charset=utf-8` gives
`"text/event-stream"`.
""".
-spec media_type(ContentType :: string()) -> string().
media_type(ContentType) ->
    [MediaType | _] = string:split(ContentType, ";"),
    string:lowercase(string:trim(MediaType)).

-doc """
Cancels the request and drops the messages `httpc` sent for it.

`httpc:cancel_request/1` is asynchronous and does not take back what is in
the mailbox, so the messages of the request are flushed only once no more can
come: the `httpc` process that holds the body sends them all, and either it
stops on the cancellation, or it has sent `stream_end` or an error already.
`timeout` of the stream bounds the wait.
""".
-spec cancel(Stream :: stream(), Result :: ok | {error, error()}) -> ok | {error, error()}.
cancel(#{request_id := RequestId, handler := Handler, timeout := Timeout}, Result) ->
    ok = anthropic_http_client:cancel_request(RequestId),
    Monitor = monitor(process, Handler),
    receive
        {'DOWN', Monitor, process, _, _} -> ok;
        {http, {RequestId, stream_end, _}} -> true = demonitor(Monitor, [flush]);
        {http, {RequestId, {error, _}}} -> true = demonitor(Monitor, [flush])
    after Timeout ->
        true = demonitor(Monitor, [flush])
    end,
    flush(RequestId),
    Result.

-doc "Drops every message `httpc` has already sent for `RequestId`.".
-spec flush(RequestId :: reference()) -> ok.
flush(RequestId) ->
    receive
        {http, Message} when element(1, Message) =:= RequestId -> flush(RequestId)
    after 0 ->
        ok
    end.

-doc """
Decodes the events of one chunk.

Decoding stops at the first `error` event or event whose data is not JSON,
which comes last, so the events before it are handed out first, as the
Python SDK yields them before it raises.
""".
-spec decode_events(Events :: [anthropic_sse:event()]) -> [event() | {error, error()}].
decode_events([]) ->
    [];
decode_events([Event | Rest]) ->
    case decode_event(Event) of
        ignore -> decode_events(Rest);
        {ok, Decoded} -> [Decoded | decode_events(Rest)];
        {error, _} = Error -> [Error]
    end.

-doc """
Decodes the `data` of an SSE event into a raw stream event.

A `ping` is dropped and an `error` ends the stream. Anything else is decoded
from JSON; an event that carries no `type` of its own is given the name of the
SSE event as its type, as the Python SDK does.
""".
-spec decode_event(anthropic_sse:event()) -> {ok, event()} | ignore | {error, term()}.
decode_event(#{event := <<"ping">>}) ->
    ignore;
decode_event(#{event := <<"error">>, data := Data}) ->
    {error, {api_error, decode_data(Data)}};
decode_event(#{event := Name, data := Data}) ->
    case decode_data(Data) of
        Decoded when is_map(Decoded) -> {ok, with_type(Name, Decoded)};
        _ -> {error, {invalid_event, Data}}
    end.

-doc "Sets `type` to the name of the SSE event when the data carries none.".
-spec with_type(Name :: binary() | undefined, Decoded :: event()) -> event().
with_type(Name, Decoded) when is_binary(Name) ->
    maps:merge(#{<<"type">> => Name}, Decoded);
with_type(undefined, Decoded) ->
    Decoded.

-doc "Decodes the `data` of an event; data that is not JSON is returned as is.".
-spec decode_data(Data :: binary()) -> json:decode_value() | binary().
decode_data(Data) ->
    try
        json:decode(Data)
    catch
        error:_ -> Data
    end.
