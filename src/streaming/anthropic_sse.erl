%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_sse).

-moduledoc """
Incremental decoder for `text/event-stream` bodies.

The decoder is pure: `decode/2` takes the next chunk of the body and the
decoder state, and returns the events that are complete plus the new state.
A chunk may hold any number of events, half an event, or half a line; what is
left over is kept in the state until the rest arrives.

```erlang
1> {Events, State} = anthropic_sse:decode(<<"event: ping\ndata: {}\n\n">>, anthropic_sse:new()).
{[#{event => <<"ping">>, data => <<"{}">>}], ...}
```

Retains event metadata and original lines for raw consumers.

See the [SSE specification](https://html.spec.whatwg.org/multipage/server-sent-events.html#event-stream-interpretation).
""".

-export([new/0, decode/2, finish/1]).

-export_type([decoder/0, event/0, frame/0]).

-doc "Decoder state. Create it with `new/0` and thread it through `decode/2`.".
-opaque decoder() :: #{
    buffer := binary(),
    event := binary() | undefined,
    data := [binary()],
    id := binary() | undefined,
    retry := integer() | undefined,
    raw := [binary()]
}.

-doc """
One decoded event.

`event` is the value of the `event` field, or `undefined` when the stream did
not send one. `data` is every `data` field of the event joined with `\\n`.
""".
-type event() :: #{
    event := binary() | undefined,
    data := binary(),
    id := binary() | undefined,
    retry := integer() | undefined,
    raw := [binary()]
}.

-doc "A completed event or a terminal UTF-8 decoding failure, in wire order.".
-type frame() :: event() | invalid_utf8.

-doc "Returns the state of a decoder that has not seen any input yet.".
%% `new/0` can only ever return the one empty decoder, which `underspecs` reads
%% as a spec wider than the function itself.
-dialyzer({nowarn_function, new/0}).
-spec new() -> decoder().
new() ->
    #{
        buffer => <<>>,
        event => undefined,
        data => [],
        id => undefined,
        retry => undefined,
        raw => []
    }.

-doc """
Decodes the next chunk of the body.

Returns `{Frames, NewState}` with the events completed in this chunk in wire
order. A malformed UTF-8 line ends the sequence with `invalid_utf8`.
Otherwise, the new state carries the incomplete tail into the next call.
""".
-spec decode(Chunk :: binary(), State :: decoder()) -> {[frame()], decoder()}.
decode(Chunk, #{buffer := Buffer} = State) ->
    decode_lines(<<Buffer/binary, Chunk/binary>>, State#{buffer := <<>>}, []).

-doc "Complete a trailing CR delimiter at EOF and check the tail without dispatching an unterminated event.".
-spec finish(decoder()) -> {[frame()], decoder()}.
finish(#{buffer := Buffer} = State) ->
    case byte_size(Buffer) > 0 andalso binary:last(Buffer) =:= 13 of
        true -> decode(<<10>>, State);
        false -> {utf8_tail(Buffer), State}
    end.

-doc "Validate the final unterminated line without dispatching it.".
-spec utf8_tail(binary()) -> [invalid_utf8].
utf8_tail(Bytes) ->
    case unicode:characters_to_binary(Bytes) of
        Bytes -> [];
        _ -> [invalid_utf8]
    end.

%% ===================
%% Internal functions
%% ===================

-doc """
Takes one line off `Rest` at a time until the tail holds no complete line,
which is then kept in the buffer. A line ends with `\\r\\n`, `\\n` or `\\r`; a
`\\r` that ends `Rest` is kept in the buffer too, as the `\\n` of it may come
with the next chunk. `Acc` holds the events decoded so far, most recent first.
""".
-spec decode_lines(Rest :: binary(), State :: decoder(), Acc :: [frame()]) ->
    {[frame()], decoder()}.
decode_lines(Rest, State, Acc) ->
    case binary:split(Rest, [<<"\r\n">>, <<"\n">>, <<"\r">>]) of
        [Line, Tail] when Tail =/= <<>>; binary_part(Rest, byte_size(Rest), -1) =/= <<"\r">> ->
            case utf8_tail(Line) of
                [] -> decode_valid_line(Line, Tail, State, Acc);
                [invalid_utf8] -> {lists:reverse([invalid_utf8 | Acc]), State}
            end;
        _ ->
            {lists:reverse(Acc), State#{buffer := Rest}}
    end.

-doc "Fold a validated line and continue until the next delimiter or terminal error.".
-spec decode_valid_line(binary(), binary(), decoder(), [frame()]) -> {[frame()], decoder()}.
decode_valid_line(Line, Tail, State, Acc) ->
    case decode_line(Line, State) of
        {event, Event, Next} -> decode_lines(Tail, Next, [Event | Acc]);
        {continue, Next} -> decode_lines(Tail, Next, Acc)
    end.

-doc """
Folds one line into the state.

An empty line dispatches collected fields. The last event ID survives
dispatch; retry and raw lines belong to the current event.
""".
-spec decode_line(binary(), decoder()) -> {event, event(), decoder()} | {continue, decoder()}.
decode_line(<<>>, #{event := undefined, data := [], id := Id, retry := undefined} = State) when
    Id =:= undefined; Id =:= <<>>
->
    {continue, State#{raw := []}};
decode_line(<<>>, #{event := Event, data := Data, id := Id, retry := Retry, raw := Raw} = State) ->
    Dispatched = #{
        event => Event, data => join_data(Data), id => Id, retry => Retry, raw => lists:reverse(Raw)
    },
    {event, Dispatched, State#{event := undefined, data := [], retry := undefined, raw := []}};
decode_line(Line, #{raw := Raw} = State) ->
    {Field, Value} = split_field(Line),
    {continue, add_field(Field, Value, State#{raw := [Line | Raw]})}.

-doc "Record recognized fields while preserving all original wire lines separately.".
-spec add_field(binary(), binary(), decoder()) -> decoder().
add_field(<<"event">>, <<>>, State) ->
    State#{event := undefined};
add_field(<<"event">>, Value, State) ->
    State#{event := Value};
add_field(<<"data">>, Value, #{data := Data} = State) ->
    State#{data := [Value | Data]};
add_field(<<"id">>, Value, State) ->
    case binary:match(Value, <<0>>) of
        nomatch -> State#{id := Value};
        _ -> State
    end;
add_field(<<"retry">>, Value, State) ->
    try binary_to_integer(string:trim(Value)) of
        Retry -> State#{retry := Retry}
    catch
        error:badarg -> State
    end;
add_field(_, _, State) ->
    State.

-doc """
Splits a line into its field name and value at the first colon, dropping one
optional space after it. A line with no colon is a field with an empty value.
""".
-spec split_field(Line :: binary()) -> {binary(), binary()}.
split_field(Line) ->
    case binary:split(Line, <<":">>) of
        [Field, <<" ", Value/binary>>] -> {Field, Value};
        [Field, Value] -> {Field, Value};
        [Field] -> {Field, <<>>}
    end.

-doc "Joins the `data` fields of an event, which are held in reverse order.".
-spec join_data(Data :: [binary()]) -> binary().
join_data(Data) ->
    iolist_to_binary(lists:join(<<"\n">>, lists:reverse(Data))).
