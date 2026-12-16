%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_base64).

-moduledoc "Decode SDK fields whose reference accepts permissive ASCII base64.".

-export([decode/1]).

-doc """
Ignore ASCII characters outside the base64 alphabet and stop after a complete
padded quartet. An incomplete quartet without sufficient padding is invalid.
Decoded bytes have no implicit text encoding.
""".
-spec decode(binary()) -> {ok, binary()} | {error, invalid_base64}.
decode(Value) when is_binary(Value) ->
    case re:run(Value, <<"[\x80-\xFF]">>, [{capture, none}]) of
        nomatch -> normalize(Value, #{position => 0, pads => 0, bytes => []});
        match -> {error, invalid_base64}
    end;
decode(_) ->
    {error, invalid_base64}.

-type state() :: #{position := 0..3, pads := 0..2, bytes := [byte()]}.

-doc "Keep alphabet bytes and count padding only where it can terminate a quartet.".
-spec normalize(binary(), state()) -> {ok, binary()} | {error, invalid_base64}.
normalize(<<>>, #{position := 0, bytes := Bytes}) ->
    {ok, base64:decode(lists:reverse(Bytes))};
normalize(<<>>, _) ->
    {error, invalid_base64};
normalize(<<$=, _/binary>>, #{position := Position, pads := Pads, bytes := Bytes}) when
    Position >= 2, Position + Pads + 1 =:= 4
->
    {ok, base64:decode(lists:reverse(Bytes, lists:duplicate(4 - Position, $=)))};
normalize(<<$=, Rest/binary>>, #{position := Position, pads := Pads} = State) when Position >= 2 ->
    normalize(Rest, State#{pads := Pads + 1});
normalize(<<Byte, Rest/binary>>, #{position := Position, bytes := Bytes} = State) ->
    case alphabet(Byte) of
        true ->
            normalize(Rest, #{position => (Position + 1) rem 4, pads => 0, bytes => [Byte | Bytes]});
        false ->
            normalize(Rest, State)
    end.

-doc "Recognize the standard base64 alphabet with no URL-safe substitutions.".
-spec alphabet(byte()) -> boolean().
alphabet(Byte) ->
    (Byte >= $A andalso Byte =< $Z) orelse
        (Byte >= $a andalso Byte =< $z) orelse
        (Byte >= $0 andalso Byte =< $9) orelse Byte =:= $+ orelse Byte =:= $/.
