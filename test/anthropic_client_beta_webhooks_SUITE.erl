%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT

-module(anthropic_client_beta_webhooks_SUITE).

-moduledoc "Verify exact webhook payload bytes, timestamp boundaries and permissive base64.".

-export([all/0, signatures_and_window/1, base64_inputs/1]).

-doc "List the local webhook and encoding cases.".
-spec all() -> [signatures_and_window | base64_inputs, ...].
all() ->
    [signatures_and_window, base64_inputs].

-doc "Exercise valid, stale, future, mismatched, malformed and unverifiable signing inputs.".
-spec signatures_and_window(list()) -> ok.
signatures_and_window(_) ->
    Key = <<"fixture-only signing key">>,
    Payload = <<"{\"type\":\"event\",\"data\":{\"message\":\"é\"}}"/utf8>>,
    Now = 1000000,
    Timestamp = <<"1000">>,
    Mac = base64:encode(
        crypto:mac(hmac, sha256, Key, [<<"msg_fixture.">>, Timestamp, $., Payload])
    ),
    Headers = [
        #{name => <<"Webhook-Id">>, value => <<"msg_fixture">>},
        #{name => <<"Webhook-Timestamp">>, value => Timestamp},
        #{name => <<"Webhook-Signature">>, value => <<"v2,ignored v1,", Mac/binary>>}
    ],
    {ok, #{<<"type">> := <<"event">>}} =
        anthropic_client_beta_webhooks:unwrap_at(Payload, Headers, Key, Now),
    {ok, _} = anthropic_client_beta_webhooks:unwrap_at(Payload, Headers, Key, Now + 300000),
    {error, {webhook_verification_failed, timestamp}} =
        anthropic_client_beta_webhooks:unwrap_at(Payload, Headers, Key, Now + 300001),
    {error, {webhook_verification_failed, timestamp}} =
        anthropic_client_beta_webhooks:unwrap_at(Payload, Headers, Key, Now - 300001),
    {error, {webhook_verification_failed, signature}} =
        anthropic_client_beta_webhooks:unwrap_at(<<Payload/binary, " ">>, Headers, Key, Now),
    {error, {webhook_verification_failed, invalid_headers}} =
        anthropic_client_beta_webhooks:unwrap_at(Payload, [], Key, Now),
    {error, {invalid_webhook_payload, invalid_json}} =
        anthropic_client_beta_webhooks:parse_unverified(<<"{">>),
    ok.

-doc "Retain pinned permissive padding behavior without replacement of decoded bytes.".
-spec base64_inputs(list()) -> ok.
base64_inputs(_) ->
    {ok, <<"hi">>} = anthropic_base64:decode(<<"aGk=">>),
    {ok, <<"hi">>} = anthropic_base64:decode(<<"a $G\nk===garbage">>),
    {ok, <<0>>} = anthropic_base64:decode(<<"AA==AAAA">>),
    {ok, <<255>>} = anthropic_base64:decode(<<"/w==">>),
    {ok, <<>>} = anthropic_base64:decode(<<"====">>),
    {error, invalid_base64} = anthropic_base64:decode(<<"aG=k">>),
    {error, invalid_base64} = anthropic_base64:decode(<<"aGk">>),
    {error, invalid_base64} = anthropic_base64:decode(<<"aGk=", 255>>),
    ok.
