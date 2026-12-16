%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_skill_archive).

-moduledoc false.

-export([read/2]).
-export_type([archive/0, failure/0]).

-type entry() :: #{
    path := [binary(), ...],
    original := binary(),
    size := non_neg_integer(),
    compressed := non_neg_integer(),
    offset := non_neg_integer(),
    checksum := non_neg_integer(),
    codec := 0 | 8,
    kind := directory | file | ignored,
    executable := boolean()
}.
-type archive() :: [
    #{path := [binary(), ...], bytes := binary(), executable := boolean()}
    | #{path := [binary(), ...], kind := directory}
].
-type failure() :: invalid_archive | invalid_archive_path | unsupported_archive | archive_limit.
-type budget() :: #{max_entries := pos_integer(), max_unpacked_bytes := pos_integer()}.
-type tar_entry() :: #{path := [binary(), ...], original := string(), executable := boolean()}.

-doc "Read a bounded ZIP32, TAR or gzip-compressed TAR bundle without filesystem extraction.".
-spec read(binary(), budget()) -> {ok, archive()} | {error, failure()}.
read(<<80, 75, _/binary>> = Bytes, Budget) ->
    read_zip(Bytes, Budget);
read(<<31, 139, _/binary>> = Bytes, #{max_entries := Count, max_unpacked_bytes := Limit} = Budget) ->
    case decode_deflate(Bytes, 31, Limit + Count * 1024 + 10240) of
        {ok, Tar} -> read_tar(Tar, Budget);
        {error, _} = Error -> Error
    end;
read(<<"BZh", _/binary>>, _) ->
    {error, unsupported_archive};
read(<<253, "7zXZ", 0, _/binary>>, _) ->
    {error, unsupported_archive};
read(Bytes, Budget) ->
    read_tar(Bytes, Budget).

-doc "Read one bounded ZIP32 archive without writing to disk or following archived paths.".
-spec read_zip(binary(), budget()) -> {ok, archive()} | {error, failure()}.
read_zip(Bytes, #{max_entries := Max, max_unpacked_bytes := Limit}) ->
    Prefix = max(0, byte_size(Bytes) - 65557),
    Tail = binary:part(Bytes, Prefix, byte_size(Bytes) - Prefix),
    Positions = lists:reverse(binary:matches(Tail, <<80, 75, 5, 6>>)),
    case directory_end(Tail, Positions) of
        {ok, #{count := Count, size := Size, start := Start, offset := Offset}} when
            Count =< Max, Start + Size =:= Prefix + Offset
        ->
            Central = binary:part(Bytes, Start, Size),
            case central_entries(Central, Count, Limit, []) of
                {ok, Entries} -> unpack(Bytes, Entries, Start);
                {error, _} = Error -> Error
            end;
        {ok, #{count := Count}} when Count > Max ->
            {error, archive_limit};
        {ok, _} ->
            {error, invalid_archive};
        {error, _} = Error ->
            Error
    end.

-doc "Find the end record whose declared ZIP comment reaches the actual end of input.".
-spec directory_end(binary(), [{non_neg_integer(), 4}]) ->
    {ok, #{
        count := non_neg_integer(),
        size := non_neg_integer(),
        start := non_neg_integer(),
        offset := non_neg_integer()
    }}
    | {error, invalid_archive | unsupported_archive}.
directory_end(_, []) ->
    {error, invalid_archive};
directory_end(Tail, [{Offset, _} | Rest]) ->
    case binary:part(Tail, Offset, byte_size(Tail) - Offset) of
        <<80, 75, 5, 6, 0:16, 0:16, Count:16/little, Count:16/little, Size:32/little,
            Start:32/little, CommentSize:16/little,
            _:CommentSize/binary>> when
            Count < 65535, Size < 16#ffffffff, Start < 16#ffffffff
        ->
            {ok, #{count => Count, size => Size, start => Start, offset => Offset}};
        <<80, 75, 5, 6, _:128, CommentSize:16/little, _:CommentSize/binary>> ->
            {error, unsupported_archive};
        _ ->
            directory_end(Tail, Rest)
    end.

-doc "Validate every member name and declared uncompressed size before decoding any entry.".
-spec central_entries(binary(), non_neg_integer(), non_neg_integer(), [entry()]) ->
    {ok, [entry()]} | {error, failure()}.
central_entries(<<>>, 0, _, Entries) ->
    {ok, lists:reverse(Entries)};
central_entries(
    <<80, 75, 1, 2, _:8, Host:8, _:16, Flags:16/little, Codec:16/little, _:32, Check:32/little,
        Packed:32/little, Size:32/little, NameLen:16/little, ExtraLen:16/little,
        CommentLen:16/little, 0:16, _:16, Attr:32/little, Offset:32/little, Name:NameLen/binary,
        _:ExtraLen/binary, _:CommentLen/binary, Rest/binary>>,
    Count,
    Limit,
    Entries
) when
    Count > 0,
    (Codec =:= 0 orelse Codec =:= 8),
    Flags band 1 =:= 0,
    Packed < 16#ffffffff,
    Size < 16#ffffffff,
    Offset < 16#ffffffff
->
    case safe_name(Name) of
        {ok, Parts} ->
            Kind = entry_kind(Name, Host, Attr bsr 16),
            case Kind =:= ignored orelse Size =< Limit of
                true ->
                    Entry = #{
                        path => Parts,
                        original => Name,
                        size => Size,
                        compressed => Packed,
                        offset => Offset,
                        checksum => Check,
                        codec => Codec,
                        kind => Kind,
                        executable => (Attr bsr 16) band 8#111 =/= 0
                    },
                    Left =
                        case Kind of
                            ignored -> Limit;
                            _ -> Limit - Size
                        end,
                    central_entries(Rest, Count - 1, Left, [Entry | Entries]);
                false ->
                    {error, archive_limit}
            end;
        {error, _} = Error ->
            Error
    end;
central_entries(_, _, _, _) ->
    {error, invalid_archive}.

-doc "Normalize ZIP separators and reject absolute, parent, NUL and invalid UTF-8 names.".
-spec safe_name(binary()) -> {ok, [binary(), ...]} | {error, invalid_archive_path}.
safe_name(Name) ->
    Normal = binary:replace(Name, <<"\\">>, <<"/">>, [global]),
    Parts = [
        Part
     || Part <- binary:split(Normal, <<"/">>, [global]), Part =/= <<".">>, Part =/= <<>>
    ],
    case {Normal, Parts} of
        {<<"/", _/binary>>, _} ->
            {error, invalid_archive_path};
        {_, []} ->
            {ok, [<<".">>]};
        _ ->
            case
                lists:member(<<"..">>, Parts) orelse
                    binary:match(Normal, [<<0>>, <<":">>]) =/= nomatch orelse
                    not anthropic_file_store:utf8(Normal)
            of
                true -> {error, invalid_archive_path};
                false -> {ok, Parts}
            end
    end.

-doc "Skip Unix symlinks and special files, preserving regular-file executable intent for the staging writer.".
-spec entry_kind(binary(), byte(), non_neg_integer()) -> directory | file | ignored.
entry_kind(Name, Host, Mode) ->
    Type =
        case Host =:= 3 orelse Host =:= 19 of
            true -> Mode band 8#170000;
            false -> 0
        end,
    case Type of
        8#040000 -> directory;
        0 -> name_kind(Name);
        8#100000 -> name_kind(Name);
        _ -> ignored
    end.

-doc "Recognize the ordinary directory marker without inferring a type from unrelated host attributes.".
-spec name_kind(binary()) -> directory | file.
name_kind(<<>>) ->
    directory;
name_kind(Name) ->
    case binary:last(Name) of
        $/ -> directory;
        $\\ -> directory;
        _ -> file
    end.

-doc "Strip a single wrapper directory and reject duplicate regular-file destinations.".
-spec unpack(binary(), [entry()], non_neg_integer()) -> {ok, archive()} | {error, failure()}.
unpack(Bytes, Entries, Limit) ->
    Paths = [
        Path
     || #{path := Path, kind := Kind} <- Entries, Kind =/= ignored, Path =/= [<<".">>]
    ],
    Top = wrapper(Paths),
    Files = [
        E#{path := strip(Top, P)}
     || #{kind := file, path := P} = E <- Entries, P =/= [<<".">>]
    ],
    Names = [P || #{path := P} <- Files],
    case length(Names) =:= length(lists:usort(Names)) andalso not lists:member([], Names) of
        true ->
            Directories = [P || #{path := P, kind := directory} <- Entries, P =/= [<<".">>]],
            add_directories(unpack_entries(Bytes, Files, Limit, []), Directories, Top);
        false ->
            {error, invalid_archive_path}
    end.

-doc "Find an enclosing top directory only when every extractable entry shares it and at least one is nested.".
-spec wrapper([[binary(), ...]]) -> binary() | undefined.
wrapper(Paths) ->
    case lists:usort([Top || [Top | _] <- Paths]) of
        [Top] ->
            case lists:any(fun(Parts) -> length(Parts) > 1 end, Paths) of
                true -> Top;
                false -> undefined
            end;
        _ ->
            undefined
    end.

-doc "Strip the confirmed wrapper from an already validated path.".
-spec strip(binary() | undefined, [binary(), ...]) -> [binary()].
strip(Top, [Top | Parts]) -> Parts;
strip(_, Parts) -> Parts.

-doc "Retain explicit directories, including empty ones, after removing any common wrapper.".
-spec add_directories(
    {ok, archive()} | {error, failure()}, [[binary(), ...]], binary() | undefined
) -> {ok, archive()} | {error, failure()}.
add_directories({ok, Files}, Directories, Top) ->
    Paths = lists:usort([strip(Top, Path) || Path <- Directories]),
    {ok, [#{kind => directory, path => Path} || [_ | _] = Path <- Paths] ++ Files};
add_directories({error, _} = Error, _, _) ->
    Error.

-doc "Decode and verify each selected member, ending on the first invalid header, size or CRC.".
-spec unpack_entries(binary(), [entry()], non_neg_integer(), archive()) ->
    {ok, archive()} | {error, failure()}.
unpack_entries(_, [], _, Acc) ->
    {ok, lists:reverse(Acc)};
unpack_entries(Bytes, [#{path := Path, executable := Exec} = Entry | Rest], Limit, Acc) ->
    case local_data(Bytes, Entry, Limit) of
        {ok, Data} ->
            unpack_entries(Bytes, Rest, Limit, [
                #{path => Path, bytes => Data, executable => Exec} | Acc
            ]);
        {error, _} = Error ->
            Error
    end.

-doc "Validate local boundaries and use central lengths for recorded data-descriptor entries.".
-spec local_data(binary(), entry(), non_neg_integer()) -> {ok, binary()} | {error, failure()}.
local_data(
    Bytes,
    #{
        offset := Offset,
        compressed := Packed,
        original := Name,
        codec := Codec,
        size := Size,
        checksum := Check
    },
    Limit
) when Offset < Limit ->
    Tail = binary:part(Bytes, Offset, Limit - Offset),
    case Tail of
        <<80, 75, 3, 4, _:16, Flags:16/little, Codec:16/little, _:128, NameLen:16/little,
            Extra:16/little, Name:NameLen/binary, _:Extra/binary, Data:Packed/binary,
            _/binary>> when
            Flags band 1 =:= 0
        ->
            case decode(Codec, Data, Size) of
                {ok, Value} when byte_size(Value) =:= Size ->
                    case erlang:crc32(Value) of
                        Check -> {ok, Value};
                        _ -> {error, invalid_archive}
                    end;
                _ ->
                    {error, invalid_archive}
            end;
        _ ->
            {error, invalid_archive}
    end;
local_data(_, _, _) ->
    {error, invalid_archive}.

-doc "Decode stored or raw-deflate payloads without permitting output above the validated size bound.".
-spec decode(0 | 8, binary(), non_neg_integer()) ->
    {ok, binary()} | {error, archive_limit | invalid_archive}.
decode(0, Data, Size) when byte_size(Data) =:= Size -> {ok, Data};
decode(0, _, _) -> {error, invalid_archive};
decode(8, Data, Size) -> decode_deflate(Data, -15, Size).

-doc "Initialize a bounded raw-deflate or gzip decoder and normalize malformed compressed inputs.".
-spec decode_deflate(binary(), -15 | 31, non_neg_integer()) -> {ok, binary()} | {error, failure()}.
decode_deflate(Data, Mode, Size) ->
    Z = zlib:open(),
    try
        ok = zlib:inflateInit(Z, Mode),
        inflate(Z, Data, Size, [])
    catch
        error:data_error -> {error, invalid_archive};
        error:stream_error -> {error, invalid_archive}
    after
        ok = zlib:close(Z)
    end.

-doc "Charge every bounded inflate output before collecting it.".
-spec inflate(zlib:zstream(), binary(), non_neg_integer(), [iolist()]) ->
    {ok, binary()} | {error, failure()}.
inflate(Z, Data, Remaining, Acc) ->
    {State, Output} = zlib:safeInflate(Z, Data),
    Size = iolist_size(Output),
    case {State, Size =< Remaining} of
        {_, false} ->
            {error, archive_limit};
        {finished, true} ->
            case zlib:inflateEnd(Z) of
                ok -> {ok, iolist_to_binary(lists:reverse([Output | Acc]))}
            end;
        {continue, true} when Size > 0 -> inflate(Z, <<>>, Remaining - Size, [Output | Acc]);
        {continue, true} ->
            {error, invalid_archive}
    end.

-doc "Screen TAR header names and lengths before reading any regular-file payload.".
-spec read_tar(binary(), budget()) -> {ok, archive()} | {error, failure()}.
read_tar(Bytes, #{max_entries := Max, max_unpacked_bytes := Limit}) ->
    case erl_tar:table({binary, Bytes}, [verbose]) of
        {ok, Rows} when length(Rows) =< Max ->
            case tar_entries(Rows, Limit, [], []) of
                {ok, Files, Directories} ->
                    Top = wrapper([P || #{path := P} <- Files] ++ Directories),
                    add_directories(read_tar_files(Bytes, Files, Top), Directories, Top);
                {error, _} = Error ->
                    Error
            end;
        {ok, _} ->
            {error, archive_limit};
        {error, _} ->
            {error, invalid_archive}
    end.

-type tar_row() :: {
    string(), atom(), non_neg_integer(), integer(), non_neg_integer(), integer(), integer()
}.

-doc "Validate all TAR names, skip special entries and charge each regular file against the combined limit.".
-spec tar_entries([tar_row()], non_neg_integer(), [tar_entry()], [[binary(), ...]]) ->
    {ok, [tar_entry()], [[binary(), ...]]} | {error, failure()}.
tar_entries([], _, Files, Directories) ->
    {ok, lists:reverse(Files), Directories};
tar_entries([{Name, Type, Size, _, Mode, _, _} | Rest], Left, Files, Directories) ->
    case safe_name(unicode:characters_to_binary(Name)) of
        {ok, [<<".">>]} ->
            tar_entries(Rest, Left, Files, Directories);
        {ok, Path} when Type =:= regular, Size =< Left ->
            Entry = #{path => Path, original => Name, executable => Mode band 8#111 =/= 0},
            tar_entries(Rest, Left - Size, [Entry | Files], Directories);
        {ok, _} when Type =:= regular ->
            {error, archive_limit};
        {ok, Path} when Type =:= directory ->
            tar_entries(Rest, Left, Files, [Path | Directories]);
        {ok, _} ->
            tar_entries(Rest, Left, Files, Directories);
        {error, _} = Error ->
            Error
    end.

-doc "Extract only screened names into memory and retain their confined paths and executable bit.".
-spec read_tar_files(binary(), [tar_entry()], binary() | undefined) ->
    {ok, archive()} | {error, failure()}.
read_tar_files(Bytes, Files, Top) ->
    Paths = [strip(Top, Path) || #{path := Path} <- Files],
    Names = [Name || #{original := Name} <- Files],
    case length(Paths) =:= length(lists:usort(Paths)) andalso not lists:member([], Paths) of
        true ->
            case erl_tar:extract({binary, Bytes}, [memory, {files, Names}]) of
                {ok, Contents} ->
                    Values = maps:from_list(Contents),
                    case lists:all(fun(Name) -> maps:is_key(Name, Values) end, Names) of
                        true ->
                            {ok, [
                                #{path => Path, executable => Mode, bytes => maps:get(Name, Values)}
                             || {Path, #{executable := Mode, original := Name}} <- lists:zip(
                                    Paths, Files
                                )
                            ]};
                        false ->
                            {error, invalid_archive}
                    end;
                {error, _} ->
                    {error, invalid_archive}
            end;
        false ->
            {error, invalid_archive_path}
    end.
