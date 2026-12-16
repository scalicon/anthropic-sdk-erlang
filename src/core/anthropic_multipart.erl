%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_multipart).

-moduledoc "Ordered multipart framing and bounded producer operations for the existing HTTP transport.".

-include_lib("kernel/include/file.hrl").

-export([prepare/2, content_type/1, send/4, finish/3, replayable/1, close_plan/1]).
-export([with_owner/2, bind_owner/1, start_writer/3, writer_finished/2]).
-export_type([part/0, source/0, plan/0, producer_error/0]).

-type source_context() :: #{
    attempt := non_neg_integer(),
    max_bytes := 0..65536,
    deadline_ms := integer() | infinity,
    cancelled := fun(() -> boolean())
}.
-type control() :: fun((source_context()) -> ok | {error, atom()}).
-type producer() :: #{
    ownership := owned | borrowed,
    replay := never | rewind,
    size => non_neg_integer(),
    read := fun((source_context()) -> {ok, binary()} | eof | {error, atom()}),
    cancel := control(),
    rewind => control(),
    close => control()
}.
-type source() :: #{bytes := binary()} | #{file := file:filename_all()} | #{producer := producer()}.
-type part() :: #{
    name := binary(),
    source := source(),
    filename => binary() | #{relative := binary()},
    content_type => binary(),
    headers => [#{name := binary(), value := binary()}]
}.
-type file_identity() :: #{
    device := integer(), inode := integer(), size := non_neg_integer(), mtime := calendar:datetime()
}.
-type opened_source() :: source() | #{device := pid(), identity := file_identity()}.
-type prepared_part() :: #{head := binary(), source := opened_source()}.
-opaque plan() :: #{
    boundary := binary(),
    parts := [prepared_part(), ...],
    limit := pos_integer(),
    files_closed := atomics:atomics_ref(),
    cleanup_owner => #{pid := pid(), status := atomics:atomics_ref()}
}.
-type phase() :: encode | read | rewind | cancel | close | send.
-type reason() :: atom() | {io, file:posix()} | {request, term()}.
-type producer_error() ::
    {producer_error, #{
        phase := phase(),
        reason := reason(),
        partial := #{bytes_sent := non_neg_integer()},
        cleanup := confirmed | pending | unconfirmed
    }}.
-type attempt() :: #{
    ref := reference(), deadline := integer() | infinity, number := non_neg_integer()
}.
-type writer() :: fun((binary()) -> ok | {error, atom()}).
-type budget() :: #{used := non_neg_integer(), limit := pos_integer()}.
-type active_writer() ::
    none
    | failed
    | #{
        pid := pid(),
        monitor := reference(),
        operation := reference(),
        cleanup => confirmed | unconfirmed
    }.

-doc "Keep acquired upload sources under an independent owner until confirmed release.".
-spec with_owner(plan(), fun((plan()) -> Result)) -> Result.
with_owner(Plan, Run) ->
    Caller = self(),
    Status = atomics:new(1, []),
    Owner = spawn(fun() -> own_sources(monitor(process, Caller), Plan, Status, none) end),
    Owned = Plan#{cleanup_owner => #{pid => Owner, status => Status}},
    try
        Run(Owned)
    after
        _ = confirm_owner(Owner, Status)
    end.

-doc "Remember the admitted Client operation so cleanup callbacks can close their own context safely.".
-spec bind_owner(plan() | undefined) -> ok.
bind_owner(undefined) ->
    ok;
bind_owner(#{cleanup_owner := #{pid := Owner}}) ->
    Owner ! {context, get(anthropic_operation)},
    ok.

-doc "Register a blocked writer with the source owner before allowing producer side effects.".
-spec start_writer(plan(), pid(), reference()) -> ok | {error, cancelled}.
start_writer(#{cleanup_owner := #{pid := Owner}}, Writer, Operation) ->
    Tag = monitor(process, Owner),
    Owner ! {start_writer, self(), Tag, Writer, Operation},
    receive
        {Tag, started} ->
            _ = demonitor(Tag, [flush]),
            ok;
        {Tag, cancelled} ->
            _ = demonitor(Tag, [flush]),
            {error, cancelled};
        {'DOWN', Tag, process, Owner, _} ->
            {error, cancelled}
    end.

-doc "Report the attempt cleanup independently of the writer's terminal exit.".
-spec writer_finished(plan(), {ok, non_neg_integer()} | {error, producer_error()}) -> ok.
writer_finished(#{cleanup_owner := #{pid := Owner}}, Result) ->
    Mark =
        case Result of
            {ok, _} -> confirmed;
            {error, {producer_error, #{cleanup := confirmed}}} -> confirmed;
            _ -> unconfirmed
        end,
    Owner ! {writer_finished, self(), Mark},
    ok.

-doc "Track the active writer and release all acquired resources when the caller exits.".
-spec own_sources(reference(), plan(), atomics:atomics_ref(), active_writer()) -> ok.
own_sources(Caller, Plan, Status, Active) ->
    receive
        {'DOWN', Caller, process, _, _} ->
            settle_sources(Plan, Status, Active, erlang:get(anthropic_operation));
        {context, Context} ->
            _ = put(anthropic_operation, Context),
            own_sources(Caller, Plan, Status, Active);
        {finish, undefined} ->
            settle_sources(Plan, Status, Active, get(anthropic_operation));
        {finish, Context} ->
            settle_sources(Plan, Status, Active, Context);
        {start_writer, Sender, Tag, Writer, Operation} ->
            case stop_writer(Active) of
                confirmed ->
                    Monitor = monitor(process, Writer),
                    Writer ! start_upload,
                    Sender ! {Tag, started},
                    own_sources(Caller, Plan, Status, #{
                        pid => Writer, monitor => Monitor, operation => Operation
                    });
                unconfirmed ->
                    Sender ! {Tag, cancelled},
                    own_sources(Caller, Plan, Status, failed)
            end;
        {writer_finished, Pid, Mark} when is_map(Active), Pid =:= map_get(pid, Active) ->
            own_sources(Caller, Plan, Status, Active#{cleanup => Mark});
        {'DOWN', Watch, process, _, Reason} when
            is_map(Active), Watch =:= map_get(monitor, Active)
        ->
            Next =
                case {Reason, maps:get(cleanup, Active, unconfirmed)} of
                    {normal, confirmed} -> none;
                    _ -> failed
                end,
            own_sources(Caller, Plan, Status, Next)
    end.

-doc "Wait for an interrupted writer and producer cancellation before invoking owned close callbacks.".
-spec stop_writer(active_writer()) -> confirmed | unconfirmed.
stop_writer(none) ->
    confirmed;
stop_writer(failed) ->
    unconfirmed;
stop_writer(#{pid := Pid, monitor := Monitor, operation := Operation} = Active) ->
    Pid ! {anthropic_cancel, Operation},
    receive
        {writer_finished, Pid, Mark} ->
            receive
                {'DOWN', Monitor, process, Pid, normal} -> Mark;
                {'DOWN', Monitor, process, Pid, _} -> unconfirmed
            after 5000 -> unconfirmed
            end;
        {'DOWN', Monitor, process, Pid, normal} ->
            maps:get(cleanup, Active, unconfirmed);
        {'DOWN', Monitor, process, Pid, _} ->
            unconfirmed
    after 5000 ->
        exit(Pid, kill),
        _ = demonitor(Monitor, [flush]),
        unconfirmed
    end.

-doc "Publish source cleanup confirmation before exiting the source owner.".
-spec settle_sources(plan(), atomics:atomics_ref(), active_writer(), term()) -> ok.
settle_sources(Plan, Status, Active, Context) ->
    Stopped = stop_writer(Active),
    _ = put(anthropic_operation, Context),
    Released = release_sources(Plan, make_ref()),
    Mark =
        case {Stopped, Released} of
            {confirmed, confirmed} -> 1;
            _ -> 2
        end,
    atomics:put(Status, 1, Mark).

-doc "Wait for at most one actual release, bounded even when the owner is already down.".
-spec confirm_owner(pid(), atomics:atomics_ref()) -> confirmed | unconfirmed.
confirm_owner(Owner, Status) ->
    Monitor = monitor(process, Owner),
    Owner ! {finish, get(anthropic_operation)},
    receive
        {'DOWN', Monitor, process, Owner, _} ->
            case atomics:get(Status, 1) of
                1 -> confirmed;
                _ -> unconfirmed
            end
    after 10000 ->
        _ = demonitor(Monitor, [flush]),
        unconfirmed
    end.

-doc "Validate descriptors, acquire regular files and generate the boundary without invoking producers.".
-spec prepare(term(), pos_integer()) -> {ok, plan()} | {error, producer_error()}.
prepare(Parts, Limit) when is_list(Parts), Parts =/= [], length(Parts) =< 128 ->
    Boundary = <<"anthropic-", (binary:encode_hex(crypto:strong_rand_bytes(18)))/binary>>,
    case prepare_parts(Parts, Boundary, []) of
        {ok, [_ | _] = Prepared} ->
            case open_files(Prepared, []) of
                {ok, [_ | _] = Opened} ->
                    case known_size(Opened, byte_size(Boundary) + 6) =< Limit of
                        true ->
                            {ok, #{
                                boundary => Boundary,
                                parts => Opened,
                                limit => Limit,
                                files_closed => atomics:new(1, [])
                            }};
                        false ->
                            failure(encode, body_limit, 0, close_files(Opened))
                    end;
                {error, _} = Error ->
                    Error
            end;
        error ->
            failure(encode, invalid_multipart, 0, confirmed)
    end;
prepare(_, _) ->
    failure(encode, invalid_multipart, 0, confirmed).

-doc "Return the generated HTTP media type and boundary.".
-spec content_type(plan()) -> binary().
content_type(#{boundary := Boundary}) -> <<"multipart/form-data; boundary=", Boundary/binary>>.

-doc "Keep each file open for all attempts; release already acquired handles on failure.".
-spec open_files([prepared_part()], [prepared_part()]) ->
    {ok, [prepared_part()]} | {error, producer_error()}.
open_files([], Acc) ->
    {ok, lists:reverse(Acc)};
open_files([#{source := #{file := Path}} = Part | Rest], Acc) ->
    case open_file(Path) of
        {ok, Opened} -> open_files(Rest, [Part#{source := Opened} | Acc]);
        {error, Reason} -> failure(read, Reason, 0, close_files(Acc))
    end;
open_files([Part | Rest], Acc) ->
    open_files(Rest, [Part | Acc]).

-doc "Check file identity before and after opening a regular descriptor.".
-spec open_file(file:filename_all()) ->
    {ok, #{device := pid(), identity := file_identity()}}
    | {error, invalid_file | {io, file:posix()}}.
open_file(Path) ->
    case file:read_link_info(Path) of
        {ok, #file_info{type = regular} = Info} ->
            Identity = file_identity(Info),
            case file:open(Path, [read, binary]) of
                {ok, Device} ->
                    case descriptor_identity(Device) of
                        {ok, Identity} ->
                            {ok, #{device => Device, identity => Identity}};
                        _ ->
                            _ = file:close(Device),
                            {error, invalid_file}
                    end;
                {error, Reason} ->
                    {error, {io, Reason}}
            end;
        _ ->
            {error, invalid_file}
    end.

-doc "Read the identity and version of the opened file, independently of its pathname.".
-spec descriptor_identity(pid()) -> {ok, file_identity()} | {error, invalid_file}.
descriptor_identity(Device) ->
    case file:read_file_info(Device) of
        {ok, #file_info{type = regular} = Info} -> {ok, file_identity(Info)};
        _ -> {error, invalid_file}
    end.

-doc "Keep the device, inode, size and modification timestamp for retry validation.".
-spec file_identity(file:file_info()) -> file_identity().
file_identity(#file_info{major_device = Device, inode = Inode, size = Size, mtime = Modified}) ->
    #{device => Device, inode => Inode, size => Size, mtime => Modified}.

-doc "Release every retained file descriptor once and report any close failure.".
-spec close_files([prepared_part()]) -> confirmed | unconfirmed.
close_files(Parts) ->
    Results = [file:close(Device) || #{source := #{device := Device}} <- Parts],
    case lists:all(fun(Result) -> Result =:= ok end, Results) of
        true -> confirmed;
        false -> unconfirmed
    end.

-doc "Close retained file handles once, including a plan rejected before admission.".
-spec close_plan(plan()) -> confirmed | unconfirmed.
close_plan(#{parts := Parts, files_closed := State}) ->
    case atomics:compare_exchange(State, 1, 0, 1) of
        ok ->
            case close_files(Parts) of
                confirmed ->
                    ok = atomics:put(State, 1, 2),
                    confirmed;
                unconfirmed ->
                    unconfirmed
            end;
        2 ->
            confirmed;
        _ ->
            unconfirmed
    end.

-doc "Return whether all producers can explicitly rewind for a new SDK attempt.".
-spec replayable(plan()) -> boolean().
replayable(#{parts := Parts}) ->
    lists:all(
        fun
            (#{source := #{producer := #{replay := never}}}) -> false;
            (_) -> true
        end,
        Parts
    ).

-doc "Send all multipart chunks under the existing attempt deadline and shared byte budget.".
-spec send(plan(), writer(), reference(), #{
    deadline := integer() | infinity, number := non_neg_integer()
}) ->
    {ok, non_neg_integer()} | {error, producer_error()}.
send(#{parts := Parts, boundary := Boundary, limit := Limit}, Write, Ref, Options) ->
    Attempt = Options#{ref => Ref},
    case send_parts(Parts, Write, Attempt, #{used => 0, limit => Limit}) of
        {ok, Budget} ->
            case emit(<<"--", Boundary/binary, "--\r\n">>, Write, Budget) of
                {ok, #{used := Count}} -> {ok, Count};
                {error, _} = Error -> Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Close owned producer resources once at operation end, preserving any prior error.".
-spec finish(plan(), reference(), {ok, term()} | {error, term()}) -> {ok, term()} | {error, term()}.
finish(Plan, Ref, Result) ->
    Cleanup =
        case Plan of
            #{cleanup_owner := #{pid := Owner, status := Status}} -> confirm_owner(Owner, Status);
            _ -> release_sources(Plan, Ref)
        end,
    case {Cleanup, Result} of
        {confirmed, _} ->
            Result;
        {unconfirmed, {ok, _}} ->
            failure(close, cleanup_timeout, 0, unconfirmed);
        {unconfirmed, {error, {producer_error, Details}}} ->
            {error, {producer_error, Details#{cleanup := unconfirmed}}};
        {unconfirmed, {error, {http_error, Details}}} ->
            {error, {http_error, Details#{upload_cleanup => unconfirmed}}};
        {unconfirmed, {error, Reason}} ->
            failure(close, {request, Reason}, 0, unconfirmed)
    end.

-doc "Close owned producers and retained files, independently of the request owner.".
-spec release_sources(plan(), reference()) -> confirmed | unconfirmed.
release_sources(#{parts := Parts} = Plan, Ref) ->
    Attempt = #{ref => Ref, deadline => erlang:monotonic_time(millisecond) + 5000, number => 0},
    Owned = [Close || #{source := #{producer := #{ownership := owned, close := Close}}} <- Parts],
    Ack = lists:foldl(
        fun(Close, Acc) ->
            Closed = control(Close, Attempt),
            Acc andalso Closed =:= ok
        end,
        true,
        Owned
    ),
    Files = close_plan(Plan),
    case Ack andalso Files =:= confirmed of
        true -> confirmed;
        false -> unconfirmed
    end.

-doc "Validate field metadata and compose each part head in order.".
-spec prepare_parts([term()], binary(), [prepared_part()]) -> {ok, [prepared_part()]} | error.
prepare_parts([], _, Acc) ->
    {ok, lists:reverse(Acc)};
prepare_parts([#{name := Name, source := Source} = Part | Rest], Boundary, Acc) ->
    case part_header(Part, Name, Boundary) of
        {ok, Head} ->
            case valid_source(Source) of
                true -> prepare_parts(Rest, Boundary, [#{head => Head, source => Source} | Acc]);
                false -> error
            end;
        error ->
            error
    end;
prepare_parts(_, _, _) ->
    error.

-doc "Encode header lines after checking control characters, basename and reserved names.".
-spec part_header(part(), binary(), binary()) -> {ok, binary()} | error.
part_header(Part, Name, Boundary) ->
    Filename = maps:get(filename, Part, undefined),
    ContentType = maps:get(content_type, Part, undefined),
    Headers = maps:get(headers, Part, []),
    case
        safe(Name) andalso filename_valid(Filename) andalso optional_safe(ContentType) andalso
            is_list(Headers) andalso lists:all(fun valid_header/1, Headers) andalso
            maps:keys(Part) -- [name, source, filename, content_type, headers] =:= []
    of
        true ->
            Disp = [
                <<"--">>,
                Boundary,
                <<"\r\ncontent-disposition: form-data; name=\"">>,
                quote(Name),
                <<"\"">>
            ],
            File =
                case Filename of
                    undefined -> [];
                    #{relative := Relative} -> [<<"; filename=\"">>, quote(Relative), <<"\"">>];
                    _ -> [<<"; filename=\"">>, quote(Filename), <<"\"">>]
                end,
            Type =
                case ContentType of
                    undefined -> [];
                    _ -> [<<"\r\ncontent-type: ">>, ContentType]
                end,
            Lines = [[<<"\r\n">>, K, <<": ">>, V] || #{name := K, value := V} <- Headers],
            Head = [Disp, File, Type, Lines, <<"\r\n\r\n">>],
            case iolist_size(Head) =< 8192 of
                true -> {ok, iolist_to_binary(Head)};
                false -> error
            end;
        false ->
            error
    end.

-doc "Reject names or advertised content containing controls and overlong metadata.".
-spec safe(term()) -> boolean().
safe(Value) when is_binary(Value), byte_size(Value) > 0, byte_size(Value) =< 8192 ->
    unicode:characters_to_binary(Value) =:= Value andalso
        re:run(Value, <<"[\\x00-\\x1F\\x7F]">>, [{capture, none}]) =:= nomatch;
safe(_) ->
    false.

-doc "Treat a missing optional header value as absent.".
-spec optional_safe(term()) -> boolean().
optional_safe(undefined) -> true;
optional_safe(Value) -> safe(Value).

-doc "Require a basename, or an explicit safe relative multipart filename under a directory.".
-spec filename_valid(term()) -> boolean().
filename_valid(undefined) ->
    true;
filename_valid(#{relative := Value} = Name) when map_size(Name) =:= 1 ->
    safe(Value) andalso
        binary:match(Value, [<<92>>, <<":">>]) =:= nomatch andalso
        case binary:split(Value, <<"/">>, [global]) of
            [_, _ | _] = Segments ->
                lists:all(
                    fun(Segment) ->
                        Segment =/= <<>> andalso Segment =/= <<".">> andalso
                            Segment =/= <<"..">>
                    end,
                    Segments
                );
            _ ->
                false
        end;
filename_valid(Value) ->
    safe(Value) andalso Value =/= <<".">> andalso Value =/= <<"..">> andalso
        binary:match(Value, [<<"/">>, <<"\\">>]) =:= nomatch.

-doc "Allow safe extra headers without allowing callers to override multipart framing.".
-spec valid_header(term()) -> boolean().
valid_header(#{name := Key, value := Value}) when is_binary(Key) ->
    Lower = string:lowercase(Key),
    safe(Value) andalso
        re:run(Key, <<"^[!#$%&'*+.^_`|~0-9A-Za-z-]+$">>, [{capture, none}]) =:= match andalso
        not lists:member(Lower, [
            <<"content-disposition">>,
            <<"content-length">>,
            <<"content-type">>,
            <<"transfer-encoding">>
        ]);
valid_header(_) ->
    false.

-doc "Escape quoted-string delimiters in validated part metadata.".
-spec quote(binary()) -> binary().
quote(Value) ->
    binary:replace(binary:replace(Value, <<"\\">>, <<"\\\\">>, [global]), <<"\"">>, <<"\\\"">>, [
        global
    ]).

-doc "Validate source shape and the acknowledgement callbacks required by its ownership and replay policy.".
-spec valid_source(term()) -> boolean().
valid_source(#{bytes := Bytes} = Source) ->
    is_binary(Bytes) andalso map_size(Source) =:= 1;
valid_source(#{file := Path} = Source) ->
    (is_list(Path) orelse is_binary(Path)) andalso map_size(Source) =:= 1;
valid_source(
    #{
        producer := #{ownership := Owner, replay := Replay, read := Read, cancel := Cancel} =
            Producer
    } = Source
) ->
    map_size(Source) =:= 1 andalso lists:member(Owner, [owned, borrowed]) andalso
        lists:member(Replay, [never, rewind]) andalso is_function(Read, 1) andalso
        is_function(Cancel, 1) andalso
        (Owner =:= borrowed orelse is_function(maps:get(close, Producer, undefined), 1)) andalso
        (Replay =:= never orelse is_function(maps:get(rewind, Producer, undefined), 1)) andalso
        valid_size(maps:get(size, Producer, undefined));
valid_source(_) ->
    false.

-doc "Allow optional size declarations so chunk streaming remains available for unknown lengths.".
-spec valid_size(term()) -> boolean().
valid_size(undefined) -> true;
valid_size(Size) -> is_integer(Size) andalso Size >= 0.

-doc "Calculate a minimum wire length before opening files or invoking producers.".
-spec known_size([prepared_part()], non_neg_integer()) -> non_neg_integer().
known_size(Parts, Final) ->
    lists:foldl(
        fun(#{head := Head, source := Source}, Count) ->
            Payload =
                case Source of
                    #{bytes := Bytes} -> byte_size(Bytes);
                    #{producer := Producer} -> maps:get(size, Producer, 0);
                    #{identity := #{size := Size}} -> Size;
                    _ -> 0
                end,
            Count + byte_size(Head) + Payload + 2
        end,
        Final,
        Parts
    ).

-doc "Frame each part, its bounded data input and the terminating CRLF.".
-spec send_parts([prepared_part()], writer(), attempt(), budget()) ->
    {ok, budget()} | {error, producer_error()}.
send_parts([], _, _, Budget) ->
    {ok, Budget};
send_parts([#{head := Head, source := Source} | Rest], Write, Attempt, Budget) ->
    case emit(Head, Write, Budget) of
        {ok, B1} ->
            case send_source(Source, Write, Attempt, B1) of
                {ok, B2} ->
                    case emit(<<"\r\n">>, Write, B2) of
                        {ok, B3} -> send_parts(Rest, Write, Attempt, B3);
                        {error, _} = Error -> Error
                    end;
                {error, _} = Error ->
                    Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Send from bytes, SDK-owned regular file, or a validated producer.".
-spec send_source(opened_source(), writer(), attempt(), budget()) ->
    {ok, budget()} | {error, producer_error()}.
send_source(#{bytes := Bytes}, Write, _, Budget) ->
    split_bytes(Bytes, Write, Budget);
send_source(#{device := Device, identity := Identity}, Write, Attempt, #{used := Used} = Budget) ->
    case descriptor_identity(Device) of
        {ok, Identity} ->
            case file:position(Device, bof) of
                {ok, 0} -> file_chunks(Device, Write, Attempt, Budget);
                {error, Reason} -> failure(rewind, {io, Reason}, Used, confirmed)
            end;
        _ ->
            failure(rewind, invalid_file, Used, confirmed)
    end;
send_source(#{producer := Producer}, Write, Attempt, #{used := Used} = Budget) ->
    case rewind(Producer, Attempt) of
        ok ->
            case producer_chunks(Producer, Write, Attempt, Budget, 0) of
                {ok, _} = Success ->
                    Success;
                {error, {producer_error, Error}} ->
                    Ack = control(maps:get(cancel, Producer), cleanup_attempt(Attempt)),
                    Cleanup =
                        case Ack of
                            ok -> confirmed;
                            _ -> unconfirmed
                        end,
                    {error, {producer_error, Error#{cleanup := Cleanup}}}
            end;
        {error, Reason} ->
            failure(rewind, Reason, Used, confirmed)
    end.

-doc "Check operation cancellation before each SDK-owned regular-file read.".
-spec file_chunks(file:io_device(), writer(), attempt(), budget()) ->
    {ok, budget()} | {error, producer_error()}.
file_chunks(Fd, Write, #{ref := Ref, deadline := Deadline} = Attempt, #{used := Used} = Budget) ->
    case anthropic_callback:check(Ref, Deadline) of
        ok ->
            case file:read(Fd, 65536) of
                {ok, Chunk} ->
                    case emit(Chunk, Write, Budget) of
                        {ok, Next} -> file_chunks(Fd, Write, Attempt, Next);
                        {error, _} = Error -> Error
                    end;
                eof ->
                    {ok, Budget};
                {error, Reason} ->
                    failure(read, {io, Reason}, Used, confirmed)
            end;
        {error, Reason} ->
            failure(read, Reason, Used, confirmed)
    end.

-doc "Read only one producer chunk per transport demand and validate the declared size.".
-spec producer_chunks(producer(), writer(), attempt(), budget(), non_neg_integer()) ->
    {ok, budget()} | {error, producer_error()}.
producer_chunks(#{read := Read} = Producer, Write, Attempt, #{used := Used} = Budget, Count) ->
    Size = maps:get(size, Producer, undefined),
    case invoke(Read, Attempt, 65536) of
        {ok, {ok, Bytes}} when
            is_binary(Bytes),
            byte_size(Bytes) > 0,
            byte_size(Bytes) =< 65536,
            (Size =:= undefined orelse Count + byte_size(Bytes) =< Size)
        ->
            case emit(Bytes, Write, Budget) of
                {ok, Next} ->
                    producer_chunks(Producer, Write, Attempt, Next, Count + byte_size(Bytes));
                {error, _} = Error ->
                    Error
            end;
        {ok, eof} when Size =:= undefined; Size =:= Count -> {ok, Budget};
        {ok, {error, Reason}} when is_atom(Reason) -> failure(read, Reason, Used, pending);
        {error, Reason} ->
            failure(read, Reason, Used, pending);
        _ ->
            failure(read, invalid_producer_result, Used, pending)
    end.

-doc "Rewind a replayable producer before a new attempt; never rewind on the first.".
-spec rewind(producer(), attempt()) -> ok | {error, atom()}.
rewind(_, #{number := 0}) -> ok;
rewind(#{replay := rewind, rewind := Rewind}, Attempt) -> control(Rewind, Attempt);
rewind(_, _) -> {error, not_replayable}.

-doc "Translate callback confirmation without exposing thrown terms or stack traces.".
-spec control(control(), attempt()) -> ok | {error, atom()}.
control(Fun, Attempt) ->
    case invoke(Fun, Attempt, 0) of
        {ok, ok} -> ok;
        {ok, {error, Reason}} when is_atom(Reason) -> {error, Reason};
        {error, _} = Error -> Error;
        _ -> {error, invalid_producer_result}
    end.

-doc "Invoke a producer callback through the existing monitored cancellation runner.".
-spec invoke(fun((source_context()) -> R), attempt(), 0..65536) -> {ok, R} | {error, atom()}.
invoke(Fun, #{ref := Ref, deadline := Deadline, number := Number}, Max) ->
    End = min(Deadline, erlang:monotonic_time(millisecond) + 60000),
    Context = #{
        attempt => Number,
        max_bytes => Max,
        deadline_ms => End,
        cancelled => fun() -> erlang:monotonic_time(millisecond) >= End end
    },
    anthropic_callback:run(Ref, End, fun() -> Fun(Context) end).

-doc "Give cancellation callbacks the cleanup budget after the original attempt deadline fails.".
-spec cleanup_attempt(attempt()) ->
    #{ref := reference(), deadline := integer(), number := non_neg_integer()}.
cleanup_attempt(Attempt) ->
    Attempt#{ref := make_ref(), deadline := erlang:monotonic_time(millisecond) + 5000}.

-doc "Bound the size of every write of an in-memory entity.".
-spec split_bytes(binary(), writer(), budget()) -> {ok, budget()} | {error, producer_error()}.
split_bytes(<<Chunk:65536/binary, Rest/binary>>, Write, Budget) ->
    case emit(Chunk, Write, Budget) of
        {ok, Next} -> split_bytes(Rest, Write, Next);
        {error, _} = Error -> Error
    end;
split_bytes(Bytes, Write, Budget) ->
    emit(Bytes, Write, Budget).

-doc "Reserve the total encoded byte budget before sending each piece.".
-spec emit(binary(), writer(), budget()) -> {ok, budget()} | {error, producer_error()}.
emit(Bytes, Write, #{used := Used, limit := Limit} = Budget) ->
    New = Used + byte_size(Bytes),
    case New =< Limit of
        true ->
            case Write(Bytes) of
                ok -> {ok, Budget#{used := New}};
                {error, Reason} -> failure(send, Reason, Used, pending)
            end;
        false ->
            failure(send, body_limit, Used, pending)
    end.

-doc "Preserve the producer phase, original reason and confirmed accepted prefix.".
-spec failure(phase(), reason(), non_neg_integer(), confirmed | pending | unconfirmed) ->
    {error, producer_error()}.
failure(Phase, Reason, Count, Cleanup) ->
    {error,
        {producer_error, #{
            phase => Phase,
            reason => Reason,
            partial => #{bytes_sent => Count},
            cleanup => Cleanup
        }}}.
