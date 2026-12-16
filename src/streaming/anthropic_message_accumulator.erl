%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_message_accumulator).

-moduledoc """
Folds the events of a streamed message into the message it describes.

Internal to `anthropic_message_stream`, which users read a streamed message
with. This is the equivalent of `accumulate_event` and `build_events` in the
Python SDK and of `Message.Accumulate` in the Go SDK.

The result has the same shape as the body of a non-streaming
`anthropic_client_messages:create/2` and is complete once `message_stop`
arrives.

```erlang
1> {ok, Snapshot} = anthropic_message_accumulator:accumulate(Event, undefined),
2> {ok, Message} = anthropic_message_accumulator:accumulate(NextEvent, Snapshot).
```

The accumulator is pure, so the snapshot of a stream that was cut short is
still the message as far as it got.
""".

-export([accumulate/2, accumulate/3, build_events/2, build_events/3]).

-export_type([message/0, snapshot/0, derived_event/0, dialect/0]).

-type dialect() :: stable | beta.

-doc "An accumulated message, shaped like the body of a non-streaming answer.".
-type message() :: #{binary() => json:decode_value()}.

-doc "An accumulated message, or `undefined` before `message_start` arrives.".
-type snapshot() :: message() | undefined.

-doc """
An event built from a raw event and the snapshot it was folded into.

Its keys are atoms, so it can never be taken for a raw event of the API, whose
keys are binaries. `type` says what it carries:

  * `text` and `thinking` - the fragment this event added, and `snapshot`,
    everything the block holds so far;
  * `input_json` - the JSON fragment of a tool call, and `snapshot`, the JSON
    collected so far. That is text, not a decoded object: the arguments of a
    call are finalized in `content_block_stop`. The typed stream can attach a
    separate `parsed_snapshot` while retaining the cumulative source bytes;
  * `citation` - the citation this event added, and `snapshot`, every citation
    of the block so far;
  * `signature` - the signature of a thinking block, which arrives whole;
  * `content_block_stop` - the content block, complete;
  * `message_stop` - the message, complete.

`index` is the content block the event belongs to, as the raw event numbered
it.
""".
-type derived_event() :: #{type := atom(), _ => _}.

-doc """
Folds one event into the snapshot of the message.

`Snapshot` is `undefined` for the first event, which the API sends as
`message_start`; every later call takes the snapshot returned by the previous
one. An event of an unknown type, or a repeated `message_start`, leaves the
snapshot unchanged, so that a type added to the API later does not break the
fold.

Returns `{ok, Snapshot}`, or:

  * `{error, {unexpected_event, Type}}` when an event other than
    `message_start` opens the stream;
  * `{error, {unknown_content_block, Index}}` when a delta addresses a content
    block that never started;
  * `{error, {invalid_tool_input, Json}}` when the JSON input of a tool call
    does not parse once the block is complete;
  * `{error, {incomplete_tool_input, Index}}` when `message_stop` arrives while
    the tool call at `Index` never got its `content_block_stop`.
""".
-spec accumulate(Event :: anthropic_stream:event(), Snapshot :: snapshot()) ->
    {ok, message()} | {error, term()}.
accumulate(#{<<"type">> := <<"message_start">>, <<"message">> := Message}, undefined) ->
    {ok, Message};
accumulate(#{<<"type">> := Type}, undefined) ->
    {error, {unexpected_event, Type}};
accumulate(#{<<"type">> := <<"content_block_start">>, <<"content_block">> := Block}, Snapshot) ->
    {ok, update_content(Snapshot, content(Snapshot) ++ [Block])};
accumulate(
    #{<<"type">> := <<"content_block_delta">>, <<"index">> := Index, <<"delta">> := Delta}, Snapshot
) ->
    with_block(Index, Snapshot, fun(Block) ->
        {ok, apply_delta(Delta, Block)}
    end);
accumulate(#{<<"type">> := <<"content_block_stop">>, <<"index">> := Index}, Snapshot) ->
    with_block(Index, Snapshot, fun close_block/1);
accumulate(#{<<"type">> := <<"message_delta">>} = Event, Snapshot) ->
    Delta = maps:get(<<"delta">>, Event, #{}),
    Usage = maps:get(<<"usage">>, Event, #{}),
    {ok, apply_usage(Usage, apply_message_delta(Delta, Snapshot))};
accumulate(#{<<"type">> := <<"message_stop">>}, Snapshot) ->
    case [I || {I, #{partial_json := _}} <- lists:enumerate(0, content(Snapshot))] of
        [] -> {ok, Snapshot};
        [Index | _] -> {error, {incomplete_tool_input, Index}}
    end;
accumulate(_, Snapshot) ->
    {ok, Snapshot}.

-doc "Use the common replay path with explicit beta-only content and message fields.".
-spec accumulate(anthropic_stream:event(), snapshot(), dialect()) ->
    {ok, message()} | {error, term()}.
accumulate(Event, Snapshot, Dialect) ->
    case valid_event(Event) of
        true ->
            case accumulate(Event, Snapshot) of
                {ok, Updated} when Dialect =:= beta -> beta_update(Event, Updated);
                Result -> Result
            end;
        false ->
            {error, {invalid_stream_event, maps:get(<<"type">>, Event, undefined)}}
    end.

-doc "Validate the JSON fields the accumulator will read, leaving future event types available as raw items.".
-spec valid_event(anthropic_stream:event()) -> boolean().
valid_event(#{<<"type">> := <<"message_start">>} = Event) ->
    case maps:get(<<"message">>, Event, undefined) of
        Message when is_map(Message) ->
            case maps:get(<<"content">>, Message, []) of
                Blocks when is_list(Blocks) ->
                    is_map(maps:get(<<"usage">>, Message, #{})) andalso
                        lists:all(fun valid_block/1, Blocks);
                _ ->
                    false
            end;
        _ ->
            false
    end;
valid_event(#{<<"type">> := <<"content_block_start">>} = Event) ->
    valid_block_index(Event) andalso valid_block(maps:get(<<"content_block">>, Event, undefined));
valid_event(#{<<"type">> := <<"content_block_stop">>} = Event) ->
    valid_block_index(Event);
valid_event(#{<<"type">> := <<"content_block_delta">>} = Event) ->
    valid_block_index(Event) andalso valid_delta(maps:get(<<"delta">>, Event, undefined));
valid_event(#{<<"type">> := <<"message_delta">>} = Event) ->
    is_map(maps:get(<<"delta">>, Event, #{})) andalso is_map(maps:get(<<"usage">>, Event, #{}));
valid_event(_) ->
    true.

-doc "Validate fields used by the text, thinking and citation folds before publishing a block.".
-spec valid_block(json:decode_value() | undefined) -> boolean().
valid_block(#{<<"type">> := <<"text">>} = Block) ->
    is_binary(maps:get(<<"text">>, Block, <<>>)) andalso
        case maps:get(<<"citations">>, Block, null) of
            null -> true;
            Citations when is_list(Citations) -> lists:all(fun is_map/1, Citations);
            _ -> false
        end;
valid_block(#{<<"type">> := <<"thinking">>} = Block) ->
    is_binary(maps:get(<<"thinking">>, Block, <<>>)) andalso
        is_binary(maps:get(<<"signature">>, Block, <<>>));
valid_block(Block) ->
    is_map(Block).

-doc "Check a wire block index before applying it to the current message.".
-spec valid_block_index(anthropic_stream:event()) -> boolean().
valid_block_index(Event) ->
    Index = maps:get(<<"index">>, Event, undefined),
    is_integer(Index) andalso Index >= 0.

-doc "Guard known fold payloads and pass through well-formed unknown delta types.".
-spec valid_delta(json:decode_value() | undefined) -> boolean().
valid_delta(#{<<"type">> := Type} = Delta) when is_binary(Type) ->
    case Type of
        <<"text_delta">> -> is_binary(maps:get(<<"text">>, Delta, undefined));
        <<"thinking_delta">> -> is_binary(maps:get(<<"thinking">>, Delta, undefined));
        <<"input_json_delta">> -> is_binary(maps:get(<<"partial_json">>, Delta, undefined));
        <<"signature_delta">> -> is_binary(maps:get(<<"signature">>, Delta, undefined));
        <<"citations_delta">> -> is_map(maps:get(<<"citation">>, Delta, undefined));
        _ -> true
    end;
valid_delta(_) ->
    false.

-doc "Apply pinned beta fallback, compaction, MCP input and top-level message updates.".
-spec beta_update(anthropic_stream:event(), message()) -> {ok, message()} | {error, term()}.
beta_update(
    #{
        <<"type">> := <<"content_block_start">>,
        <<"content_block">> := #{<<"type">> := <<"fallback">>, <<"to">> := #{<<"model">> := Model}}
    },
    Snapshot
) ->
    {ok, Snapshot#{<<"model">> => Model}};
beta_update(
    #{
        <<"type">> := <<"content_block_delta">>,
        <<"index">> := Index,
        <<"delta">> := #{<<"type">> := <<"compaction_delta">>} = Delta
    },
    Snapshot
) ->
    with_block(Index, Snapshot, fun
        (#{<<"type">> := <<"compaction">>} = Block) ->
            {ok, maps:merge(Block, maps:with([<<"content">>, <<"encrypted_content">>], Delta))};
        (Block) ->
            {ok, Block}
    end);
beta_update(
    #{
        <<"type">> := <<"content_block_delta">>,
        <<"index">> := Index,
        <<"delta">> := #{<<"type">> := <<"input_json_delta">>, <<"partial_json">> := Json}
    },
    Snapshot
) ->
    with_block(Index, Snapshot, fun
        (#{<<"type">> := <<"mcp_tool_use">>} = Block) ->
            {ok, Block#{
                partial_json => <<(maps:get(partial_json, Block, <<>>))/binary, Json/binary>>
            }};
        (Block) ->
            {ok, Block}
    end);
beta_update(#{<<"type">> := <<"message_delta">>} = Event, Snapshot) ->
    {ok,
        maps:merge(
            Snapshot,
            drop_nulls(
                maps:with(
                    [<<"context_management">>, <<"input_transformations">>], Event
                )
            )
        )};
beta_update(_, Snapshot) ->
    {ok, Snapshot}.

-doc """
Builds the events `anthropic_message_stream:next/1` hands out for one raw event.

This is `build_events` of `client.messages.stream` in the Python SDK:

  * `content_block_stop` and `message_stop` are replaced by a derived event of
    the same name that carries the complete block or message;
  * a `content_block_delta` is kept and followed by the derived event that
    carries what its block holds so far, if the delta is of a known type;
  * any other raw event is kept as it is.

`Snapshot` is the snapshot `accumulate/2` returned for `Event`, so a derived
event can carry what the message holds at that point.

```erlang
1> {ok, Snapshot} = anthropic_message_accumulator:accumulate(Event, Previous),
2> anthropic_message_accumulator:build_events(Event, Snapshot).
[#{<<"type">> => <<"content_block_delta">>, ...},
 #{type => text, index => 0, text => <<" there!">>, snapshot => <<"Hello there!">>}]
```
""".
-spec build_events(Event :: anthropic_stream:event(), Snapshot :: message()) ->
    [anthropic_stream:event() | derived_event()].
build_events(
    #{<<"type">> := <<"content_block_delta">>, <<"index">> := Index, <<"delta">> := Delta} = Event,
    Snapshot
) ->
    {ok, Block} = block_at(Index, Snapshot),
    [Event | delta_events(Delta, Index, Block)];
build_events(#{<<"type">> := <<"content_block_stop">>, <<"index">> := Index}, Snapshot) ->
    {ok, Block} = block_at(Index, Snapshot),
    [#{type => content_block_stop, index => Index, content_block => Block}];
build_events(#{<<"type">> := <<"message_stop">>}, Snapshot) ->
    [#{type => message_stop, message => Snapshot}];
build_events(Event, _) ->
    [Event].

-doc "Append beta-specific derived events while keeping raw events in their observed order.".
-spec build_events(anthropic_stream:event(), message(), dialect()) ->
    [anthropic_stream:event() | derived_event()].
build_events(Event, Snapshot, stable) ->
    build_events(Event, Snapshot);
build_events(
    #{
        <<"type">> := <<"content_block_delta">>,
        <<"index">> := Index,
        <<"delta">> := Delta
    } = Event,
    Snapshot,
    beta
) ->
    case block_at(Index, Snapshot) of
        {ok, #{<<"type">> := <<"compaction">>} = Block} ->
            case maps:get(<<"type">>, Delta) of
                <<"compaction_delta">> ->
                    [
                        Event,
                        #{
                            type => compaction,
                            index => Index,
                            content => maps:get(<<"content">>, Block, null),
                            encrypted_content => maps:get(<<"encrypted_content">>, Block, null)
                        }
                    ];
                _ ->
                    [Event]
            end;
        {ok, #{<<"type">> := <<"mcp_tool_use">>} = Block} ->
            [Event | delta_events(Delta, Index, Block#{<<"type">> := <<"tool_use">>})];
        _ ->
            build_events(Event, Snapshot)
    end;
build_events(Event, Snapshot, beta) ->
    build_events(Event, Snapshot).

%% ===================
%% Internal functions
%% ===================

-doc "The content blocks of the snapshot.".
-spec content(Snapshot :: message()) -> [map()].
content(Snapshot) ->
    maps:get(<<"content">>, Snapshot, []).

-doc "Replaces the content blocks of the snapshot.".
-spec update_content(Snapshot :: message(), Blocks :: [map()]) -> message().
update_content(Snapshot, Blocks) ->
    Snapshot#{<<"content">> => Blocks}.

-doc """
Applies `Fun` to the content block at `Index` and puts the result back into the
snapshot. A block that never started gives `{error, {unknown_content_block, Index}}`.
""".
-spec with_block(
    Index :: non_neg_integer(),
    Snapshot :: message(),
    Fun :: fun((map()) -> {ok, map()} | {error, term()})
) -> {ok, message()} | {error, term()}.
with_block(Index, Snapshot, Fun) ->
    case block_at(Index, Snapshot) of
        {ok, Block} ->
            case Fun(Block) of
                {ok, Updated} ->
                    {Before, [_ | After]} = lists:split(Index, content(Snapshot)),
                    {ok, update_content(Snapshot, Before ++ [Updated | After])};
                {error, _} = Error ->
                    Error
            end;
        error ->
            {error, {unknown_content_block, Index}}
    end.

-doc "The content block at `Index`, or `error` when no such block started.".
-spec block_at(Index :: non_neg_integer(), Snapshot :: message()) -> {ok, map()} | error.
block_at(Index, Snapshot) ->
    Blocks = content(Snapshot),
    case is_integer(Index) andalso Index >= 0 andalso Index < length(Blocks) of
        true -> {ok, lists:nth(Index + 1, Blocks)};
        false -> error
    end.

-doc """
Builds the derived events of one `content_block_delta`.

`Block` is the block the delta was already folded into, so what it holds is
the snapshot the event carries. A delta of an unknown type, or one sent to a
block of another type, gives no event, as `apply_delta/2` did not apply it.
""".
-spec delta_events(Delta :: map(), Index :: non_neg_integer(), Block :: map()) -> [derived_event()].
delta_events(
    #{<<"type">> := <<"text_delta">>, <<"text">> := Text},
    Index,
    #{<<"type">> := <<"text">>} = Block
) ->
    [#{type => text, index => Index, text => Text, snapshot => maps:get(<<"text">>, Block, <<>>)}];
delta_events(
    #{<<"type">> := <<"thinking_delta">>, <<"thinking">> := Thinking},
    Index,
    #{<<"type">> := <<"thinking">>} = Block
) ->
    [
        #{
            type => thinking,
            index => Index,
            thinking => Thinking,
            snapshot => maps:get(<<"thinking">>, Block, <<>>)
        }
    ];
delta_events(
    #{<<"type">> := <<"input_json_delta">>, <<"partial_json">> := Json},
    Index,
    #{<<"type">> := Type} = Block
) when
    Type =:= <<"tool_use">>; Type =:= <<"server_tool_use">>
->
    [
        #{
            type => input_json,
            index => Index,
            partial_json => Json,
            snapshot => maps:get(partial_json, Block, <<>>)
        }
    ];
delta_events(#{<<"type">> := <<"signature_delta">>, <<"signature">> := Signature}, Index, #{
    <<"type">> := <<"thinking">>
}) ->
    [#{type => signature, index => Index, signature => Signature}];
delta_events(
    #{<<"type">> := <<"citations_delta">>, <<"citation">> := Citation},
    Index,
    #{<<"type">> := <<"text">>} = Block
) ->
    [
        #{
            type => citation,
            index => Index,
            citation => Citation,
            snapshot => nullable_list(maps:get(<<"citations">>, Block, []))
        }
    ];
delta_events(_, _, _) ->
    [].

-doc """
Applies one `content_block_delta` to the content block it addresses.

Text, thinking and the partial JSON of a tool call are appended to what the
block holds so far; a signature replaces it; a citation is appended to the
citations of the block. A delta of an unknown type, or one sent to a block of
another type, leaves the block unchanged.

The partial JSON of a tool call cannot be decoded before the call is complete,
so it is collected under the key `partial_json`, which `close_block/1` turns
into the `input` of the block. The key is an atom, so it can never collide
with a field of the API, whose keys are binaries.
""".
-spec apply_delta(Delta :: map(), Block :: map()) -> map().
apply_delta(
    #{<<"type">> := <<"text_delta">>, <<"text">> := Text}, #{<<"type">> := <<"text">>} = Block
) ->
    Block#{<<"text">> => <<(maps:get(<<"text">>, Block, <<>>))/binary, Text/binary>>};
apply_delta(
    #{<<"type">> := <<"thinking_delta">>, <<"thinking">> := Thinking},
    #{<<"type">> := <<"thinking">>} = Block
) ->
    Block#{<<"thinking">> => <<(maps:get(<<"thinking">>, Block, <<>>))/binary, Thinking/binary>>};
apply_delta(
    #{<<"type">> := <<"input_json_delta">>, <<"partial_json">> := Json},
    #{<<"type">> := Type} = Block
) when
    Type =:= <<"tool_use">>; Type =:= <<"server_tool_use">>
->
    Block#{partial_json => <<(maps:get(partial_json, Block, <<>>))/binary, Json/binary>>};
apply_delta(
    #{<<"type">> := <<"signature_delta">>, <<"signature">> := Signature},
    #{<<"type">> := <<"thinking">>} = Block
) ->
    Block#{<<"signature">> => Signature};
apply_delta(
    #{<<"type">> := <<"citations_delta">>, <<"citation">> := Citation},
    #{<<"type">> := <<"text">>} = Block
) ->
    Citations = maps:get(<<"citations">>, Block, null),
    Block#{<<"citations">> => nullable_list(Citations) ++ [Citation]};
apply_delta(_, Block) ->
    Block.

-doc "`null`, which the API sends for an empty list, read as the empty list.".
-spec nullable_list(json:decode_value()) -> list().
nullable_list(null) ->
    [];
nullable_list(List) when is_list(List) ->
    List.

-doc """
Completes a content block on `content_block_stop`.

Only a tool call needs anything: the JSON collected from its
`input_json_delta` events is decoded into the `input` of the block. A block
whose input arrived empty keeps the `input` that `content_block_start` gave it.
""".
-spec close_block(Block :: map()) -> {ok, map()} | {error, term()}.
close_block(#{partial_json := <<>>} = Block) ->
    {ok, maps:remove(partial_json, Block)};
close_block(#{partial_json := Json} = Block) ->
    try json:decode(Json) of
        Input -> {ok, maps:remove(partial_json, Block#{<<"input">> => Input})}
    catch
        error:_ -> {error, {invalid_tool_input, Json}}
    end;
close_block(Block) ->
    {ok, Block}.

-doc """
Applies the `delta` of a `message_delta` to the snapshot.

`stop_reason`, `stop_sequence` and `stop_details` are always sent, and `null`
is their final value when the turn carries no such detail, so they replace
whatever the snapshot holds. Any other field, such as `container`, is applied
only when the API actually sent a value for it.
""".
-spec apply_message_delta(Delta :: map(), Snapshot :: message()) -> message().
apply_message_delta(Delta, Snapshot) ->
    AlwaysSent = [<<"stop_reason">>, <<"stop_sequence">>, <<"stop_details">>],
    Replaced = maps:with(AlwaysSent, Delta),
    Set = drop_nulls(maps:without(AlwaysSent, Delta)),
    maps:merge(maps:merge(Snapshot, Replaced), Set).

-doc """
Applies the `usage` of a `message_delta` to the snapshot.

Every count is a cumulative total for the whole message, so it overwrites
rather than adds. The counts that do not apply to the turn are left out, and
there `message_start` keeps the last word.
""".
-spec apply_usage(Usage :: map(), Snapshot :: message()) -> message().
apply_usage(Usage, Snapshot) ->
    Current = maps:get(<<"usage">>, Snapshot, #{}),
    Snapshot#{<<"usage">> => maps:merge(Current, drop_nulls(Usage))}.

-doc "Drops the keys the API sent as `null`, which mean \"does not apply\".".
-spec drop_nulls(Map :: map()) -> map().
drop_nulls(Map) ->
    maps:filter(
        fun(_, Value) ->
            Value =/= null
        end,
        Map
    ).
