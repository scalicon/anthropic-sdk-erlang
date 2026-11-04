%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT
%%
%% Licensed under the MIT License. See LICENSE in the project root.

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

Only the `event` and `data` fields are kept; `id`, `retry`, comment lines and
unknown fields are ignored, as in the Python and Go SDKs.

See the [SSE specification](https://html.spec.whatwg.org/multipage/server-sent-events.html#event-stream-interpretation).
""".

-export([new/0, decode/2]).

-export_type([decoder/0, event/0]).

-doc "Decoder state. Create it with `new/0` and thread it through `decode/2`.".
-opaque decoder() :: #{
    buffer := binary(),
    event := binary() | undefined,
    data := [binary()]
}.

-doc """
One decoded event.

`event` is the value of the `event` field, or `undefined` when the stream did
not send one. `data` is every `data` field of the event joined with `\\n`.
""".
-type event() :: #{
    event := binary() | undefined,
    data := binary()
}.

-doc "Returns the state of a decoder that has not seen any input yet.".
%% `new/0` can only ever return the one empty decoder, which `underspecs` reads
%% as a spec wider than the function itself.
-dialyzer({nowarn_function, new/0}).
-spec new() -> decoder().
new() ->
    #{buffer => <<>>, event => undefined, data => []}.

-doc """
Decodes the next chunk of the body.

Returns `{Events, NewState}`, where `Events` are the events completed by this
chunk, in the order they arrived, and `NewState` carries the incomplete tail
over to the next call.
""".
-spec decode(Chunk :: binary(), State :: decoder()) -> {[event()], decoder()}.
decode(Chunk, #{buffer := Buffer} = State) ->
    decode_lines(<<Buffer/binary, Chunk/binary>>, State#{buffer := <<>>}, []).

%% ===================
%% Internal functions
%% ===================

-doc """
Takes one `\\n`-terminated line off `Rest` at a time until the tail holds no
complete line, which is then kept in the buffer. `Acc` holds the events
decoded so far, most recent first.
""".
-spec decode_lines(Rest :: binary(), State :: decoder(), Acc :: [event()]) -> {[event()], decoder()}.
decode_lines(Rest, State, Acc) ->
    case binary:split(Rest, <<"\n">>) of
        [Tail] ->
            {lists:reverse(Acc), State#{buffer := Tail}};
        [Line, Tail] ->
            case decode_line(strip_cr(Line), State) of
                {event, Event, NewState} -> decode_lines(Tail, NewState, [Event | Acc]);
                {continue, NewState} -> decode_lines(Tail, NewState, Acc)
            end
    end.

-doc """
Folds one line into the state.

An empty line dispatches the event that the preceding lines built, unless
nothing was collected. A line starting with `:` is a comment. Any other line
is a `Field:Value` pair, with one optional space after the colon; only the
`event` and `data` fields are kept.
""".
-spec decode_line(Line :: binary(), State :: decoder()) ->
    {event, event(), decoder()} | {continue, decoder()}.
decode_line(<<>>, #{event := undefined, data := []} = State) ->
    {continue, State};
decode_line(<<>>, #{event := Event, data := Data} = State) ->
    Dispatched = #{event => Event, data => join_data(Data)},
    {event, Dispatched, State#{event := undefined, data := []}};
decode_line(<<":", _/binary>>, State) ->
    {continue, State};
decode_line(Line, State) ->
    {Field, Value} = split_field(Line),
    {continue, add_field(Field, Value, State)}.

-doc "Adds a field to the event being built; an unknown field is ignored.".
-spec add_field(Field :: binary(), Value :: binary(), State :: decoder()) -> decoder().
add_field(<<"event">>, Value, State) ->
    State#{event := Value};
add_field(<<"data">>, Value, #{data := Data} = State) ->
    State#{data := [Value | Data]};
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

-doc "Drops the `\\r` of a `\\r\\n` line ending.".
-spec strip_cr(Line :: binary()) -> binary().
strip_cr(<<>>) ->
    <<>>;
strip_cr(Line) ->
    case binary:last(Line) of
        $\r -> binary:part(Line, 0, byte_size(Line) - 1);
        _ -> Line
    end.
