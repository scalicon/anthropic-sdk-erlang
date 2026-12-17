# Webhooks

## Webhooks

Use `anthropic_client_beta_webhooks:unwrap(Client, Payload, Headers)` or pass `#{key => Key}` as the fourth argument. Preserve the original HTTP body as a binary. Supply `webhook-id`, `webhook-timestamp` and `webhook-signature` in a list of `#{name := binary(), value := binary()}` entries. Names are case-insensitive and the last value wins.

An explicit nonempty binary key is raw key bytes. A string is a base64 signing secret with an optional `whsec_` prefix. Omission or `undefined` uses the Client's `webhook_key`, which defaults to `ANTHROPIC_WEBHOOK_SIGNING_KEY`. Verification checks HMAC-SHA256 v1 and a five-minute timestamp window before parsing JSON. The helper borrows the Client's configuration and performs no network I/O.

| Result | Meaning |
|---|---|
| `{ok, EventMap}` | The original body was authenticated and decoded as a JSON object. |
| `{error, missing_webhook_key}` | No signing key was configured. |
| `{error, {webhook_verification_failed, Reason}}` | `invalid_headers`, `invalid_key`, `timestamp` or `signature`. |
| `{error, {invalid_webhook_payload, Reason}}` | `invalid_utf8`, `invalid_json` or `invalid_event`. |

In an HTTP handler that already has `Client`, `RawBody` and the three header values, pass them without decoding or re-encoding the body:

```erlang
anthropic_client_beta_webhooks:unwrap(Client, RawBody, [
    #{name => <<"webhook-id">>, value => Id},
    #{name => <<"webhook-timestamp">>, value => Timestamp},
    #{name => <<"webhook-signature">>, value => Signature}
]).
```

Use `anthropic_client_beta_webhooks:parse_unverified/1` only after independently authenticating the payload. It returns the same decoded object or a payload error.

## Verify in an HTTP handler

Pass the request body before your web framework decodes JSON and convert the required header fields to the documented name/value list.

Add `src/webhook_handler_guide.erl` to your application. Its caller owns the Client.

```erlang
-module(webhook_handler_guide).
-export([run/3]).

run(Client, RawBody, Headers) ->
    case anthropic_client_beta_webhooks:unwrap(Client, RawBody, Headers) of
        {ok, Event} -> {ok, maps:get(<<"type">>, Event, undefined), Event};
        {error, _} = Error -> Error
    end.
```

## Related documentation

- [Organization webhooks](https://platform.claude.com/docs/en/manage-claude/organization-webhooks)
- [Erlang documentation index](../README.md)
- [Pinned API mapping](../PYTHON-ERLANG-API-MAPPING.md)
