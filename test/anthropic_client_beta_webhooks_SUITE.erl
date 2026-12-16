%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_webhooks_SUITE).

-moduledoc "Verify exact webhook payload bytes, timestamp boundaries and permissive base64.".

-export([
    all/0, signatures_and_window/1, base64_inputs/1, public_key_precedence/1, format_annotations/1
]).

-doc "List the local webhook and encoding cases.".
-spec all() ->
    [signatures_and_window | base64_inputs | public_key_precedence | format_annotations, ...].
all() ->
    [signatures_and_window, base64_inputs, public_key_precedence, format_annotations].

-doc "Keep an explicit date-time format on the webhook schema and preserve native timestamp bytes.".
-spec format_annotations(list()) -> ok.
format_annotations(_) ->
    Id = <<"BetaWebhookEvent">>,
    {ok, #{<<"properties">> := #{<<"created_at">> := #{<<"format">> := <<"date-time">>}}}} =
        anthropic_serialization:transform_schema(Id),
    Event = #{
        <<"id">> => <<"fixture">>,
        <<"created_at">> => <<"2026-12-15T00:00:00Z">>,
        <<"type">> => <<"event">>,
        <<"data">> => #{
            <<"type">> => <<"agent.created">>,
            <<"id">> => <<"agent_fixture">>,
            <<"organization_id">> => <<"org_fixture">>,
            <<"workspace_id">> => <<"workspace_fixture">>
        }
    },
    {ok, Model} = anthropic_model:construct(Id, Event, #{validation => strict}),
    {ok, Event} = anthropic_model:model_dump(Model, #{exclude_unset => true}),
    ok.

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
    lists:foreach(
        fun(Value) ->
            Replaced = [replace_timestamp(Header, Value) || Header <- Headers],
            {ok, _} = anthropic_client_beta_webhooks:unwrap_at(Payload, Replaced, Key, Now)
        end,
        [<<"1e3">>, <<"1000.">>, <<"+1000.25">>, <<" 1.0E3 ">>]
    ),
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

-doc "Replace the timestamp text while keeping the signature over the same integer second.".
-spec replace_timestamp(#{name := binary(), value := binary()}, binary()) ->
    #{name := binary(), value := binary()}.
replace_timestamp(#{name := <<"Webhook-Timestamp">>} = Header, Value) ->
    Header#{value := Value};
replace_timestamp(Header, _) ->
    Header.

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

-doc "Exercise configured, explicit raw and explicit textual keys through the public verifier.".
-spec public_key_precedence(list()) -> ok.
public_key_precedence(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    Key = <<"fixture-only signing key">>,
    OtherKey = <<"different fixture signing key">>,
    {ok, Client} = anthropic_client:new(#{
        api_key => "fixture", webhook_key => "whsec_" ++ base64:encode_to_string(Key)
    }),
    Payload = <<"{\"type\":\"fixture.future_event\",\"data\":{\"message\":\"é\"}}"/utf8>>,
    Event = json:decode(Payload),
    Timestamp = integer_to_binary(erlang:system_time(second)),
    Sign = fun(SigningKey, Bytes) ->
        Id = <<"msg_fixture">>,
        Mac = base64:encode(crypto:mac(hmac, sha256, SigningKey, [Id, $., Timestamp, $., Bytes])),
        [
            #{name => <<"webhook-id">>, value => Id},
            #{name => <<"webhook-timestamp">>, value => Timestamp},
            #{name => <<"webhook-signature">>, value => <<"v1,", Mac/binary>>}
        ]
    end,
    Headers = Sign(Key, Payload),
    OtherHeaders = Sign(OtherKey, Payload),
    try
        {ok, Event} = anthropic_client_beta_webhooks:parse_unverified(Payload),
        {ok, Event} = anthropic_client_beta_webhooks:unwrap(Client, Payload, Headers),
        {ok, Event} = anthropic_client_beta_webhooks:unwrap(Client, Payload, Headers, #{
            key => undefined
        }),
        {ok, Event} = anthropic_client_beta_webhooks:unwrap(Client, Payload, OtherHeaders, #{
            key => OtherKey
        }),
        {ok, Event} = anthropic_client_beta_webhooks:unwrap(Client, Payload, OtherHeaders, #{
            key => "whsec_" ++ base64:encode_to_string(OtherKey)
        }),
        {error, {webhook_verification_failed, signature}} =
            anthropic_client_beta_webhooks:unwrap(Client, Payload, Headers, #{key => OtherKey}),
        {error, {webhook_verification_failed, invalid_key}} =
            anthropic_client_beta_webhooks:unwrap(Client, Payload, Headers, #{key => [233]}),
        Malformed = <<"{">>,
        {error, {invalid_webhook_payload, invalid_json}} =
            anthropic_client_beta_webhooks:unwrap(
                Client, Malformed, Sign(Key, Malformed)
            ),
        ok
    after
        ok = anthropic_client:close(Client)
    end.
