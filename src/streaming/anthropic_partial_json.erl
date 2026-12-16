%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_partial_json).

-moduledoc "Bounded traversal of partial JSON values.".

-export([decode/3]).
-export_type([mode/0, decode_error/0]).

-type value() :: json:decode_value().
-type mode() :: partial | trailing_strings.
-type decode_error() :: invalid_partial_json | snapshot_limit.
-type parsed() :: {value(), binary()}.
-type context() :: #{
    mode := mode(), depth := non_neg_integer(), nodes := atomics:atomics_ref()
}.

-doc "Decode a bounded JSON prefix, optionally including unfinished value strings.".
-spec decode(binary(), mode(), non_neg_integer()) -> {ok, value()} | {error, decode_error()}.
decode(Bytes, _, Limit) when byte_size(Bytes) > Limit ->
    {error, snapshot_limit};
decode(Bytes, Mode, _) ->
    Context = #{mode => Mode, depth => 128, nodes => atomics:new(1, [])},
    try value(space(Bytes), Context) of
        {Value, _} -> {ok, Value}
    catch
        throw:snapshot_limit -> {error, snapshot_limit};
        throw:incomplete -> {error, invalid_partial_json};
        error:_ -> {error, invalid_partial_json}
    end.

-doc "Charge visits to the shared node budget before decoding the next value.".
-spec value(binary(), context()) -> parsed().
value(Bytes, #{nodes := Nodes} = Context) ->
    case atomics:add_get(Nodes, 1, 1) =< 262144 of
        true -> token(Bytes, Context);
        false -> throw(snapshot_limit)
    end.

-doc "Reserve one level of the decode budget for a container.".
-spec descend(context()) -> context().
descend(#{depth := 0}) -> throw(snapshot_limit);
descend(#{depth := Depth} = Context) -> Context#{depth := Depth - 1}.

-doc "Skip leading JSON whitespace.".
-spec space(binary()) -> binary().
space(<<C, Rest/binary>>) when C =:= 32; C =:= 9; C =:= 10; C =:= 13 ->
    space(Rest);
space(B) ->
    B.

-doc "Decode a native JSON token, retaining only the supported partial value modes.".
-spec token(binary(), context()) -> parsed().
token(<<${, B/binary>>, P) ->
    object(space(B), #{}, descend(P), false);
token(<<$[, B/binary>>, P) ->
    array(space(B), [], descend(P), false);
token(<<$", _/binary>> = B, #{mode := trailing_strings}) ->
    try
        string(B)
    catch
        throw:incomplete -> trailing_string(B)
    end;
token(<<$", _/binary>> = B, _) ->
    string(B);
token(<<"true", Rest/binary>>, _) ->
    {true, Rest};
token(<<"false", Rest/binary>>, _) ->
    {false, Rest};
token(<<"null", Rest/binary>>, _) ->
    {null, Rest};
token(<<C, _/binary>> = B, _) when C =:= $-; C >= $0, C =< $9 ->
    number(B);
token(B, _) ->
    case
        lists:any(
            fun(V) ->
                binary:longest_common_prefix([B, V]) =:= byte_size(B)
            end,
            [<<"true">>, <<"false">>, <<"null">>]
        )
    of
        true -> throw(incomplete);
        false -> error(invalid_json)
    end.

-doc "Decode a complete quoted UTF-8 JSON string.".
-spec string(nonempty_binary()) -> {binary(), binary()}.
string(<<$", B/binary>> = All) ->
    Length =
        try
            string_end(B, 1)
        catch
            throw:incomplete ->
                _ = string_prefix(B, 0),
                throw(incomplete)
        end,
    <<Encoded:Length/binary, Rest/binary>> = All,
    Decoded = json:decode(Encoded),
    true = is_binary(Decoded),
    Decoded = unicode:characters_to_binary(Decoded, utf8, utf8),
    {Decoded, Rest}.

-doc "Locate the terminating quote while skipping escaped characters.".
-spec string_end(nonempty_binary(), pos_integer()) -> pos_integer().
string_end(<<>>, _) ->
    throw(incomplete);
string_end(<<$", _/binary>>, N) ->
    N + 1;
string_end(<<$\\, _, Rest/binary>>, N) ->
    string_end(Rest, N + 2);
string_end(<<$\\>>, _) ->
    throw(incomplete);
string_end(<<C, _/binary>>, _) when C < 32 ->
    error(invalid_json);
string_end(<<_, Rest/binary>>, N) ->
    string_end(Rest, N + 1).

-doc "Collect object members, dropping an unfinished key.".
-spec object(binary(), #{binary() => value()}, context(), boolean()) -> parsed().
object(<<$}, Rest/binary>>, Acc, _, false) ->
    {Acc, Rest};
object(<<>>, Acc, _, _) ->
    {Acc, <<>>};
object(<<$", _/binary>> = B, Acc, P, _) ->
    try string(B) of
        {Key, Rest} -> object_value(space(Rest), Key, Acc, P)
    catch
        throw:incomplete -> {Acc, <<>>}
    end;
object(_, _, _, _) ->
    error(invalid_json).

-doc "Add a completed object member to the prefix.".
-spec object_value(binary(), binary(), #{binary() => value()}, context()) -> parsed().
object_value(<<$:, B/binary>>, Key, Acc, P) ->
    try value(space(B), P) of
        {V, Rest} -> object_separator(space(Rest), Acc#{Key => V}, P)
    catch
        throw:incomplete -> {Acc, <<>>}
    end;
object_value(<<>>, _, Acc, _) ->
    {Acc, <<>>};
object_value(_, _, _, _) ->
    error(invalid_json).

-doc "Advance to another member or return the parsed object prefix.".
-spec object_separator(binary(), #{binary() => value()}, context()) -> parsed().
object_separator(<<$,, Rest/binary>>, Acc, P) ->
    object(space(Rest), Acc, P, true);
object_separator(<<$}, Rest/binary>>, Acc, _) ->
    {Acc, Rest};
object_separator(Rest, Acc, _) ->
    {Acc, Rest}.

-doc "Collect array entries while retaining their order.".
-spec array(binary(), [value()], context(), boolean()) -> parsed().
array(<<$], Rest/binary>>, Acc, _, false) ->
    {lists:reverse(Acc), Rest};
array(<<>>, Acc, _, _) ->
    {lists:reverse(Acc), <<>>};
array(B, Acc, P, _) ->
    try value(B, P) of
        {V, Rest} -> array_separator(space(Rest), [V | Acc], P)
    catch
        throw:incomplete -> {lists:reverse(Acc), <<>>}
    end.

-doc "Advance to the next array slot or return the parsed prefix.".
-spec array_separator(binary(), [value()], context()) -> parsed().
array_separator(<<$,, Rest/binary>>, Acc, P) ->
    array(space(Rest), Acc, P, true);
array_separator(<<$], Rest/binary>>, Acc, _) ->
    {lists:reverse(Acc), Rest};
array_separator(Rest, Acc, _) ->
    {lists:reverse(Acc), Rest}.

-doc "Distinguish finite JSON numbers from unfinished fractions and exponents.".
-spec number(nonempty_binary()) -> {integer() | float(), binary()}.
number(B) ->
    {match, [{0, N}]} = re:run(
        B,
        <<"^-?(?:[0-9]+(?:\\.[0-9]*)?(?:[eE][+-]?[0-9]*)?)?">>,
        [{capture, first, index}]
    ),
    <<Token:N/binary, Rest/binary>> = B,
    case
        re:run(Token, <<"^-?(0|[1-9][0-9]*)(\\.[0-9]+)?([eE][+-]?[0-9]+)?$">>, [{capture, none}])
    of
        match ->
            {numeric(Token), Rest};
        nomatch when Rest =:= <<>> ->
            case
                re:run(
                    Token,
                    <<"^(-|(-?(0|[1-9][0-9]*)(\\.[0-9]+)?[eE][+-]?)|(-?(0|[1-9][0-9]*)\\.))$">>,
                    [{capture, none}]
                )
            of
                match -> throw(incomplete);
                nomatch -> error(invalid_json)
            end;
        nomatch ->
            error(invalid_json)
    end.

-doc "Decode an already validated finite number.".
-spec numeric(binary()) -> integer() | float().
numeric(Token) ->
    case binary:match(Token, [<<".">>, <<"e">>, <<"E">>]) of
        nomatch ->
            binary_to_integer(Token);
        _ ->
            json:decode(Token)
    end.

-doc "Finish an unterminated value string at the last complete UTF-8 character or escape.".
-spec trailing_string(binary()) -> {binary(), <<>>}.
trailing_string(<<$", Text/binary>>) ->
    N = string_prefix(Text, 0),
    <<Prefix:N/binary, _/binary>> = Text,
    {json:decode(<<$", Prefix/binary, $">>), <<>>}.

-doc "Count complete string units, leaving a terminal incomplete escape out of the value.".
-spec string_prefix(binary(), non_neg_integer()) -> non_neg_integer().
string_prefix(<<>>, N) ->
    N;
string_prefix(<<$\\, $u, Rest/binary>>, N) ->
    unicode_prefix(Rest, N);
string_prefix(<<$\\, Escape, Rest/binary>>, N) when
    Escape =:= $";
    Escape =:= $\\;
    Escape =:= $/;
    Escape =:= $b;
    Escape =:= $f;
    Escape =:= $n;
    Escape =:= $r;
    Escape =:= $t
->
    string_prefix(Rest, N + 2);
string_prefix(<<$\\>>, N) ->
    N;
string_prefix(<<Char/utf8, Rest/binary>>, N) when Char >= 32, Char =/= $\\ ->
    string_prefix(Rest, N + byte_size(<<Char/utf8>>));
string_prefix(Bytes, N) ->
    case unicode:characters_to_binary(Bytes) of
        {incomplete, <<>>, _} -> N;
        _ -> error(invalid_json)
    end.

-doc "Count a complete Unicode escape, requiring both halves of any surrogate pair.".
-spec unicode_prefix(binary(), non_neg_integer()) -> non_neg_integer().
unicode_prefix(Bytes, N) when byte_size(Bytes) < 4 ->
    _ = hex(Bytes),
    N;
unicode_prefix(<<Hex:4/binary, Rest/binary>>, N) ->
    case hex(Hex) of
        Point when Point >= 16#D800, Point =< 16#DBFF -> low_surrogate(Rest, N);
        Point when Point >= 16#DC00, Point =< 16#DFFF -> error(invalid_json);
        _ -> string_prefix(Rest, N + 6)
    end.

-doc "Count a surrogate pair only once the low surrogate has arrived.".
-spec low_surrogate(binary(), non_neg_integer()) -> non_neg_integer().
low_surrogate(<<$\\, $u, Low:4/binary, Rest/binary>>, N) ->
    case hex(Low) of
        Point when Point >= 16#DC00, Point =< 16#DFFF -> string_prefix(Rest, N + 12);
        _ -> error(invalid_json)
    end;
low_surrogate(<<$\\, $u, Low/binary>>, N) ->
    _ = hex(Low),
    N;
low_surrogate(<<>>, N) ->
    N;
low_surrogate(<<$\\>>, N) ->
    N;
low_surrogate(_, _) ->
    error(invalid_json).

-doc "Decode a possibly empty hexadecimal escape prefix.".
-spec hex(binary()) -> non_neg_integer().
hex(<<>>) ->
    0;
hex(Bytes) ->
    case re:run(Bytes, <<"^[0-9A-Fa-f]+$">>, [{capture, none}]) of
        match -> binary_to_integer(Bytes, 16);
        nomatch -> error(invalid_json)
    end.
