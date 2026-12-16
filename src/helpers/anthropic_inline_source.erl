%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_inline_source).

-moduledoc "Materialize explicitly tagged inline base64 sources before request retries.".

-include_lib("kernel/include/file.hrl").

-export([run/4, valid_limits/1, merge_limits/2]).
-export_type([limits/0, failure/0]).

-type budget_key() ::
    max_source_raw_bytes | max_source_base64_bytes | max_total_raw_bytes | max_total_base64_bytes.
-type limits() :: #{budget_key() => 0..4294967295 | undefined}.
-type outcome() :: #{raw := non_neg_integer(), encoded := non_neg_integer()}.
-type path() :: [binary() | non_neg_integer()].
-type reason() ::
    invalid_source
    | unsupported_file_type
    | {io, file:posix()}
    | limit_exceeded
    | timeout
    | cancelled
    | cleanup_timeout.
-type failure() ::
    {body_preparation_error, #{
        path := path(),
        reason := reason(),
        raw_bytes := non_neg_integer(),
        encoded_bytes := non_neg_integer(),
        cleanup := confirmed | unconfirmed,
        budget => budget_key()
    }}.
-type state() :: #{
    path := path(),
    limits := limits(),
    total := outcome(),
    left := non_neg_integer(),
    file_owner := pid()
}.
-type source_state() :: #{
    path := [binary() | non_neg_integer(), ...],
    limits := limits(),
    total := outcome(),
    left := non_neg_integer(),
    file_owner := pid()
}.
-type result() :: {ok, json:decode_value()} | {error, failure()}.
-type device() :: pid() | file:fd().
-type file_status() :: device() | undefined | unconfirmed.

-doc "Check each configured limit without treating an undefined override as zero.".
-spec valid_limits(term()) -> boolean().
valid_limits(Limits) when is_map(Limits) ->
    maps:fold(
        fun(Key, Value, Acc) ->
            Acc andalso is_map_key(Key, defaults()) andalso
                (Value =:= undefined orelse
                    (is_integer(Value) andalso Value >= 0 andalso Value =< 4294967295))
        end,
        true,
        Limits
    );
valid_limits(_) ->
    false.

-doc "Resolve individual defined overrides over lower-layer limits.".
-spec merge_limits(limits(), limits()) -> limits().
merge_limits(Base, Overrides) ->
    maps:merge(Base, maps:filter(fun(_, V) -> V =/= undefined end, Overrides)).

-doc "Supply independent SDK source budgets without changing transport buffer limits.".
-spec defaults() ->
    #{
        max_source_raw_bytes := 6291456,
        max_source_base64_bytes := 8388608,
        max_total_raw_bytes := 6291456,
        max_total_base64_bytes := 8388608
    }.
defaults() ->
    #{
        max_source_raw_bytes => 6291456,
        max_source_base64_bytes => 8388608,
        max_total_raw_bytes => 6291456,
        max_total_base64_bytes => 8388608
    }.

-doc "Run inline source preparation once, with independent file ownership and a bounded cleanup acknowledgement.".
-spec run(reference(), integer() | infinity, term(), limits()) -> result().
run(Ref, Deadline, Body, Limits) ->
    Driver = self(),
    {Owner, Monitor} = spawn_monitor(fun() -> own_file(monitor(process, Driver), undefined) end),
    Result =
        case anthropic_callback:run(Ref, Deadline, fun() -> prepare(Body, Limits, Owner) end) of
            {ok, Value} -> Value;
            {error, callback_failed} -> preparation_error(invalid_source, confirmed);
            {error, Reason} -> preparation_error(Reason, confirmed)
        end,
    finish(Result, Owner, Monitor).

-doc "Await the file owner's cleanup result without losing the primary failure.".
-spec finish(result(), pid(), reference()) -> result().
finish(Result, Owner, Monitor) ->
    Tag = make_ref(),
    Owner ! {finish, self(), Tag},
    Outcome = await_file_owner(Owner, Monitor, {Tag, erlang:monotonic_time(millisecond) + 5000}),
    case {Result, Outcome} of
        {_, confirmed} ->
            Result;
        {{error, {body_preparation_error, Details}}, unconfirmed} ->
            {error, {body_preparation_error, Details#{cleanup := unconfirmed}}};
        {{ok, _}, unconfirmed} ->
            preparation_error(cleanup_timeout, unconfirmed)
    end.

-doc "Require both the cleanup reply and normal worker exit within the same budget.".
-spec await_file_owner(pid(), reference(), {reference(), integer()}) -> confirmed | unconfirmed.
await_file_owner(Owner, Monitor, {Tag, End}) ->
    receive
        {Tag, Status} ->
            receive
                {'DOWN', Monitor, process, Owner, normal} -> Status;
                {'DOWN', Monitor, process, Owner, _} -> unconfirmed
            after max(0, End - erlang:monotonic_time(millisecond)) ->
                abandon_owner(Owner, Monitor)
            end;
        {'DOWN', Monitor, process, Owner, _} ->
            unconfirmed
    after max(0, End - erlang:monotonic_time(millisecond)) ->
        abandon_owner(Owner, Monitor)
    end.

-doc "Request termination when the owner fails to confirm cleanup and report the unresolved outcome.".
-spec abandon_owner(pid(), reference()) -> unconfirmed.
abandon_owner(Owner, Monitor) ->
    exit(Owner, kill),
    _ = demonitor(Monitor, [flush]),
    unconfirmed.

-doc "Hold the file outside the cancellable reader and close it when the operation driver exits.".
-spec own_file(reference(), file_status()) -> ok.
own_file(Driver, Device) ->
    receive
        {open, Reader, Tag, Path} when Device =:= undefined ->
            case file:open(Path, [read, binary]) of
                {ok, Opened} ->
                    Reader ! {Tag, {ok, Opened}},
                    own_file(Driver, Opened);
                {error, _} = Error ->
                    Reader ! {Tag, Error},
                    own_file(Driver, undefined)
            end;
        {close, Reader, Tag} ->
            case close_device(Device) of
                confirmed ->
                    Reader ! {Tag, ok},
                    own_file(Driver, undefined);
                unconfirmed ->
                    Reader ! {Tag, {error, eio}},
                    own_file(Driver, unconfirmed)
            end;
        {finish, DriverPid, Tag} ->
            DriverPid ! {Tag, close_device(Device)},
            ok;
        {'DOWN', Driver, process, _, _} ->
            _ = close_device(Device),
            ok
    end.

-doc "Confirm descriptor close or report that release could not be confirmed.".
-spec close_device(file_status()) -> confirmed | unconfirmed.
close_device(undefined) ->
    confirmed;
close_device(unconfirmed) ->
    unconfirmed;
close_device(Device) ->
    case file:close(Device) of
        ok -> confirmed;
        {error, _} -> unconfirmed
    end.

-doc "Normalize a failure that has no observed source position.".
-spec preparation_error(
    invalid_source | timeout | cancelled | cleanup_timeout, confirmed | unconfirmed
) ->
    {error,
        {body_preparation_error, #{
            path := [],
            reason := invalid_source | timeout | cancelled | cleanup_timeout,
            raw_bytes := 0,
            encoded_bytes := 0,
            cleanup := confirmed | unconfirmed
        }}}.
preparation_error(Reason, Cleanup) ->
    {error,
        {body_preparation_error, #{
            reason => Reason, path => [], raw_bytes => 0, encoded_bytes => 0, cleanup => Cleanup
        }}}.

-doc "Read source tags once inside the caller's monitored preparation operation.".
-spec prepare(term(), limits(), pid()) -> result().
prepare(Body, Limits, Owner) ->
    State = #{
        path => [],
        limits => merge_limits(defaults(), Limits),
        total => #{raw => 0, encoded => 0},
        left => 262144,
        file_owner => Owner
    },
    try walk(Body, 128, State) of
        {Prepared, _} -> {ok, Prepared}
    catch
        throw:{body_preparation_error, _} = Error -> {error, Error}
    end.

-doc "Walk a bounded request tree, interpreting a source only at a base64 data slot.".
-spec walk(term(), non_neg_integer(), state()) -> {json:decode_value(), state()}.
walk(_, Depth, State) when Depth =:= 0; map_get(left, State) =:= 0 ->
    fail(limit_exceeded, State, #{});
walk(Value, Depth, #{left := Left} = State) ->
    Next = State#{left := Left - 1},
    case Value of
        #{<<"type">> := <<"base64">>, <<"data">> := Data} = Obj when is_map(Data) ->
            At = Next#{path := [<<"data">> | maps:get(path, Next)]},
            {Encoded, Used} = source(Data, At),
            walk_map(Obj#{<<"data">> := Encoded}, Depth - 1, Used#{path := maps:get(path, Next)});
        Obj when is_map(Obj) ->
            walk_map(Obj, Depth - 1, Next);
        List when is_list(List) ->
            walk_list(List, Depth - 1, #{index => 0, rev => []}, Next);
        Scalar ->
            {Scalar, Next}
    end.

-doc "Visit already normalized JSON keys without allowing a file or bytes pseudo-object elsewhere.".
-spec walk_map(map(), non_neg_integer(), state()) -> {map(), state()}.
walk_map(Obj, _, State) when
    map_size(Obj) =:= 1, (is_map_key(file, Obj) orelse is_map_key(bytes, Obj))
->
    fail(invalid_source, State, #{});
walk_map(Obj, Depth, #{path := Path} = State) ->
    maps:fold(
        fun(Key, Value, {Acc, Current}) ->
            {Prepared, Used} = walk(Value, Depth, Current#{path := [Key | Path]}),
            {Acc#{Key => Prepared}, Used#{path := Path}}
        end,
        {#{}, State},
        Obj
    ).

-type list_progress() :: #{index := non_neg_integer(), rev := [json:decode_value()]}.

-doc "Preserve list order and report source failures by their original zero-based position.".
-spec walk_list([term()], non_neg_integer(), list_progress(), state()) ->
    {[json:decode_value()], state()}.
walk_list([], _, #{rev := Rev}, State) ->
    {lists:reverse(Rev), State};
walk_list([Value | Rest], Depth, #{index := Index, rev := Rev}, #{path := Path} = State) ->
    {Prepared, Used} = walk(Value, Depth, State#{path := [Index | Path]}),
    walk_list(Rest, Depth, #{index => Index + 1, rev => [Prepared | Rev]}, Used#{path := Path}).

-doc "Encode raw bytes or read an explicitly chosen regular file.".
-spec source(map(), source_state()) -> {binary(), source_state()}.
source(#{bytes := Bytes} = Input, State) when is_binary(Bytes), map_size(Input) =:= 1 ->
    encoded(Bytes, State);
source(#{file := Path} = Input, State) when
    map_size(Input) =:= 1, (is_binary(Path) orelse is_list(Path))
->
    encoded(read_file(Path, State), State);
source(_, State) ->
    fail(invalid_source, State, #{}).

-doc "Confirm the opened file is regular and close the descriptor on every read outcome.".
-spec read_file(file:filename_all(), source_state()) -> binary().
read_file(Path, State) ->
    case file:read_file_info(Path) of
        {ok, #file_info{type = regular}} -> read_regular_file(Path, State);
        {ok, _} -> fail(unsupported_file_type, State, #{});
        {error, Reason} -> fail({io, Reason}, State, #{})
    end.

-doc "Own a descriptor in the monitored worker and confirm its close before returning bytes.".
-spec read_regular_file(file:filename_all(), source_state()) -> binary().
read_regular_file(Path, #{file_owner := Owner} = State) ->
    Tag = make_ref(),
    Owner ! {open, self(), Tag, Path},
    receive
        {Tag, {ok, File}} -> read_open_file(File, State);
        {Tag, {error, Reason}} -> fail({io, Reason}, State, #{})
    end.

-doc "Read the acknowledged descriptor and request its close for either read outcome.".
-spec read_open_file(device(), source_state()) -> binary().
read_open_file(File, #{file_owner := Owner} = State) ->
    Result =
        try
            case file:read_file_info(File) of
                {ok, #file_info{type = regular}} -> chunks(File, #{size => 0, rev => []}, State);
                {ok, _} -> fail(unsupported_file_type, State, #{});
                {error, Reason} -> fail({io, Reason}, State, #{})
            end
        catch
            throw:{body_preparation_error, _} = Failure -> Failure
        end,
    Tag = make_ref(),
    Owner ! {close, self(), Tag},
    receive
        {Tag, Confirmation} -> finish_file(Result, Confirmation, State)
    end.

-doc "Report the original read failure independently of the descriptor close outcome.".
-spec finish_file(binary() | failure(), ok | {error, file:posix()}, state()) -> binary().
finish_file(Bytes, ok, _) when is_binary(Bytes) ->
    Bytes;
finish_file({body_preparation_error, _} = Failure, ok, _) ->
    throw(Failure);
finish_file({body_preparation_error, Details}, {error, _}, _) ->
    throw({body_preparation_error, Details#{cleanup := unconfirmed}});
finish_file(_, {error, _}, State) ->
    fail(cleanup_timeout, State, #{cleanup => unconfirmed}).

-type read_progress() :: #{size := non_neg_integer(), rev := [binary()]}.

-doc "Read no more than the remaining feasible source size plus one byte for overflow detection.".
-spec chunks(pid() | file:fd(), read_progress(), source_state()) -> binary().
chunks(File, #{size := Size, rev := Rev}, State) ->
    case file:read(File, min(65536, raw_remaining(State) - Size + 1)) of
        {ok, Bytes} ->
            Next = Size + byte_size(Bytes),
            _ = charge(Next, State),
            chunks(File, #{size => Next, rev => [Bytes | Rev]}, State);
        eof ->
            iolist_to_binary(lists:reverse(Rev));
        {error, Reason} ->
            fail({io, Reason}, State, #{})
    end.

-doc "Compute a feasible raw size from all four budgets, accounting for base64 padding.".
-spec raw_remaining(state()) -> non_neg_integer().
raw_remaining(#{limits := Limits, total := #{raw := Raw, encoded := Encoded}}) ->
    lists:min([
        maps:get(max_source_raw_bytes, Limits),
        (maps:get(max_source_base64_bytes, Limits) div 4) * 3,
        maps:get(max_total_raw_bytes, Limits) - Raw,
        ((maps:get(max_total_base64_bytes, Limits) - Encoded) div 4) * 3
    ]).

-doc "Check all budgets before allocating the encoded source and retain aggregate usage.".
-spec encoded(binary(), source_state()) -> {binary(), source_state()}.
encoded(Bytes, State) ->
    Used = charge(byte_size(Bytes), State),
    {base64:encode(Bytes), State#{total := Used}}.

-doc "Charge raw size and per-occurrence padded base64 size in deterministic order.".
-spec charge(non_neg_integer(), state()) -> outcome().
charge(Size, #{limits := Limits, total := #{raw := Raw, encoded := Encoded}} = State) ->
    Expanded = 4 * ((Size + 2) div 3),
    Checks = [
        {max_source_raw_bytes, Size},
        {max_source_base64_bytes, Expanded},
        {max_total_raw_bytes, Raw + Size},
        {max_total_base64_bytes, Encoded + Expanded}
    ],
    case [Key || {Key, Used} <- Checks, Used > maps:get(Key, Limits)] of
        [] -> #{raw => Raw + Size, encoded => Encoded + Expanded};
        [Key | _] -> fail(limit_exceeded, State, #{budget => Key})
    end.

-doc "Expose only the structural location and accounted bytes, omitting filesystem paths and input.".
-spec fail(reason(), state(), #{budget => budget_key(), cleanup => unconfirmed}) -> no_return().
fail(Reason, #{path := Path, total := #{raw := Raw, encoded := Encoded}}, Details) ->
    throw(
        {body_preparation_error, Details#{
            path => lists:reverse(Path),
            reason => Reason,
            raw_bytes => Raw,
            encoded_bytes => Encoded,
            cleanup => maps:get(cleanup, Details, confirmed)
        }}
    ).
