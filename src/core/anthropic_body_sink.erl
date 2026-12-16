%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_body_sink).

-include_lib("kernel/include/file.hrl").

-moduledoc "Bounded Body downloads with explicit borrowed resources and atomic file publication.".

-export([write_to_file/3, write_to_sink/2]).
-export([publish_bytes/3]).
-export_type([file_options/0, file_result/0, sink/0, sink_result/0, sink_error/0, error_details/0]).

-type context() :: #{
    attempt := 0,
    max_bytes := pos_integer(),
    deadline_ms := integer(),
    cancelled := fun(() -> boolean())
}.
-type control() :: fun((context()) -> ok | {error, atom()}).
-type sink() :: #{
    ownership := owned | borrowed,
    write := fun((binary(), context()) -> ok | {error, atom()}),
    cancel := control(),
    close => control()
}.
-type file_options() :: #{overwrite => boolean(), total_ms => 1..4294967295}.
-type file_result() :: #{path := file:filename_all(), bytes_written := non_neg_integer()}.
-type sink_result() :: #{bytes_written := non_neg_integer()}.
-type reason() ::
    invalid_options
    | invalid_destination
    | eexist
    | unsupported_atomic_publish
    | {io, file:posix()}
    | {callback, atom()}
    | callback_failed
    | timeout
    | cancelled
    | cleanup_timeout
    | anthropic_body:body_error().
-type error_details() :: #{
    reason := reason(),
    partial := sink_result(),
    cleanup := confirmed | unconfirmed,
    partial_path => file:filename_all()
}.
-type sink_error() :: {sink_error, error_details()}.
-type writer() :: fun((binary()) -> ok | {error, reason()}).
-type bytes_options() :: #{
    overwrite := boolean(),
    before_publish := fun(() -> ok | {error, cancelled | timeout}),
    executable => boolean(),
    preserve_mode => boolean()
}.
-type permissions() :: private | owner_executable | default | 0..8#777.

-doc "Write a Body to a valid temporary sibling and publish the complete result atomically.".
-spec write_to_file(anthropic_body:body(), file:filename_all(), file_options()) ->
    {ok, file_result()} | {error, sink_error()}.
write_to_file(Body, Path, Options) ->
    Total = maps:get(
        total_ms, Options, maps:get(bulk_total_ms, anthropic_body:operation_limits(Body))
    ),
    Overwrite = maps:get(overwrite, Options, false),
    case
        (is_list(Path) orelse is_binary(Path)) andalso Path =/= [] andalso Path =/= <<>> andalso
            is_boolean(Overwrite) andalso is_integer(Total) andalso Total >= 1 andalso
            Total =< 4294967295 andalso maps:keys(Options) -- [overwrite, total_ms] =:= []
    of
        true -> begin_file(Body, Path, Overwrite, erlang:monotonic_time(millisecond) + Total);
        false -> error_result(invalid_options, 0, confirmed)
    end.

-doc "Check ownership and an early no-clobber collision before allocating a sibling file.".
-spec begin_file(anthropic_body:body(), file:filename_all(), boolean(), integer()) ->
    {ok, file_result()} | {error, sink_error()}.
begin_file(Body, Path, Overwrite, Deadline) ->
    case anthropic_body:owned_by_self(Body) of
        false ->
            error_result(invalid_destination, 0, confirmed);
        true ->
            case {Overwrite, file:read_link_info(Path)} of
                {false, {ok, _}} -> error_result(eexist, 0, confirmed);
                _ -> open_temp(Body, Path, Overwrite, Deadline)
            end
    end.

-doc "Reserve the destination filesystem through an exclusive sibling file.".
-spec open_temp(anthropic_body:body(), file:filename_all(), boolean(), integer()) ->
    {ok, file_result()} | {error, sink_error()}.
open_temp(Body, Path, Overwrite, Deadline) ->
    guarded_file(Path, Overwrite, default, fun(Device) ->
        stream(Body, fun(Bytes) -> file_result(file:write(Device, Bytes)) end, Deadline, 0)
    end).

-doc false.
-spec publish_bytes(binary(), file:filename_all(), bytes_options()) ->
    {ok, file_result()} | {error, sink_error()}.
publish_bytes(Bytes, Path, #{overwrite := Overwrite, before_publish := Check} = Options) ->
    case byte_permissions(Path, Options) of
        {ok, Permissions} -> publish_bytes_with_mode(Bytes, Path, Permissions, {Overwrite, Check});
        {error, Reason} -> error_result({io, Reason}, 0, confirmed)
    end.

-doc "Preserve ordinary permissions of a regular target without inheriting special mode bits or following a symlink.".
-spec byte_permissions(file:filename_all(), bytes_options()) ->
    {ok, permissions()} | {error, file:posix()}.
byte_permissions(Path, #{preserve_mode := true}) ->
    case file:read_link_info(Path) of
        {ok, #file_info{type = regular, mode = Mode}} -> {ok, Mode band 8#777};
        {ok, #file_info{type = directory}} -> {error, eisdir};
        {ok, _} -> {error, einval};
        {error, enoent} -> {ok, private};
        {error, _} = Error -> Error
    end;
byte_permissions(_, Options) ->
    Permissions =
        case maps:get(executable, Options, false) of
            true -> owner_executable;
            false -> private
        end,
    {ok, Permissions}.

-doc "Stage bytes with the selected mode, then check cancellation before publishing them.".
-spec publish_bytes_with_mode(
    binary(),
    file:filename_all(),
    permissions(),
    {boolean(), fun(() -> ok | {error, cancelled | timeout})}
) ->
    {ok, file_result()} | {error, sink_error()}.
publish_bytes_with_mode(Bytes, Path, Permissions, {Overwrite, Check}) ->
    guarded_file(Path, Overwrite, Permissions, fun(Device) ->
        Result =
            case file:write(Device, Bytes) of
                ok -> file:sync(Device);
                {error, _} = Error -> Error
            end,
        case Result of
            ok ->
                case Check() of
                    ok -> {ok, #{bytes_written => byte_size(Bytes)}};
                    {error, Reason} -> error_result(Reason, byte_size(Bytes), confirmed)
                end;
            {error, Failure} ->
                error_result({io, Failure}, 0, confirmed)
        end
    end).

-doc "Publish bytes or a complete download from a sibling guarded against owner death.".
-spec guarded_file(
    file:filename_all(),
    boolean(),
    permissions(),
    fun((file:io_device()) -> {ok, sink_result()} | {error, sink_error()})
) ->
    {ok, file_result()} | {error, sink_error()}.
guarded_file(Path, Overwrite, Permissions, Transfer) ->
    Name = [".anthropic-", binary_to_list(binary:encode_hex(crypto:strong_rand_bytes(16)))],
    Temp = filename:join(filename:dirname(Path), iolist_to_binary(Name)),
    Owner = self(),
    InitialMode =
        case is_integer(Permissions) of
            true -> private;
            false -> Permissions
        end,
    {Guard, Monitor} = spawn_monitor(fun() -> guard_file(Owner, Temp, InitialMode) end),
    receive
        {Guard, {ok, Device}} ->
            try Transfer(Device) of
                Result ->
                    Ready = finalize_mode(Result, Temp, Permissions),
                    Published = publish(Ready, file:close(Device), Temp, Path, Overwrite),
                    case await_cleanup(Guard, Monitor, ok) of
                        confirmed -> Published;
                        unconfirmed -> with_temp(finish_sink(Published, unconfirmed), Temp)
                    end
            catch
                Class:Reason:Stack ->
                    _ = file:close(Device),
                    _ = await_cleanup(Guard, Monitor, ok),
                    erlang:raise(Class, Reason, Stack)
            end;
        {Guard, {error, Reason}} ->
            _ = demonitor(Monitor, [flush]),
            error_result({io, Reason}, 0, confirmed);
        {'DOWN', Monitor, process, Guard, _} ->
            with_temp(error_result(cleanup_timeout, 0, unconfirmed), Temp)
    end.

-doc "Open the temporary sibling in a process that survives the reader and owns rollback.".
-spec guard_file(pid(), file:filename_all(), permissions()) -> ok.
guard_file(Owner, Temp, Permissions) ->
    OwnerMonitor = monitor(process, Owner),
    case file:open(Temp, [write, binary, exclusive]) of
        {ok, Device} ->
            file_ready(Owner, OwnerMonitor, Temp, Device, temp_permissions(Temp, Permissions));
        {error, _} = Error ->
            Owner ! {self(), Error},
            ok
    end.

-doc "Restrict private temporary files before the writer can send any bytes.".
-spec temp_permissions(file:filename_all(), private | owner_executable | default) ->
    ok | {error, file:posix()}.
temp_permissions(Temp, private) -> file:change_mode(Temp, 8#600);
temp_permissions(Temp, owner_executable) -> file:change_mode(Temp, 8#700);
temp_permissions(_, default) -> ok.

-doc "Keep the staging file private until complete and fail before rename when chmod fails.".
-spec finalize_mode(
    {ok, sink_result()} | {error, sink_error()}, file:filename_all(), permissions()
) ->
    {ok, sink_result()} | {error, sink_error()}.
finalize_mode({ok, #{bytes_written := Bytes}} = Ready, Temp, Mode) when is_integer(Mode) ->
    case file:change_mode(Temp, Mode) of
        ok -> Ready;
        {error, Reason} -> error_result({io, Reason}, Bytes, confirmed)
    end;
finalize_mode(Result, _, _) ->
    Result.

-doc "Notify the writer and remove the sibling after publication or owner death.".
-spec file_ready(
    pid(), reference(), file:filename_all(), file:io_device(), ok | {error, file:posix()}
) -> ok.
file_ready(Owner, Monitor, Temp, Device, ok) ->
    Owner ! {self(), {ok, Device}},
    Closed =
        receive
            {settle, Owner, ok} -> ok;
            {'DOWN', Monitor, process, Owner, _} -> file:close(Device)
        end,
    case {Closed, file:delete(Temp)} of
        {ok, ok} -> exit({cleanup, confirmed});
        {ok, {error, enoent}} -> exit({cleanup, confirmed});
        _ -> exit({cleanup, unconfirmed})
    end;
file_ready(Owner, _, Temp, Device, {error, _} = Error) ->
    case {file:close(Device), file:delete(Temp)} of
        {ok, ok} ->
            Owner ! {self(), Error},
            ok;
        _ ->
            exit({cleanup, unconfirmed})
    end.

-doc "Keep the original failure, and publish only after file and Body have been fully closed.".
-spec publish(
    {ok, sink_result()} | {error, sink_error()},
    ok | {error, file:posix()},
    file:filename_all(),
    file:filename_all(),
    boolean()
) -> {ok, file_result()} | {error, sink_error()}.
publish({ok, #{bytes_written := Count}}, ok, Temp, Path, Overwrite) ->
    Result =
        case Overwrite of
            true -> file:rename(Temp, Path);
            false -> file:make_link(Temp, Path)
        end,
    case Result of
        ok -> {ok, #{path => Path, bytes_written => Count}};
        {error, eexist} -> error_result(eexist, Count, confirmed);
        {error, enotsup} -> error_result(unsupported_atomic_publish, Count, confirmed);
        {error, Reason} -> error_result({io, Reason}, Count, confirmed)
    end;
publish({ok, #{bytes_written := Count}}, {error, Reason}, _, _, _) ->
    error_result({io, Reason}, Count, unconfirmed);
publish({error, _} = Error, ok, _, _, _) ->
    Error;
publish({error, _} = Error, {error, _}, _, _, _) ->
    finish_sink(Error, unconfirmed).

-doc "Attach an unconfirmed temporary-file cleanup to the original transfer error.".
-spec with_temp({error, sink_error()}, file:filename_all()) -> {error, sink_error()}.
with_temp({error, {sink_error, Error}}, Temp) ->
    {error, {sink_error, Error#{cleanup := unconfirmed, partial_path => Temp}}}.

-doc "Write bytes to the caller-supplied sink without closing a borrowed resource.".
-spec write_to_sink(anthropic_body:body(), sink()) -> {ok, sink_result()} | {error, sink_error()}.
write_to_sink(Body, #{ownership := Ownership, write := Write, cancel := Cancel} = Sink) when
    is_function(Write, 2),
    is_function(Cancel, 1),
    (Ownership =:= owned orelse Ownership =:= borrowed)
->
    case {anthropic_body:owned_by_self(Body), maps:get(close, Sink, undefined)} of
        {true, Close} when Ownership =:= borrowed; is_function(Close, 1) ->
            Deadline =
                erlang:monotonic_time(millisecond) +
                    maps:get(bulk_total_ms, anthropic_body:operation_limits(Body)),
            Ref = anthropic_body:operation_ref(Body),
            Owner = self(),
            {Guard, Monitor} = spawn_monitor(fun() -> guard_sink(Owner, Sink) end),
            Run = fun(Bytes) ->
                call(Ref, Deadline, byte_size(Bytes), fun(Context) ->
                    guarded_write(Guard, fun() -> Write(Bytes, Context) end)
                end)
            end,
            Result = stream(Body, Run, Deadline, 0),
            finish_sink(Result, await_cleanup(Guard, Monitor, element(1, Result)));
        _ ->
            error_result(invalid_options, 0, confirmed)
    end;
write_to_sink(_, _) ->
    error_result(invalid_options, 0, confirmed).

-doc "Pull and write under one bulk deadline; preserve the confirmed written prefix on failure.".
-spec stream(anthropic_body:body(), writer(), integer(), non_neg_integer()) ->
    {ok, sink_result()} | {error, sink_error()}.
stream(Body, Write, Deadline, Count) ->
    case anthropic_body:read_before(Body, default, Deadline) of
        {ok, Bytes, Next} ->
            case Write(Bytes) of
                ok ->
                    stream(Next, Write, Deadline, Count + byte_size(Bytes));
                {error, Reason} ->
                    Cleanup =
                        case anthropic_body:close(Next) of
                            ok -> confirmed;
                            _ -> unconfirmed
                        end,
                    error_result(Reason, Count, Cleanup)
            end;
        eof ->
            {ok, #{bytes_written => Count}};
        {error, {body_error, #{cleanup := Cleanup}} = Error} ->
            Mark =
                case Cleanup of
                    confirmed -> confirmed;
                    _ -> unconfirmed
                end,
            error_result(Error, Count, Mark)
    end.

-doc "Wait for a single settlement or owner death, then release the sink independently.".
-spec guard_sink(pid(), sink()) -> no_return().
guard_sink(Owner, Sink) ->
    Monitor = monitor(process, Owner),
    guard_sink(#{owner => Owner, monitor => Monitor, sink => Sink, writers => #{}}).

-doc "Register each live writer before it can enter user code.".
-spec guarded_write(pid(), fun(() -> ok | {error, atom()})) -> ok | {error, atom()}.
guarded_write(Guard, Fun) ->
    Tag = make_ref(),
    Guard ! {writer, self(), Tag},
    receive
        {Tag, ready} -> Fun()
    end.

-type guard_state() :: #{
    owner := pid(), monitor := reference(), sink := sink(), writers := #{reference() => pid()}
}.

-doc "Track callbacks until completion and stop any remaining effects before releasing resources.".
-spec guard_sink(guard_state()) -> no_return().
guard_sink(#{owner := Owner, monitor := Monitor, writers := Writers} = State) ->
    receive
        {writer, Worker, Tag} ->
            Watch = monitor(process, Worker),
            Worker ! {Tag, ready},
            guard_sink(State#{writers := Writers#{Watch => Worker}});
        {settle, Owner, Value} ->
            settle_sink(State, Value);
        {'DOWN', Monitor, process, Owner, _} ->
            settle_sink(State, error);
        {'DOWN', Watch, process, _, _} ->
            guard_sink(State#{writers := maps:remove(Watch, Writers)})
    end.

-doc "Wait for registered writers to stop, then invoke each applicable release callback once.".
-spec settle_sink(guard_state(), ok | error) -> no_return().
settle_sink(#{sink := Sink, writers := Writers}, Outcome) ->
    maps:foreach(fun(_, Pid) -> exit(Pid, kill) end, Writers),
    maps:foreach(
        fun(Monitor, Pid) ->
            receive
                {'DOWN', Monitor, process, Pid, _} -> ok
            end
        end,
        Writers
    ),
    exit({cleanup, release_sink(Sink, Outcome)}).

-doc "Wait for cleanup acknowledgement carried by the guard's terminal signal.".
-spec await_cleanup(pid(), reference(), ok | error) -> confirmed | unconfirmed.
await_cleanup(Guard, Monitor, Outcome) ->
    Guard ! {settle, self(), Outcome},
    receive
        {'DOWN', Monitor, process, Guard, {cleanup, Mark}} -> Mark;
        {'DOWN', Monitor, process, Guard, _} -> unconfirmed
    after 5000 ->
        _ = demonitor(Monitor, [flush]),
        unconfirmed
    end.

-doc "Cancel an interrupted sink and close only an owned resource.".
-spec release_sink(sink(), ok | error) -> confirmed | unconfirmed.
release_sink(#{ownership := Ownership, cancel := Cancel} = Sink, Outcome) ->
    Started = erlang:monotonic_time(millisecond),
    Cancelled =
        case Outcome of
            ok -> ok;
            error -> call(make_ref(), Started + 2500, 0, Cancel)
        end,
    Closed =
        case Ownership of
            owned -> call(make_ref(), Started + 5000, 0, maps:get(close, Sink));
            borrowed -> ok
        end,
    case {Cancelled, Closed} of
        {ok, ok} -> confirmed;
        _ -> unconfirmed
    end.

-doc "Preserve the primary write result while reporting unconfirmed cleanup.".
-spec finish_sink(Result | {error, sink_error()}, confirmed | unconfirmed) ->
    Result | {error, sink_error()}
when
    Result :: {ok, sink_result() | file_result()}.
finish_sink(Result, confirmed) ->
    Result;
finish_sink({ok, #{bytes_written := Count}}, unconfirmed) ->
    error_result(cleanup_timeout, Count, unconfirmed);
finish_sink({error, {sink_error, Details}}, unconfirmed) ->
    {error, {sink_error, Details#{cleanup := unconfirmed}}}.

-doc "Run an isolated callback within the current budget and suppress exception payloads.".
-spec call(reference(), integer(), non_neg_integer(), control()) -> ok | {error, reason()}.
call(Ref, Deadline, Max, Fun) ->
    Context = #{
        attempt => 0,
        max_bytes => Max,
        deadline_ms => Deadline,
        cancelled => fun() -> erlang:monotonic_time(millisecond) >= Deadline end
    },
    case anthropic_callback:run(Ref, Deadline, fun() -> Fun(Context) end) of
        {ok, ok} -> ok;
        {ok, {error, Reason}} when is_atom(Reason) -> {error, {callback, Reason}};
        {error, timeout} -> {error, timeout};
        {error, cancelled} -> {error, cancelled};
        _ -> {error, callback_failed}
    end.

-doc "Classify local file IO errors without replacing their POSIX reason.".
-spec file_result(ok | {error, file:posix()}) -> ok | {error, reason()}.
file_result(ok) -> ok;
file_result({error, Reason}) -> {error, {io, Reason}}.

-doc "Attach partial confirmed bytes and separate release confirmation to a failure.".
-spec error_result(reason(), non_neg_integer(), confirmed | unconfirmed) -> {error, sink_error()}.
error_result(Reason, Count, Cleanup) ->
    {error,
        {sink_error, #{reason => Reason, partial => #{bytes_written => Count}, cleanup => Cleanup}}}.
