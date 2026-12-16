%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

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

Thread the continuation returned by `next/1` through the reader. The response
bytes are consumed once. After confirmed EOF, the same owner can read the
cached final message, local projections or text until it closes the stream.
""".

-export([
    new/1,
    new/2,
    new/3,
    new/4,
    next/1,
    current_message_snapshot/1,
    get_final_message/1,
    get_final_text/1,
    text_stream/3,
    close/1,
    parsed_snapshot/1,
    parsed_snapshot/2,
    until_done/1,
    metadata/1,
    valid_snapshot_limits/1,
    get_final_parsed_message/1
]).

-export_type([stream/0, item/0, snapshot_limits/0, snapshot_error/0]).
-export([with_item_hook/2, track_runner_cursor/1]).
-export([finish_observed/1]).
-export_type([observation/0]).

-define(DEFAULT_SNAPSHOT_BYTES, 1048576).

-type snapshot_limits() :: #{max_parse_bytes => 0..4294967295 | undefined}.
-type snapshot_error() ::
    invalid_event | anthropic_partial_json:decode_error() | {invalid_option, snapshot_limits}.

-doc "A raw event of the API, or an event derived from it.".
-type item() :: anthropic_stream:event() | anthropic_message_accumulator:derived_event().

-doc "A message stream. Create it with `new/1` and thread it through `next/1`.".
-opaque stream() :: #{
    raw := anthropic_stream:stream(),
    snapshot := anthropic_message_accumulator:snapshot(),
    pending := [item()],
    stopped := boolean(),
    completed := non_neg_integer(),
    snapshot_limit := non_neg_integer(),
    format := anthropic_structured_output:format(),
    parsed := [anthropic_structured_output:projection()],
    dialect := anthropic_message_accumulator:dialect(),
    tool_mode := anthropic_partial_json:mode(),
    item_hook => fun((item()) -> ok | {error, term()}),
    runner_cursor => true,
    terminal := ets:tid()
}.
-type terminal_result() :: {ok, anthropic_structured_output:parsed_message()} | {error, term()}.
-type observation() :: #{
    result := terminal_result(),
    snapshot := anthropic_message_accumulator:snapshot(),
    completed_blocks := non_neg_integer(),
    message_stop := boolean()
}.

-doc """
Wraps an open raw stream, from which no event has been read yet.

Internal to `anthropic_client_messages:stream/2`, which users open a message
stream with.
""".
-spec new(Raw :: anthropic_stream:stream()) -> stream().
new(Raw) ->
    #{
        raw => Raw,
        snapshot => undefined,
        pending => [],
        stopped => false,
        completed => 0,
        snapshot_limit => ?DEFAULT_SNAPSHOT_BYTES,
        format => omit,
        parsed => [],
        dialect => stable,
        tool_mode => partial,
        terminal => ets:new(?MODULE, [set, private])
    }.

-doc "Wrap an owned raw stream with a bound on automatic tool snapshot parsing.".
-spec new(anthropic_stream:stream(), snapshot_limits()) ->
    {ok, stream()} | {error, {invalid_option, snapshot_limits}}.
new(Raw, Options) ->
    new(Raw, Options, omit).

-doc "Keep the selected local format independent of the wire schema override.".
-spec new(anthropic_stream:stream(), snapshot_limits(), anthropic_structured_output:format()) ->
    {ok, stream()} | {error, {invalid_option, snapshot_limits}}.
new(Raw, Options, Format) ->
    new(Raw, Options, Format, #{dialect => stable, tool_mode => partial}).

-type replay_options() :: #{
    dialect := anthropic_message_accumulator:dialect(), tool_mode := anthropic_partial_json:mode()
}.

-doc "Select a dialect explicitly for pinned beta event replay without opening a beta resource.".
-spec new(
    anthropic_stream:stream(),
    snapshot_limits(),
    anthropic_structured_output:format(),
    replay_options()
) -> {ok, stream()} | {error, {invalid_option, snapshot_limits}}.
new(Raw, Options, Format, #{dialect := Dialect, tool_mode := ToolMode}) ->
    case snapshot_limit(Options) of
        {ok, Limit} ->
            {ok, (new(Raw))#{
                snapshot_limit := Limit, format := Format, dialect := Dialect, tool_mode := ToolMode
            }};
        {error, _} = Error ->
            Error
    end.

-doc "Project a derived text event's JSON prefix with the default parser budget.".
-spec parsed_snapshot(item()) -> {ok, json:decode_value()} | {error, snapshot_error()}.
parsed_snapshot(Event) ->
    parsed_snapshot(Event, #{}).

-doc "Project a derived text event, including a trailing value string, within the supplied budget.".
-spec parsed_snapshot(item(), snapshot_limits()) ->
    {ok, json:decode_value()} | {error, snapshot_error()}.
parsed_snapshot(#{type := text, snapshot := Bytes}, Options) when is_binary(Bytes) ->
    case snapshot_limit(Options) of
        {ok, Limit} -> anthropic_partial_json:decode(Bytes, trailing_strings, Limit);
        {error, _} = Error -> Error
    end;
parsed_snapshot(_, _) ->
    {error, invalid_event}.

-doc "Resolve an optional byte bound and reject unexpected parser options.".
-spec snapshot_limit(term()) ->
    {ok, non_neg_integer()} | {error, {invalid_option, snapshot_limits}}.
snapshot_limit(Options) when is_map(Options) ->
    case maps:keys(Options) -- [max_parse_bytes] of
        [] ->
            case maps:get(max_parse_bytes, Options, undefined) of
                undefined -> {ok, ?DEFAULT_SNAPSHOT_BYTES};
                Limit when is_integer(Limit), Limit >= 0, Limit =< 4294967295 -> {ok, Limit};
                _ -> {error, {invalid_option, snapshot_limits}}
            end;
        _ ->
            {error, {invalid_option, snapshot_limits}}
    end;
snapshot_limit(_) ->
    {error, {invalid_option, snapshot_limits}}.

-doc "Check a stream snapshot budget before acquiring an HTTP response.".
-spec valid_snapshot_limits(term()) -> boolean().
valid_snapshot_limits(Options) ->
    case snapshot_limit(Options) of
        {ok, _} -> true;
        {error, _} -> false
    end.

-doc "Drain the stream until the final message and transport cleanup are confirmed.".
-spec until_done(stream()) -> ok | {error, term()}.
until_done(Stream) ->
    case get_final_message(Stream) of
        {ok, _} -> ok;
        {error, _} = Error -> Error
    end.

-doc "Add a projection to a tool delta without modifying its legacy binary snapshot.".
-spec with_tool_snapshot(item(), non_neg_integer(), anthropic_partial_json:mode()) -> item().
with_tool_snapshot(#{type := input_json, snapshot := Bytes} = Item, Limit, Mode) ->
    case anthropic_partial_json:decode(Bytes, Mode, Limit) of
        {ok, Value} -> Item#{parsed_snapshot => Value};
        {error, _} -> Item
    end;
with_tool_snapshot(Item, _, _) ->
    Item.

-doc "Return the response observed when opening the underlying SSE stream.".
-spec metadata(stream()) -> anthropic_http:metadata().
metadata(#{raw := Raw}) ->
    anthropic_stream:metadata(Raw).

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
next(#{terminal := Table} = Stream) ->
    case ets:info(Table, owner) of
        Owner when Owner =:= self() -> next_owned(Stream);
        undefined -> {error, stream_closed};
        _ -> {error, invalid_stream_owner}
    end.

-doc "Deliver pending items or consume the raw stream without replaying cached terminal bytes.".
-spec next_owned(stream()) -> {ok, item(), stream()} | eos | {error, term()}.
next_owned(#{terminal := Table} = Stream) ->
    case ets:lookup(Table, final) of
        [{final, {ok, _}}] -> eos;
        [{final, {error, empty_stream}}] -> eos;
        [{final, {error, _} = Error}] -> Error;
        [] -> read_tracked(Stream)
    end.

-doc false.
-spec track_runner_cursor(stream()) -> stream().
track_runner_cursor(Stream) ->
    Stream#{runner_cursor => true}.

-doc "Retain one current cursor for a runner that may resume after partial application reads.".
-spec read_tracked(stream()) -> {ok, item(), stream()} | eos | {error, term()}.
read_tracked(#{terminal := Table, runner_cursor := true} = Stream) ->
    Current =
        case ets:lookup(Table, current_cursor) of
            [{current_cursor, Last}] -> Last;
            [] -> Stream
        end,
    case read_next(Current) of
        {ok, _, Next} = Result ->
            true = ets:insert(Table, {current_cursor, Next}),
            Result;
        Terminal ->
            true = ets:delete(Table, current_cursor),
            Terminal
    end;
read_tracked(Stream) ->
    read_next(Stream).

-doc false.
-spec with_item_hook(stream(), fun((item()) -> ok | {error, term()})) -> stream().
with_item_hook(Stream, Hook) ->
    Stream#{item_hook => Hook}.

-doc "Deliver a pending item, read a raw item or store the confirmed terminal outcome.".
-spec read_next(stream()) -> {ok, item(), stream()} | eos | {error, term()}.
read_next(#{pending := [Item | Rest]} = Stream) ->
    case maps:get(item_hook, Stream, undefined) of
        undefined ->
            {ok, Item, Stream#{pending := Rest}};
        Hook ->
            case Hook(Item) of
                ok -> {ok, Item, Stream#{pending := Rest}};
                {error, _} = Error -> processing_failure(Stream, Error)
            end
    end;
read_next(
    #{
        raw := Raw,
        snapshot := Snapshot,
        stopped := Stopped,
        completed := Completed,
        dialect := Dialect
    } = Stream
) ->
    Read =
        try
            anthropic_stream:next(Raw)
        catch
            _:_ -> invalid_decoder
        end,
    case Read of
        {ok, Event, NewRaw} ->
            try
                case anthropic_message_accumulator:accumulate(Event, Snapshot, Dialect) of
                    {ok, Updated} ->
                        Limit = maps:get(snapshot_limit, Stream),
                        Items = [
                            with_tool_snapshot(Item, Limit, maps:get(tool_mode, Stream))
                         || Item <- anthropic_message_accumulator:build_events(
                                Event, Updated, Dialect
                            )
                        ],
                        advance(Event, Stream#{
                            raw := NewRaw,
                            snapshot := Updated,
                            pending := Items,
                            completed := Completed + stopped_block(Event),
                            stopped := Stopped orelse is_message_stop(Event)
                        });
                    {error, _} = Error ->
                        processing_failure(Stream#{raw := NewRaw}, Error)
                end
            catch
                _:_ -> processing_failure(Stream#{raw := NewRaw}, {error, stream_projection_failed})
            end;
        invalid_decoder ->
            processing_failure(Stream, {error, stream_decoding_failed});
        eos when Stopped; Snapshot =:= undefined ->
            remember(Stream, final_result(Stream)),
            eos;
        eos ->
            Error = {error, {incomplete_message, Snapshot}},
            remember(Stream, Error),
            Error;
        {error, _} = Error ->
            remember(Stream, Error),
            Error
    end.

-doc "Count a complete content block independently of derived event delivery.".
-spec stopped_block(anthropic_stream:event()) -> 0 | 1.
stopped_block(#{<<"type">> := <<"content_block_stop">>}) -> 1;
stopped_block(_) -> 0.

-doc "Release the lease and cache the primary error with its cleanup outcome when required.".
-spec processing_failure(stream(), {error, term()}) -> {error, term()}.
processing_failure(#{raw := Raw} = Stream, {error, Reason} = Error) ->
    Cleanup =
        case anthropic_stream:close(Raw) of
            ok -> confirmed;
            {error, _} -> unconfirmed
        end,
    WithCleanup = {error, {stream_error, #{reason => Reason, cleanup => Cleanup}}},
    Result =
        case {Reason, Cleanup} of
            {{invalid_stream_event, _}, _} -> WithCleanup;
            {stream_projection_failed, _} -> WithCleanup;
            {stream_decoding_failed, _} -> WithCleanup;
            {_, confirmed} -> Error;
            {_, unconfirmed} -> WithCleanup
        end,
    remember(Stream, Result),
    Result.

-doc "Attach validated local projections to derived stop events while preserving the wire snapshot.".
-spec advance(anthropic_stream:event(), stream()) -> {ok, item(), stream()} | eos | {error, term()}.
advance(
    #{<<"type">> := <<"content_block_stop">>, <<"index">> := Index},
    #{
        pending := [#{content_block := #{<<"type">> := <<"text">>, <<"text">> := Text}} = Stop],
        format := Format,
        parsed := Earlier
    } = Stream
) when Format =/= omit ->
    case anthropic_structured_output:value(Text, Format) of
        {ok, Value} ->
            Projection = #{index => Index, value => Value},
            read_next(Stream#{
                parsed := [Projection | Earlier], pending := [Stop#{parsed_output => Value}]
            });
        {error, Reason} ->
            structured_failure(Stream, Index, Reason)
    end;
advance(
    #{<<"type">> := <<"message_stop">>},
    #{pending := [Stop], format := Format, parsed := Earlier} = Stream
) when Format =/= omit ->
    read_next(Stream#{pending := [Stop#{parsed_output => lists:reverse(Earlier)}]});
advance(_, Stream) ->
    read_next(Stream).

-doc "Preserve the observed snapshot and prior projections when a block fails validation.".
-spec structured_failure(stream(), non_neg_integer(), anthropic_structured_output:reason()) ->
    {error, anthropic_structured_output:failure()}.
structured_failure(#{raw := Raw, snapshot := Message, parsed := Earlier} = Stream, Index, Reason) ->
    Cleanup =
        case anthropic_stream:close(Raw) of
            ok -> confirmed;
            {error, _} -> unconfirmed
        end,
    Error =
        {error,
            {structured_output_error, #{
                index => Index,
                reason => Reason,
                metadata => metadata(Stream),
                cleanup => Cleanup,
                partial => #{message => Message, parsed_output => lists:reverse(Earlier)}
            }}},
    remember(Stream, Error),
    Error.

-doc "Read to the confirmed terminal message and return its separate local projections.".
-spec get_final_parsed_message(stream()) ->
    {ok, anthropic_structured_output:parsed_message()} | {error, term()}.
get_final_parsed_message(#{terminal := Table} = Stream) ->
    case next(Stream) of
        {ok, _, Next} ->
            get_final_parsed_message(Next);
        eos ->
            [{final, Result}] = ets:lookup(Table, final),
            Result;
        {error, _} = Error ->
            Error
    end.

-doc "Finish using the existing stream state machine and retain the latest observed snapshot even upon failure.".
-spec finish_observed(stream()) -> observation().
finish_observed(#{terminal := Table} = Stream) ->
    case ets:info(Table, owner) of
        undefined ->
            observation(Stream, {error, closed});
        Owner when Owner =:= self() ->
            Result = get_final_parsed_message(Stream),
            case ets:lookup(Table, observed) of
                [{observed, Observed}] -> Observed;
                [] -> observation(Stream, Result)
            end;
        _ ->
            observation(Stream, {error, invalid_stream_owner})
    end.

-doc "Describe the actually observed snapshot and block boundaries without inventing a final message.".
-spec observation(stream(), terminal_result()) -> observation().
observation(#{snapshot := Snapshot, completed := Completed, stopped := Stopped}, Result) ->
    #{
        snapshot => Snapshot,
        completed_blocks => Completed,
        message_stop => Stopped,
        result => Result
    }.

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
    case get_final_parsed_message(Stream) of
        {ok, #{message := Message}} -> {ok, Message};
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
close(#{raw := Raw, terminal := Table}) ->
    Result = anthropic_stream:close(Raw),
    case ets:info(Table, owner) of
        Owner when Owner =:= self() -> true = ets:delete(Table);
        _ -> ok
    end,
    Result.

%% ===================
%% Internal functions
%% ===================

-doc "Whether the raw event is the `message_stop` that completes the message.".
-spec is_message_stop(anthropic_stream:event()) -> boolean().
is_message_stop(#{<<"type">> := <<"message_stop">>}) ->
    true;
is_message_stop(_) ->
    false.

-doc "Return the observed terminal snapshot and projections after confirmed raw EOF.".
-spec final_result(stream()) ->
    {ok, anthropic_structured_output:parsed_message()} | {error, empty_stream}.
final_result(#{snapshot := undefined}) ->
    {error, empty_stream};
final_result(#{snapshot := Message, parsed := Parsed}) ->
    {ok, #{message => Message, parsed_output => lists:reverse(Parsed)}}.

-doc "Retain one terminal outcome until explicit close or owner death.".
-spec remember(stream(), {ok, anthropic_structured_output:parsed_message()} | {error, term()}) ->
    ok.
remember(#{terminal := Table} = Stream, Result) ->
    true = ets:insert(Table, [{final, Result}, {observed, observation(Stream, Result)}]),
    ok.
