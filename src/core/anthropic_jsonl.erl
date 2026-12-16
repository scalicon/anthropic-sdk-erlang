%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_jsonl).

-moduledoc "Incremental JSONL decoding with bounded line size and explicit cleanup.".

-export([fold/3]).
-export_type([failure/1]).

-type reason() ::
    invalid_json
    | invalid_utf8
    | line_too_long
    | callback_failed
    | timeout
    | cancelled
    | cleanup_timeout
    | anthropic_body:body_error().
-type callback(A) :: fun((json:decode_value(), A) -> {cont, A} | {halt, A}).
-type failure(A) ::
    {jsonl_error, #{
        reason := reason(),
        line := pos_integer(),
        partial := #{acc := A, records_delivered := non_neg_integer(), bytes := binary()},
        cleanup := confirmed | pending | unconfirmed
    }}.
-type state(A) :: #{
    acc := A,
    fold := callback(A),
    tail := binary(),
    skip_lf := boolean(),
    line := pos_integer(),
    count := non_neg_integer(),
    limit := pos_integer(),
    deadline := integer(),
    ref := reference()
}.
-type progress(A) :: {cont, state(A)} | {halt, state(A)} | {error, reason(), state(A)}.

-doc "Fold actual observed records and preserve accumulated results on parse, callback and IO failure.".
-spec fold(anthropic_body:body(), callback(A), A) -> {ok, A} | {error, failure(A)}.
fold(Body, Fun, Acc) ->
    Limits = anthropic_body:operation_limits(Body),
    consume(Body, #{
        acc => Acc,
        fold => Fun,
        tail => <<>>,
        skip_lf => false,
        line => 1,
        count => 0,
        limit => maps:get(max_jsonl_line_bytes, Limits),
        ref => anthropic_body:operation_ref(Body),
        deadline => erlang:monotonic_time(millisecond) + maps:get(bulk_total_ms, Limits)
    }).

-doc "Consume one chunk at a time using the shared absolute bulk deadline.".
-spec consume(anthropic_body:body(), state(A)) -> {ok, A} | {error, failure(A)}.
consume(Body, #{deadline := Deadline} = State) ->
    case anthropic_body:read_before(Body, default, Deadline) of
        {ok, Bytes, Next} ->
            case scan(Bytes, State) of
                {cont, Updated} -> consume(Next, Updated);
                {halt, Updated} -> finish(Next, Updated);
                {error, Reason, Updated} -> fail(Next, Reason, Updated)
            end;
        eof ->
            case decode_line(State) of
                {_, #{acc := Acc}} -> {ok, Acc};
                {error, Reason, Updated} -> result_error(Reason, Updated, confirmed, <<>>)
            end;
        {error, {body_error, #{cleanup := Cleanup, partial := Bytes}} = Reason} ->
            result_error(Reason, State, Cleanup, Bytes)
    end.

-doc "Recognize LF, CRLF and CR, including CRLF split between transport chunks.".
-spec scan(binary(), state(A)) -> progress(A).
scan(<<>>, State) ->
    {cont, State};
scan(<<10, Rest/binary>>, #{skip_lf := true} = State) ->
    scan(Rest, State#{skip_lf := false});
scan(Bytes, #{skip_lf := true} = State) ->
    scan(Bytes, State#{skip_lf := false});
scan(Bytes, #{tail := Tail, limit := Limit} = State) ->
    case binary:match(Bytes, [<<10>>, <<13>>]) of
        nomatch when byte_size(Tail) + byte_size(Bytes) =< Limit ->
            {cont, State#{tail := <<Tail/binary, Bytes/binary>>}};
        {Offset, 1} when byte_size(Tail) + Offset =< Limit ->
            <<Prefix:Offset/binary, Separator, Rest/binary>> = Bytes,
            case decode_line(State#{tail := <<Tail/binary, Prefix/binary>>}) of
                {cont, #{line := Line} = Updated} ->
                    scan(Rest, Updated#{tail := <<>>, skip_lf := Separator =:= 13, line := Line + 1});
                Outcome ->
                    Outcome
            end;
        _ ->
            Prefix = binary:part(Bytes, 0, min(byte_size(Bytes), Limit - byte_size(Tail))),
            {error, line_too_long, State#{tail := <<Tail/binary, Prefix/binary>>}}
    end.

-doc "Decode one nonempty record and stop immediately on a callback exception.".
-spec decode_line(state(A)) -> progress(A).
decode_line(#{tail := <<>>} = State) ->
    {cont, State};
decode_line(
    #{
        tail := Line,
        fold := Fun,
        acc := Acc,
        count := Count,
        deadline := Deadline,
        ref := Ref
    } = State
) ->
    case unicode:characters_to_binary(Line) of
        Line ->
            case decode(Line) of
                {ok, Value} ->
                    case anthropic_callback:run(Ref, Deadline, fun() -> Fun(Value, Acc) end) of
                        {ok, {Tag, NextAcc}} when Tag =:= cont; Tag =:= halt ->
                            {Tag, State#{acc := NextAcc, count := Count + 1}};
                        {error, Reason} when Reason =:= timeout; Reason =:= cancelled ->
                            {error, Reason, State};
                        _ ->
                            {error, callback_failed, State}
                    end;
                invalid ->
                    {error, invalid_json, State}
            end;
        _ ->
            {error, invalid_utf8, State}
    end.

-doc "Classify JSON decoding failure without retaining exception payloads.".
-spec decode(binary()) -> {ok, json:decode_value()} | invalid.
decode(Bytes) ->
    try json:decode(Bytes) of
        Value -> {ok, Value}
    catch
        error:_ -> invalid
    end.

-doc "Close a halted read and return success only after confirmed cleanup.".
-spec finish(anthropic_body:body(), state(A)) -> {ok, A} | {error, failure(A)}.
finish(Body, #{acc := Acc} = State) ->
    case anthropic_body:close(Body) of
        ok ->
            {ok, Acc};
        {error, {body_error, #{cleanup := Cleanup}}} ->
            result_error(cleanup_timeout, State, Cleanup, <<>>)
    end.

-doc "Preserve the parse or callback failure even if cancel/close cannot confirm release.".
-spec fail(anthropic_body:body(), reason(), state(A)) -> {error, failure(A)}.
fail(Body, Reason, State) ->
    Cleanup =
        case anthropic_body:close(Body) of
            ok -> confirmed;
            {error, {body_error, #{cleanup := Status}}} -> Status
        end,
    result_error(Reason, State, Cleanup, <<>>).

-doc "Report the failing line, bounded observed prefix and the accumulator before failure.".
-spec result_error(reason(), state(A), confirmed | pending | unconfirmed, binary()) ->
    {error, failure(A)}.
result_error(
    Reason,
    #{acc := Acc, tail := Tail, limit := Limit, count := Count, line := Line},
    Cleanup,
    Extra
) ->
    Prefix = binary:part(Extra, 0, min(byte_size(Extra), Limit - byte_size(Tail))),
    {error,
        {jsonl_error, #{
            reason => Reason,
            line => Line,
            partial => #{
                acc => Acc, records_delivered => Count, bytes => <<Tail/binary, Prefix/binary>>
            },
            cleanup => Cleanup
        }}}.
