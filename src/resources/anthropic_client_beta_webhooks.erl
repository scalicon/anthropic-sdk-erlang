%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_webhooks).

-moduledoc """
Verify signed Anthropic webhook bytes and decode the event. Verification and
parsing are local operations. The SDK does not listen for incoming webhooks.
""".

-export([parse_unverified/1, unwrap/3, unwrap/4]).
-export_type([unwrap_options/0, webhook_error/0]).

-ifdef(TEST).
-export([unwrap_at/4]).
-endif.

-type event() :: #{binary() => json:decode_value()}.
-type unwrap_options() :: #{key => binary() | string() | undefined}.
-type header_fields() :: [#{name := binary(), value := binary()}].
-type signed_event() :: #{id := binary(), timestamp := binary(), signature := binary()}.
-type webhook_error() ::
    missing_webhook_key
    | {invalid_webhook_payload, invalid_json | invalid_utf8 | invalid_event}
    | {webhook_verification_failed, invalid_headers | invalid_key | timestamp | signature}.

-doc "Decode an event without authenticating it; use only for independently verified payloads.".
-spec parse_unverified(binary()) -> {ok, event()} | {error, webhook_error()}.
parse_unverified(Payload) ->
    case valid_utf8(Payload) of
        true ->
            try json:decode(Payload) of
                Event when is_map(Event) -> {ok, Event};
                _ -> {error, {invalid_webhook_payload, invalid_event}}
            catch
                error:_ -> {error, {invalid_webhook_payload, invalid_json}}
            end;
        false ->
            {error, {invalid_webhook_payload, invalid_utf8}}
    end.

-doc "Verify with the client signing key and return the decoded event.".
-spec unwrap(anthropic_client:client(), binary(), header_fields()) ->
    {ok, event()} | {error, webhook_error()}.
unwrap(Client, Payload, Headers) ->
    unwrap(Client, Payload, Headers, #{}).

-doc """
Verify an HMAC-SHA256 v1 signature over original JSON bytes within a five-minute
window. An explicit binary key is used as raw bytes. An explicit string is
decoded as a textual signing key. An omitted or undefined key uses the
configured signing key. Errors contain no secret values.
""".
-spec unwrap(anthropic_client:client(), binary(), header_fields(), unwrap_options()) ->
    {ok, event()} | {error, webhook_error()}.
unwrap(Client, Payload, Headers, Options) ->
    case key(Client, Options) of
        {ok, Key} ->
            unwrap_at(Payload, Headers, Key, erlang:system_time(millisecond));
        {error, _} = Error ->
            Error
    end.

-doc "Check a signed event at a specified millisecond timestamp before parsing.".
-spec unwrap_at(binary(), header_fields(), binary(), integer()) ->
    {ok, event()} | {error, webhook_error()}.
unwrap_at(Payload, Headers, Key, Now) ->
    case {valid_utf8(Payload), signed_headers(Headers)} of
        {false, _} ->
            {error, {invalid_webhook_payload, invalid_utf8}};
        {true, {ok, Signed}} ->
            verify(Payload, Signed, Key, Now);
        {true, error} ->
            {error, {webhook_verification_failed, invalid_headers}}
    end.

-doc "Resolve explicit bytes or decode the configured signing key without logging either value.".
-spec key(anthropic_client:client(), unwrap_options()) ->
    {ok, binary()} | {error, webhook_error()}.
key(_, #{key := Key} = Options) when is_binary(Key), byte_size(Key) > 0, map_size(Options) =:= 1 ->
    {ok, Key};
key(_, #{key := Key} = Options) when is_list(Key), map_size(Options) =:= 1 ->
    decode_key(Key);
key(Client, #{key := undefined} = Options) when map_size(Options) =:= 1 ->
    key(Client, #{});
key(Client, Options) when is_map(Options), map_size(Options) =:= 0 ->
    case anthropic_client:webhook_key(Client) of
        undefined ->
            {error, missing_webhook_key};
        Text ->
            decode_key(Text)
    end;
key(_, _) ->
    {error, {webhook_verification_failed, invalid_key}}.

-doc "Decode an optional whsec_ prefix and a nonempty ASCII base64 signing key.".
-spec decode_key(string()) -> {ok, binary()} | {error, webhook_error()}.
decode_key(Text) ->
    case lists:all(fun(Char) -> is_integer(Char) andalso Char >= 0 andalso Char < 128 end, Text) of
        true ->
            Encoded =
                case list_to_binary(Text) of
                    <<"whsec_", Value/binary>> -> Value;
                    Value -> Value
                end,
            case anthropic_base64:decode(<<Encoded/binary, "==">>) of
                {ok, Key} when byte_size(Key) > 0 -> {ok, Key};
                _ -> {error, {webhook_verification_failed, invalid_key}}
            end;
        false ->
            {error, {webhook_verification_failed, invalid_key}}
    end.

-doc "Select the last value for each signed header, case-insensitively.".
-spec signed_headers(header_fields()) -> {ok, signed_event()} | error.
signed_headers(Headers) when is_list(Headers) ->
    case
        lists:all(
            fun
                (#{name := Name, value := Value}) -> valid_utf8(Name) andalso valid_utf8(Value);
                (_) -> false
            end,
            Headers
        )
    of
        true ->
            Values = maps:from_list([
                {string:lowercase(Name), Value}
             || #{name := Name, value := Value} <- Headers
            ]),
            case Values of
                #{
                    <<"webhook-id">> := Id,
                    <<"webhook-timestamp">> := Timestamp,
                    <<"webhook-signature">> := Signature
                } when
                    byte_size(Id) > 0, byte_size(Timestamp) > 0, byte_size(Signature) > 0
                ->
                    {ok, #{id => Id, timestamp => Timestamp, signature => Signature}};
                _ ->
                    error
            end;
        false ->
            error
    end;
signed_headers(_) ->
    error.

-doc "Validate the replay window, then compare candidate signature bytes in constant time.".
-spec verify(binary(), signed_event(), binary(), integer()) ->
    {ok, event()} | {error, webhook_error()}.
verify(Payload, #{id := Id, timestamp := Timestamp, signature := Signature}, Key, Now) ->
    case seconds(Timestamp) of
        {ok, Seconds} when abs(Now - Seconds * 1000) =< 300000 ->
            Raw = crypto:mac(hmac, sha256, Key, [
                Id, $., integer_to_binary(floor(Seconds)), $., Payload
            ]),
            case signatures(binary:split(Signature, <<" ">>, [global]), Raw) of
                true -> parse_unverified(Payload);
                false -> {error, {webhook_verification_failed, signature}}
            end;
        _ ->
            {error, {webhook_verification_failed, timestamp}}
    end.

-doc "Try versioned signatures in wire order, failing on a malformed candidate.".
-spec signatures([binary()], binary()) -> boolean().
signatures([], _) ->
    false;
signatures([Candidate | Rest], Expected) ->
    case binary:split(Candidate, <<",">>, [global]) of
        [<<"v1">>, Encoded] ->
            case anthropic_base64:decode(Encoded) of
                {ok, Value} ->
                    (byte_size(Value) =:= byte_size(Expected) andalso
                        crypto:hash_equals(Value, Expected)) orelse
                        signatures(Rest, Expected);
                {error, _} ->
                    false
            end;
        [_, _] ->
            signatures(Rest, Expected);
        _ ->
            false
    end.

-doc "Accept the decimal and scientific timestamp forms used by the pinned verifier.".
-spec seconds(binary()) -> {ok, number()} | error.
seconds(Value) ->
    Number = string:trim(Value),
    try
        {ok, binary_to_integer(Number)}
    catch
        error:badarg -> fractional_seconds(Number)
    end.

-doc "Normalize the optional decimal point before converting to a finite Erlang float.".
-spec fractional_seconds(binary()) -> {ok, float()} | error.
fractional_seconds(Number) ->
    case
        re:run(Number, <<"^([+-]?)([0-9]*)(\\.[0-9]*)?([eE][+-]?[0-9]+)?$">>, [
            {capture, [1, 2, 3, 4], binary}
        ])
    of
        {match, [Sign, Whole, Fraction, Exponent]} when
            Whole =/= <<>> orelse byte_size(Fraction) > 1
        ->
            IntegerPart =
                case Whole of
                    <<>> -> <<"0">>;
                    _ -> Whole
                end,
            DecimalPart =
                case Fraction of
                    <<>> -> <<".0">>;
                    <<".">> -> <<".0">>;
                    _ -> Fraction
                end,
            try
                {ok,
                    binary_to_float(
                        <<Sign/binary, IntegerPart/binary, DecimalPart/binary, Exponent/binary>>
                    )}
            catch
                error:badarg -> error
            end;
        _ ->
            error
    end.

-doc "Check an input binary without performing Unicode replacement.".
-spec valid_utf8(term()) -> boolean().
valid_utf8(Value) when is_binary(Value) ->
    unicode:characters_to_binary(Value) =:= Value;
valid_utf8(_) ->
    false.
