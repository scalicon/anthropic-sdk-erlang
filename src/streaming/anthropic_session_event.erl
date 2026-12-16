%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_session_event).

-moduledoc "Fold preview events from Claude API and Bedrock Sessions into immutable agent messages.".

-export([accumulate_managed_agents_event/2]).
-export_type([snapshot/0, reason/0]).

-type object() :: #{binary() => json:decode_value()}.
-type snapshot() :: object().
-type reason() ::
    #{reason := delta_without_start, event_id := binary() | undefined}
    | #{reason := index_beyond_content, index := non_neg_integer(), length := non_neg_integer()}
    | #{reason := invalid_session_preview}.

-doc """
Start an agent.message preview with an epoch timestamp, fold deltas by index,
or replace the preview with the final event. Other event types preserve the
snapshot. Invalid ordering returns an error without changing the input.
""".
-spec accumulate_managed_agents_event(snapshot() | undefined, object()) ->
    {ok, snapshot() | undefined} | {error, reason()}.
accumulate_managed_agents_event(_, #{
    <<"type">> := <<"event_start">>,
    <<"event">> := #{<<"type">> := <<"agent.message">>, <<"id">> := Id}
}) when is_binary(Id) ->
    {ok, #{
        <<"type">> => <<"agent.message">>,
        <<"id">> => Id,
        <<"content">> => [],
        <<"processed_at">> => <<"1970-01-01T00:00:00Z">>
    }};
accumulate_managed_agents_event(_, #{<<"type">> := <<"agent.message">>} = Final) ->
    {ok, Final};
accumulate_managed_agents_event(undefined, #{<<"type">> := <<"event_delta">>} = Event) ->
    Id =
        case maps:get(<<"event_id">>, Event, undefined) of
            Value when is_binary(Value) -> Value;
            _ -> undefined
        end,
    {error, #{reason => delta_without_start, event_id => Id}};
accumulate_managed_agents_event(#{<<"content">> := Content} = Snapshot, #{
    <<"type">> := <<"event_delta">>, <<"delta">> := Delta
}) when is_list(Content), is_map(Delta) ->
    accumulate_delta(Snapshot, Content, Delta);
accumulate_managed_agents_event(_, #{<<"type">> := <<"event_delta">>}) ->
    {error, #{reason => invalid_session_preview}};
accumulate_managed_agents_event(Snapshot, _) ->
    {ok, Snapshot}.

-doc "Normalize an omitted or null index and reject a delta beyond the next available content slot.".
-spec accumulate_delta(snapshot(), [json:decode_value()], object()) ->
    {ok, snapshot()} | {error, reason()}.
accumulate_delta(Snapshot, Content, #{<<"content">> := Fragment} = Delta) when is_map(Fragment) ->
    Index =
        case maps:get(<<"index">>, Delta, null) of
            null -> 0;
            Value -> Value
        end,
    Length = length(Content),
    case Index of
        I when is_integer(I), I > Length ->
            {error, #{reason => index_beyond_content, index => I, length => Length}};
        I when is_integer(I), I >= 0 ->
            {ok, Snapshot#{<<"content">> := put_fragment(Content, I, Fragment)}};
        _ ->
            {error, #{reason => invalid_session_preview}}
    end;
accumulate_delta(_, _, _) ->
    {error, #{reason => invalid_session_preview}}.

-doc "Append a first fragment or merge text into an existing text entry without altering other blocks.".
-spec put_fragment([json:decode_value()], non_neg_integer(), object()) -> [json:decode_value()].
put_fragment([], 0, Fragment) ->
    [Fragment];
put_fragment(
    [
        #{<<"type">> := <<"text">>, <<"text">> := Prefix} = Existing | Rest
    ],
    0,
    #{<<"type">> := <<"text">>, <<"text">> := Text}
) when is_binary(Prefix), is_binary(Text) ->
    [Existing#{<<"text">> := <<Prefix/binary, Text/binary>>} | Rest];
put_fragment(Content, 0, _) ->
    Content;
put_fragment([Block | Rest], Index, Fragment) ->
    [Block | put_fragment(Rest, Index - 1, Fragment)].
