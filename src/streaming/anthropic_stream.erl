%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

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

The opening process owns the stream. Call next/1 and close/1 from that
process. Each Gun lease is retained until end of body, close, or owner exit.
""".

-export([
    from_wire/3, from_bytes/2, next/1, next_raw/1, close/1, metadata/1, validate_content_type/1
]).
-export_type([stream/0, event/0]).
-export([tool_mode/1, request_tool_mode/1]).
-export([operation_ref/1]).

-type error() :: {api_error, json:decode_value() | binary()} | {invalid_event, binary()}.
-type event() :: #{binary() => json:decode_value()}.
-type observer_options() :: #{
    hook := anthropic_http:tracing(),
    ref := reference(),
    metadata => anthropic_http:metadata(),
    tool_mode => anthropic_partial_json:mode()
}.
-type enabled_observer() :: #{
    hook := fun((anthropic_http:trace_event()) -> ok),
    ref := reference(),
    phase := atomics:atomics_ref()
}.
-type observer() :: disabled | enabled_observer().
-opaque stream() :: #{
    handle := anthropic_http:stream_handle() | undefined,
    timeout := timeout(),
    sse := anthropic_sse:decoder(),
    pending := [anthropic_sse:frame()],
    ended := boolean(),
    owner := pid(),
    tool_mode := anthropic_partial_json:mode(),
    observer := observer(),
    metadata := anthropic_http:metadata()
}.

-doc "Create the SSE decoder for an already-validated response and its read timeout.".
-spec from_wire(anthropic_http:stream_handle() | undefined, timeout(), observer_options()) ->
    stream().
from_wire(Handle, Timeout, Options) ->
    #{
        handle => Handle,
        timeout => Timeout,
        pending => [],
        ended => false,
        owner => self(),
        observer => observer(maps:without([metadata, tool_mode], Options)),
        tool_mode => maps:get(tool_mode, Options, partial),
        metadata => maps:get(metadata, Options, #{status => 200, headers => []}),
        sse => anthropic_sse:new()
    }.

-doc "Return the opening response metadata without reading additional events.".
-spec metadata(stream()) -> anthropic_http:metadata().
metadata(#{metadata := Metadata}) ->
    Metadata.

-doc false.
-spec operation_ref(stream()) -> reference() | undefined.
operation_ref(#{handle := undefined}) ->
    undefined;
operation_ref(#{handle := Handle}) ->
    anthropic_http:stream_operation(Handle).

-doc false.
-spec tool_mode(stream()) -> anthropic_partial_json:mode().
tool_mode(#{tool_mode := Mode}) ->
    Mode.

-doc "Choose the beta tool input JSON parser from the final request header values.".
-spec request_tool_mode([{string(), string()}]) -> anthropic_partial_json:mode().
request_tool_mode(Headers) ->
    case
        lists:any(
            fun({Name, Value}) ->
                string:lowercase(Name) =:= "anthropic-beta" andalso
                    lists:member(
                        "fine-grained-tool-streaming-2025-05-14", string:lexemes(Value, ", ")
                    )
            end,
            Headers
        )
    of
        true -> trailing_strings;
        false -> partial
    end.

-doc "Create an owned reader for the finite SSE body supplied by a middleware short-circuit.".
-spec from_bytes(binary(), observer_options()) -> stream().
from_bytes(Bytes, Options) ->
    {Frames, Decoder} = anthropic_sse:decode(Bytes, anthropic_sse:new()),
    {Tail, End} = anthropic_sse:finish(Decoder),
    (from_wire(undefined, 0, Options))#{pending := Frames ++ Tail, sse := End, ended := true}.

-doc "Allocate shared terminal state only when tracing is enabled.".
-spec observer(observer_options()) -> observer().
observer(#{hook := disabled}) -> disabled;
observer(Options) -> Options#{phase => atomics:new(1, [])}.

-doc """
Read the next decoded SSE event without changing the caller's event shape.
Ping events are dropped. An API or decoding failure ends the stream.
""".
-spec next(stream()) -> {ok, event(), stream()} | eos | {error, term()}.
next(#{owner := Owner} = Stream) when Owner =:= self() ->
    observe_start(Stream),
    next_parsed(Stream);
next(_) ->
    {error, invalid_stream_owner}.

-doc "Skip filtered events and observe decoded items or the resulting terminal outcome.".
-spec next_parsed(stream()) -> {ok, event(), stream()} | eos | {error, term()}.
next_parsed(Stream) ->
    case next_raw(Stream) of
        {ok, Raw, Next} ->
            case decode_event(Raw) of
                ignore ->
                    next_parsed(Next);
                {ok, Event} ->
                    observe_item(Next),
                    {ok, Event, Next};
                {error, _} = Error ->
                    Failure = release_on_failure(Next, Error),
                    observe_stop(Next, failed),
                    Failure
            end;
        eos ->
            observe_stop(Stream, read),
            eos;
        {error, _} = Error ->
            observe_stop(Stream, failed),
            Error
    end.

-doc "Pull an SSE event with its wire lines, including ping and non-JSON data.".
-spec next_raw(stream()) -> {ok, anthropic_sse:event(), stream()} | eos | {error, term()}.
next_raw(#{owner := Owner} = Stream) when Owner =:= self() -> pull_raw(Stream);
next_raw(_) -> {error, invalid_stream_owner}.

-doc "Consume buffered frames in wire order and obtain another chunk when the buffer is empty.".
-spec pull_raw(stream()) -> {ok, anthropic_sse:event(), stream()} | eos | {error, term()}.
pull_raw(#{pending := [invalid_utf8 | _]} = Stream) ->
    release_on_failure(Stream, {error, invalid_utf8});
pull_raw(#{pending := [Event | Rest]} = Stream) ->
    {ok, Event, Stream#{pending := Rest}};
pull_raw(#{ended := true}) ->
    eos;
pull_raw(#{handle := Handle, timeout := Timeout, sse := Decoder} = Stream) when
    Handle =/= undefined
->
    case anthropic_http:read_stream(Handle, Timeout) of
        {chunk, Bytes} ->
            {Events, Updated} = anthropic_sse:decode(Bytes, Decoder),
            pull_raw(Stream#{pending := Events, sse := Updated});
        {final, Bytes} ->
            {Events, Updated} = anthropic_sse:decode(Bytes, Decoder),
            {Tail, End} = anthropic_sse:finish(Updated),
            pull_raw(Stream#{pending := Events ++ Tail, sse := End, ended := true});
        {error, _} = Error ->
            Error
    end.

-doc "Preserve a wire decoding error when the lease release cannot be confirmed.".
-spec release_on_failure(stream(), {error, term()}) -> {error, term()}.
release_on_failure(Stream, {error, Reason} = Error) ->
    case release(Stream) of
        ok -> Error;
        {error, _} -> {error, {stream_error, #{reason => Reason, cleanup => unconfirmed}}}
    end.

-doc "Cancel the underlying stream or return a cleanup error when its release is unconfirmed.".
-spec close(stream()) -> ok | {error, cleanup_timeout | invalid_stream_owner}.
close(#{owner := Owner} = Stream) when Owner =:= self() ->
    case release(Stream) of
        ok ->
            observe_stop(Stream, closed),
            ok;
        {error, _} = Error ->
            observe_stop(Stream, failed),
            Error
    end;
close(_) ->
    {error, invalid_stream_owner}.

-doc "Release the lease without choosing an observer outcome for the caller.".
-spec release(stream()) -> ok | {error, cleanup_timeout | invalid_stream_owner}.
release(#{ended := true}) -> ok;
release(#{handle := Handle}) when Handle =/= undefined -> anthropic_http:close_stream(Handle).

-doc "Observe the first parsed pull exactly once across immutable stream views.".
-spec observe_start(stream()) -> ok.
observe_start(#{observer := disabled}) ->
    ok;
observe_start(#{observer := #{phase := Phase} = Observer}) ->
    case atomics:compare_exchange(Phase, 1, 0, 1) of
        ok -> emit(Observer, #{event => stream_start});
        _ -> ok
    end.

-doc "Observe a parsed item without exposing its payload.".
-spec observe_item(stream()) -> ok.
observe_item(#{observer := disabled}) ->
    ok;
observe_item(#{observer := #{phase := Phase} = Observer}) ->
    case atomics:get(Phase, 1) of
        1 -> emit(Observer, #{event => stream_item});
        _ -> ok
    end.

-doc "Record the first terminal outcome and ignore repeated close or EOF calls.".
-spec observe_stop(stream(), read | failed | closed) -> ok.
observe_stop(#{observer := disabled}, _) ->
    ok;
observe_stop(#{observer := #{phase := Phase} = Observer}, Outcome) ->
    case atomics:exchange(Phase, 1, 2) of
        2 -> ok;
        _ -> emit(Observer, #{event => stream_stop, outcome => Outcome})
    end.

-type observation() :: #{
    event := stream_start | stream_item | stream_stop, outcome => read | failed | closed
}.

-doc "Run tracing in an isolated, bounded callback without reusing the elapsed request deadline.".
-spec emit(enabled_observer(), observation()) -> ok.
emit(#{hook := Hook, ref := Ref}, Event) ->
    Deadline = erlang:monotonic_time(millisecond) + 100,
    _ = anthropic_callback:run(Ref, Deadline, fun() ->
        Hook(Event#{request_id => Ref, method => post})
    end),
    ok.

-doc """
Decodes the `data` of an SSE event into a raw stream event.

A `ping` is dropped and an `error` ends the stream. Anything else is decoded
from JSON; an event that carries no `type` of its own is given the name of the
SSE event as its type, as the Python SDK does.
""".
-spec decode_event(anthropic_sse:event()) -> {ok, event()} | ignore | {error, error()}.
decode_event(#{event := <<"ping">>}) ->
    ignore;
decode_event(#{event := <<"error">>, data := Data}) ->
    {error, {api_error, decode_data(Data)}};
decode_event(#{event := undefined, data := <<>>, raw := Lines}) ->
    case lists:any(fun is_data_line/1, Lines) of
        true -> {error, {invalid_event, <<>>}};
        false -> ignore
    end;
decode_event(#{event := Name, data := Data}) ->
    case decode_data(Data) of
        Decoded when is_map(Decoded) -> {ok, with_type(Name, Decoded)};
        _ -> {error, {invalid_event, Data}}
    end.

-doc "Recognize an explicitly empty data field without treating metadata-only frames as data.".
-spec is_data_line(binary()) -> boolean().
is_data_line(<<"data">>) -> true;
is_data_line(<<"data:", _/binary>>) -> true;
is_data_line(_) -> false.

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

-doc "Accept absent SSE content type or text/event-stream with optional parameters.".
-spec validate_content_type(string() | undefined) -> ok | {error, {invalid_content_type, string()}}.
validate_content_type(undefined) ->
    ok;
validate_content_type(Value) ->
    [Type | _] = string:split(Value, ";"),
    case string:lowercase(string:trim(Type)) of
        "text/event-stream" -> ok;
        _ -> {error, {invalid_content_type, Value}}
    end.
