%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_body).

-moduledoc "Owned, bounded pull cursors over the Client's existing Gun leases.".

-export([
    from_wire/4,
    from_bytes/3,
    metadata/1,
    read/2,
    buffer/1, buffer/2,
    close/1,
    valid_limits/1,
    defaults/0
]).
-export_type([body/0, body_error/0, limits/0, resolved_limits/0]).
-export([fold_jsonl/3, write_to_file/3, write_to_sink/2]).
-export([operation_limits/1, operation_ref/1, read_before/3, owned_by_self/1]).

-type chunk_bytes() :: 1024..65536.
-type max_buffer_bytes() :: 65536..33554432.
-type max_cache_bytes() :: 0..8388608.
-type max_jsonl_line_bytes() :: 1024..4194304.
-type max_multipart_bytes() :: 1..134217728.
-type bulk_total_ms() :: 1..4294967295.
-type limits() :: #{
    chunk_bytes => chunk_bytes(),
    max_buffer_bytes => max_buffer_bytes(),
    max_cache_bytes => max_cache_bytes(),
    max_jsonl_line_bytes => max_jsonl_line_bytes(),
    max_multipart_bytes => max_multipart_bytes(),
    bulk_total_ms => bulk_total_ms()
}.
-type resolved_limits() :: #{
    chunk_bytes := chunk_bytes(),
    max_buffer_bytes := max_buffer_bytes(),
    max_cache_bytes := max_cache_bytes(),
    max_jsonl_line_bytes := max_jsonl_line_bytes(),
    max_multipart_bytes := max_multipart_bytes(),
    bulk_total_ms := bulk_total_ms()
}.
-type reason() ::
    timeout
    | cancelled
    | invalid_body_owner
    | body_closed
    | body_consumed
    | stale_body
    | body_busy
    | cleanup_timeout
    | body_limit
    | buffer_overflow
    | unsupported_mode
    | unsupported_encoding
    | invalid_read_size
    | {transport, atom()}.
-type status() :: confirmed | pending | unconfirmed.
-type body_error() ::
    {body_error, #{
        reason := reason(),
        partial := binary(),
        bytes_consumed := non_neg_integer(),
        cleanup := status(),
        metadata => anthropic_http:metadata()
    }}.
-opaque body() :: #{
    wire := anthropic_http:stream_handle() | undefined,
    owner := pid(),
    state := atomics:atomics_ref(),
    generation := non_neg_integer(),
    metadata := anthropic_http:metadata(),
    timeout := timeout(),
    limits := resolved_limits(),
    tail := binary(),
    pending := non_neg_integer(),
    final := boolean(),
    consumed := non_neg_integer()
}.

-doc "Return the defaults for new raw, lazy and multipart operations only.".
-spec defaults() ->
    #{
        chunk_bytes := 65536,
        max_buffer_bytes := 8388608,
        max_cache_bytes := 2097152,
        max_jsonl_line_bytes := 1048576,
        max_multipart_bytes := 33554432,
        bulk_total_ms := 300000
    }.
defaults() ->
    #{
        chunk_bytes => 65536,
        max_buffer_bytes => 8388608,
        max_cache_bytes => 2097152,
        max_jsonl_line_bytes => 1048576,
        max_multipart_bytes => 33554432,
        bulk_total_ms => 300000
    }.

-doc "Validate all supported limit fields before dispatch and reject unknown options.".
-spec valid_limits(term()) -> boolean().
valid_limits(Options) when is_map(Options) ->
    Ranges = #{
        chunk_bytes => {1024, 65536},
        max_buffer_bytes => {65536, 33554432},
        max_cache_bytes => {0, 8388608},
        max_jsonl_line_bytes => {1024, 4194304},
        max_multipart_bytes => {1, 134217728},
        bulk_total_ms => {1, 4294967295}
    },
    maps:fold(
        fun(Key, Value, Good) ->
            Good andalso
                case maps:find(Key, Ranges) of
                    {ok, {Min, Max}} -> is_integer(Value) andalso Value >= Min andalso Value =< Max;
                    error -> false
                end
        end,
        true,
        Options
    );
valid_limits(_) ->
    false.

-doc "Make a cursor for a lease already owned by this process after response headers.".
-spec from_wire(
    anthropic_http:stream_handle(), anthropic_http:metadata(), timeout(), resolved_limits()
) -> body().
from_wire(Wire, Meta, Timeout, Limits) ->
    #{
        wire => Wire,
        owner => self(),
        state => atomics:new(3, []),
        generation => 0,
        metadata => Meta,
        timeout => Timeout,
        limits => Limits,
        tail => <<>>,
        pending => 0,
        final => false,
        consumed => 0
    }.

-doc "Create a finite no-network Body for bytes already supplied by middleware or a complete response.".
-spec from_bytes(binary(), anthropic_http:metadata(), resolved_limits()) -> body().
from_bytes(Bytes, Meta, Limits) ->
    #{
        wire => undefined,
        owner => self(),
        state => atomics:new(3, []),
        generation => 0,
        metadata => Meta,
        timeout => 0,
        limits => Limits,
        tail => Bytes,
        pending => 0,
        final => true,
        consumed => 0
    }.

-doc "Return the response head, including all observed repeated headers.".
-spec metadata(body()) -> anthropic_http:metadata().
metadata(#{metadata := Meta}) -> Meta.

-doc "Expose resolved byte and operation budgets to the internal Body consumers.".
-spec operation_limits(body()) -> resolved_limits().
operation_limits(#{limits := Limits}) -> Limits.

-doc "Confirm that a consumer may start writing from this Body.".
-spec owned_by_self(body()) -> boolean().
owned_by_self(#{owner := Owner}) -> Owner =:= self().

-doc "Pull a chunk while also honoring a caller-established absolute monotonic deadline.".
-spec read_before(body(), default | 1..65536, integer()) ->
    {ok, binary(), body()} | eof | {error, body_error()}.
read_before(#{timeout := Timeout} = Body, Max, Deadline) ->
    case Deadline - erlang:monotonic_time(millisecond) of
        Remaining when Remaining > 0 ->
            case read(Body#{timeout := min(Timeout, Remaining)}, Max) of
                {ok, Chunk, Next} -> {ok, Chunk, Next#{timeout := Timeout}};
                Result -> Result
            end;
        _ ->
            failure(Body, timeout, <<>>, close_status(close(Body)))
    end.

-doc "Decode bounded JSONL records from the current Body position and close on a halted fold.".
-spec fold_jsonl(body(), fun((json:decode_value(), A) -> {cont, A} | {halt, A}), A) ->
    {ok, A} | {error, anthropic_jsonl:failure(A)}.
fold_jsonl(Body, Fun, Acc) -> anthropic_jsonl:fold(Body, Fun, Acc).

-doc "Write the remaining body to a temporary sibling and publish it after confirmed cleanup.".
-spec write_to_file(body(), file:filename_all(), anthropic_body_sink:file_options()) ->
    {ok, anthropic_body_sink:file_result()} | {error, anthropic_body_sink:sink_error()}.
write_to_file(Body, Path, Options) -> anthropic_body_sink:write_to_file(Body, Path, Options).

-doc "Write bounded chunks to an explicit sink and release only SDK-owned resources.".
-spec write_to_sink(body(), anthropic_body_sink:sink()) ->
    {ok, anthropic_body_sink:sink_result()} | {error, anthropic_body_sink:sink_error()}.
write_to_sink(Body, Sink) -> anthropic_body_sink:write_to_sink(Body, Sink).

-doc "Select the live operation's cancellation token, or a private token for a finite Body.".
-spec operation_ref(body()) -> reference().
operation_ref(#{wire := undefined}) -> make_ref();
operation_ref(#{wire := Wire}) -> anthropic_http:stream_operation(Wire).

-doc "Pull at most MaxBytes, returning the sole valid continuation or EOF.".
-spec read(body(), default | 1..65536) -> {ok, binary(), body()} | eof | {error, body_error()}.
read(#{owner := Owner} = Body, _) when Owner =/= self() ->
    failure(Body, invalid_body_owner, <<>>, pending);
read(#{limits := #{chunk_bytes := Default}} = Body, default) ->
    read(Body, Default);
read(Body, Max) when is_integer(Max), Max >= 1, Max =< 65536 -> pull(Body, Max);
read(Body, _) ->
    failure(Body, invalid_read_size, <<>>, pending).

-doc "Check the linear cursor and terminal state before any transport activity.".
-spec pull(body(), pos_integer()) -> {ok, binary(), body()} | eof | {error, body_error()}.
pull(#{state := State, generation := Gen, timeout := Timeout} = Body, Max) ->
    case atomics:get(State, 1) of
        1 ->
            failure(Body, body_closed, <<>>, confirmed);
        2 ->
            failure(Body, cleanup_timeout, <<>>, unconfirmed);
        3 ->
            failure(Body, body_consumed, <<>>, pending);
        4 ->
            failure(Body, body_consumed, <<>>, confirmed);
        5 ->
            eof;
        0 ->
            case atomics:compare_exchange(State, 2, Gen, Gen + 1) of
                ok -> read_current(Body#{generation := Gen + 1}, Max, read_deadline(Timeout));
                _ -> failure(Body, stale_body, <<>>, pending)
            end
    end.

-doc "Split existing tail first, then request a single transport item if necessary.".
-spec read_current(body(), pos_integer(), integer() | infinity) ->
    {ok, binary(), body()} | eof | {error, body_error()}.
read_current(#{tail := Tail, consumed := Consumed} = Body, Max, _) when byte_size(Tail) > 0 ->
    Size = min(byte_size(Tail), Max),
    <<Chunk:Size/binary, Rest/binary>> = Tail,
    Next = Body#{tail := binary:copy(Rest), consumed := Consumed + Size},
    {ok, binary:copy(Chunk), acknowledge_tail(Next)};
read_current(#{final := true, state := State}, _, _) ->
    atomics:put(State, 1, 5),
    eof;
read_current(Body, Max, Deadline) ->
    case anthropic_retry:remaining(Deadline) of
        0 -> failure(Body, timeout, <<>>, close_status(close(Body)));
        Remaining -> read_wire(Body, Max, Deadline, Remaining)
    end.

-doc "Confirm final release or preserve any observed partial bytes with the transport failure.".
-spec read_wire(body(), pos_integer(), integer() | infinity, timeout()) ->
    {ok, binary(), body()} | eof | {error, body_error()}.
read_wire(#{wire := Wire, state := State} = Body, Max, Deadline, Remaining) ->
    case anthropic_http:read_entity(Wire, Remaining) of
        {chunk, <<>>} ->
            ok = anthropic_http:ack_entity(Wire, 0),
            read_current(Body, Max, Deadline);
        {chunk, Bytes} ->
            read_current(Body#{tail := Bytes, pending := byte_size(Bytes)}, Max, Deadline);
        {final, Bytes} ->
            ok = atomics:put(State, 3, 1),
            read_current(Body#{tail := Bytes, final := true}, Max, Deadline);
        {error, Reason, Prefix, Cleanup} ->
            atomics:put(
                State,
                1,
                case Cleanup of
                    confirmed -> 4;
                    _ -> 2
                end
            ),
            failure(Body, Reason, Prefix, Cleanup)
    end.

-doc "Use a single receive deadline for the pull, including empty transport frames.".
-spec read_deadline(timeout()) -> infinity | integer().
read_deadline(infinity) -> infinity;
read_deadline(Timeout) -> erlang:monotonic_time(millisecond) + Timeout.

-doc "Release transport queue reservation only after the last bytes of a nonterminal chunk are pulled.".
-spec acknowledge_tail(body()) -> body().
acknowledge_tail(#{wire := Wire, tail := <<>>, final := false, pending := Pending} = Body) when
    Wire =/= undefined
->
    ok = anthropic_http:ack_entity(Wire, Pending),
    Body#{pending := 0};
acknowledge_tail(Body) ->
    Body.

-doc "Buffer an untouched entity under its byte and total-operation limits.".
-spec buffer(body()) -> {ok, anthropic_response:response()} | {error, body_error()}.
buffer(Body) -> buffer(Body, infinity).

-doc "Buffer under both the entity budget and an optional enclosing request deadline.".
-spec buffer(body(), integer() | infinity) ->
    {ok, anthropic_response:response()} | {error, body_error()}.
buffer(#{state := State, limits := Limits} = Body, Deadline) ->
    case {maps:get(owner, Body) =:= self(), atomics:get(State, 2)} of
        {false, _} ->
            failure(Body, invalid_body_owner, <<>>, pending);
        {true, 0} ->
            collect(Body, [], #{
                left => maps:get(max_buffer_bytes, Limits),
                deadline => min(
                    Deadline, erlang:monotonic_time(millisecond) + maps:get(bulk_total_ms, Limits)
                )
            });
        {true, _} ->
            failure(Body, body_consumed, <<>>, pending)
    end.

-doc "Collect full chunks while enforcing an absolute bulk deadline and preserving a bounded prefix.".
-spec collect(body(), [binary()], #{left := non_neg_integer(), deadline := integer()}) ->
    {ok, anthropic_response:response()} | {error, body_error()}.
collect(
    #{timeout := Timeout, limits := Limits} = Body,
    Chunks,
    #{left := Left, deadline := Deadline} = Budget
) ->
    Remaining = Deadline - erlang:monotonic_time(millisecond),
    Result =
        case Remaining > 0 of
            true -> read(Body#{timeout := min(Timeout, Remaining)}, min(65536, Left + 1));
            false -> failure(Body, timeout, <<>>, close_status(close(Body)))
        end,
    case Result of
        {ok, Bytes, Next} when byte_size(Bytes) =< Left ->
            collect(Next#{timeout := Timeout}, [Bytes | Chunks], Budget#{
                left := Left - byte_size(Bytes)
            });
        {ok, Bytes, Next} ->
            Prefix = iolist_to_binary(lists:reverse([binary:part(Bytes, 0, Left) | Chunks])),
            failure(Next, body_limit, Prefix, close_status(close(Next)));
        eof ->
            {ok,
                anthropic_response:from_wire(
                    metadata(Body),
                    iolist_to_binary(lists:reverse(Chunks)),
                    maps:get(max_cache_bytes, Limits)
                )};
        {error, {body_error, #{partial := Partial} = Details}} ->
            Prefix = binary:part(Partial, 0, min(Left, byte_size(Partial))),
            {error,
                {body_error, Details#{
                    partial := iolist_to_binary(lists:reverse([Prefix | Chunks]))
                }}}
    end.

-doc "Close this lease from its owning process; success means cleanup is confirmed.".
-spec close(body()) -> ok | {error, body_error()}.
close(#{owner := Owner} = Body) when Owner =/= self() ->
    failure(Body, invalid_body_owner, <<>>, pending);
close(#{state := State, wire := Wire, final := Final} = Body) ->
    case atomics:get(State, 1) of
        Mark when Mark =:= 1; Mark =:= 4; Mark =:= 5 -> ok;
        2 ->
            failure(Body, cleanup_timeout, <<>>, unconfirmed);
        _ ->
            case
                Final orelse atomics:get(State, 3) =:= 1 orelse
                    (Wire =/= undefined andalso anthropic_http:close_stream(Wire) =:= ok)
            of
                true ->
                    atomics:put(State, 1, 1);
                false ->
                    ok = atomics:put(State, 1, 2),
                    failure(Body, cleanup_timeout, <<>>, unconfirmed)
            end
    end.

-doc "Normalize cleanup independently from the original failure.".
-spec close_status(ok | {error, body_error()}) -> confirmed | unconfirmed.
close_status(ok) -> confirmed;
close_status(_) -> unconfirmed.

-doc "Return a bounded partial outcome without replacing the primary failure.".
-spec failure(body(), reason(), binary(), status()) -> {error, body_error()}.
failure(#{consumed := Count, metadata := Meta}, Reason, Partial, Cleanup) ->
    {error,
        {body_error, #{
            reason => Reason,
            partial => Partial,
            bytes_consumed => Count,
            cleanup => Cleanup,
            metadata => Meta
        }}}.
