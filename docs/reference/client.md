# Client configuration and lifecycle

Create and configure a direct Client, share immutable views, and release its supervised context.

## `anthropic_client:new/0`

Equivalent to `new(#{})`. Use this constructor when environment credentials and SDK defaults are sufficient.

## `anthropic_client:new/1`

Erlang specification.

```erlang
-spec new(Opts :: anthropic_client:opts()) -> {ok, anthropic_client:client()} | {error, binary()}.
```

Creates an opaque Client handle for a new supervised context. Start the `anthropic` application first. The constructor validates settings and credentials locally. It opens the first connection on request.

For static credentials, pass either `api_key` or `auth_token`. An omitted or `undefined` credential does not count as explicit. When both are absent, the first nonempty value in `ANTHROPIC_API_KEY`, `ANTHROPIC_AUTH_TOKEN` wins, in that order. An invalid explicit value fails during client construction and prevents fallback. The pinned Python client builds an empty Bearer value for an explicit empty string, while Erlang rejects it during construction.

Both credential sources send Bearer authentication by default. To migrate a deployment that still expects the previous header, pass `auth_mode => legacy_x_api_key` with an API key. To retain the previous wire version, pass `version => "2023-06-01"`.

`ANTHROPIC_CUSTOM_HEADERS` accepts newline-separated `name: value` entries. Names are case-insensitive and the last entry for a name wins. Explicit `default_headers` override environment entries. A layer can remove a header with `omit`. Credential, host and HTTP framing headers are protected. Invalid field names and values fail at construction; folded values and non-ASCII field values are unsupported. Lines without a colon are ignored.

### Options

| Key | Type                            | Default | Description |
|-----|---------------------------------|---------|-------------|
| `api_key` | `string()`, non-empty, visible ASCII | `ANTHROPIC_API_KEY` environment variable | API key. See [API key resolution](#api-key-resolution). |
| `auth_token` | `string()`, non-empty, visible ASCII | `ANTHROPIC_AUTH_TOKEN` fallback | Static Bearer token. |
| `base_url` | `string()` | `ANTHROPIC_BASE_URL` or `"https://api.anthropic.com"` | Explicit URL, then environment, then selected credential origin, then the service default. Use HTTPS for real credentials. |
| `version` | `string()`                      | `"2026-10-21"` | Value of the `anthropic-version` header. |
| `connect_timeout` | `non_neg_integer()`, milliseconds | `5000` | Time allowed to establish a connection. `infinity` is not accepted. |
| `recv_timeout` | `non_neg_integer()`, milliseconds | `60000` | Time allowed to receive a response. `infinity` is not accepted. |
| `max_retries` | `non_neg_integer()` | `2` | Extra SDK attempts. With `0`, there is at most one wire send. See [Retries](errors.md#retries). |
| `anthropic_user_profile_id` | `string()`                      | `""` | User profile ID to attribute the requests to. Use it when acting on behalf of a party other than your organization. `anthropic_client_messages:create/2` and `anthropic_client_messages_batches:create/2` send it as the `anthropic-user-profile-id` header. An empty string sends no header. |
| `anthropic_workspace_id` | `string()`                      | `""` | Workspace ID to select the Workspace for the requests, for example `"wrkspc_..."`. Every request sends it as the `anthropic-workspace-id` header. An empty string sends no header. |
| `cacertfile` | `file:filename()` | `undefined` | Path to a PEM file with the CA certificates the API server is verified against. See [Server certificate verification](#server-certificate-verification). |
| `auth_mode` | `bearer\|legacy_x_api_key` | `bearer` | Selects the authentication header. Legacy mode requires an API key. |
| `credentials` | `anthropic_client:credentials()` | Unset | Token provider. See [credential providers](#credential-providers). |
| `config` | `anthropic_client:credential_config()` | Unset | Explicit provider configuration with optional origin and headers. |
| `profile` | `binary()\|undefined` | Unset | Case-sensitive UTF-8 name in `profiles`. |
| `profiles` | `#{binary() => credential_config()}` | `#{}` | Application-supplied profile registry. |
| `default_headers` | `[#{name := binary(), value := binary() \| omit}]` | `[]` | Ordered header overrides. Overrides compatible environment custom headers. |
| `default_query` | `[#{name := binary(), value := binary() \| omit}]` | `[]` | Ordered default query entries, including repeated values. |
| `timeout` | `#{connect_ms => Milliseconds, receive_ms => Milliseconds, total_ms => Milliseconds \| undefined}` | `#{}` | Phase overrides, with no total deadline by default. See [Timeouts](streaming.md#timeouts). |
| `protocols` | `[http \| http2, ...]` | `[http]` | HTTP/1.1, strict TLS HTTP/2 or dual mode. |
| `transport_limits` | `anthropic_limits:options()` | See [pool options](#pool-options) | Shared connection, admission and idle limits. |
| `body_limits` | `anthropic_body:limits()` | See [Body and upload limits](response-and-body.md#body-and-upload-limits) | Buffer, read, parse and upload limits. |
| `inline_source_limits` | `anthropic_inline_source:limits()` | See [Inline base64 sources](../working-with-files/files-api.md#inline-base64-sources) | Raw and encoded byte limits for explicit inline sources. |
| `transport` | `anthropic_transport_adapter:adapter()` | Built-in Gun transport | See [transport adapter](#transport-adapter). |
| `middleware` | `[anthropic_http:middleware()]` | `[]` | Outermost-first attempt callbacks. See [Middleware and tracing](../observability/tracing.md#middleware-and-tracing). |
| `tracing` | `disabled \| fun((Event) -> ok)` | `disabled` | Redacted operation, attempt and stream events. |
| `strict_response_validation` | `boolean()` | `false` | Applies the selected descriptor to modeled JSON responses. |
| `webhook_key` | `string()\|undefined` | `ANTHROPIC_WEBHOOK_SIGNING_KEY` if set | Signing secret for local [Webhook verification](webhooks.md#webhooks). |

Credentials are checked by the service on the request.

In the typed `timeout` map, `connect_ms`, `receive_ms` and any integer `total_ms` range from 0 through 4,294,967,295 milliseconds. The constructor validates the legacy `connect_timeout` and `recv_timeout` options as non-negative integers without imposing an upper bound.

A visible ASCII string holds only the characters `$!`..`$~`: no spaces, control characters such as `\r\n`, or non-ASCII characters. Binaries are rejected, pass `"sk-ant-..."`, not `<<"sk-ant-...">>`.

### API key resolution

The first match wins:

1. A selected explicit credentials provider or one explicit `api_key` or `auth_token`. Invalid or conflicting explicit sources fail construction.
2. `ANTHROPIC_API_KEY`, then `ANTHROPIC_AUTH_TOKEN`. Empty environment values are treated as absent. A nonempty value must pass validation.

### Server certificate verification

`cacertfile` sets the trusted store for `https` requests. It is `undefined` by default. Gun verifies the TLS peer using the system trust store, and checks the hostname. The SDK supports OTP 27 and later.

Use `cacertfile` for a private CA or a corporate CA. It replaces the system trust store for that Client. TLS peer and hostname checks remain enabled.

No client certificate is ever sent: the SDK sets neither `certfile` nor `cert`, so it does not support mTLS.

The file must contain PEM certificates.

```erlang
{ok, Client} = anthropic_client:new(#{
    cacertfile => "/etc/ssl/certs/corporate-ca.pem"
}).
```

### Return values

| Result | When |
|--------|------|
| `{ok, Client}` | The credentials and options passed validation. `Client` is an opaque handle. |
| `{error, <<"api_key MUST be a non-empty string of visible ASCII characters">>}` | `api_key` is in `Opts` but is not a non-empty visible ASCII string, for example `""`, `<<"sk-ant-...">>`, `1` or `[sk_ant]`. |
| `{error, <<"api_key is not set in Opts or in the ANTHROPIC_API_KEY environment variable">>}` | No explicit credential source or nonempty environment key/token is available. |
| `{error, <<"ANTHROPIC_API_KEY MUST be a string of visible ASCII characters">>}` | `Opts` has no `api_key` and `ANTHROPIC_API_KEY` holds other characters, for example a space. |
| `{error, <<"connect_timeout MUST be a non-negative integer">>}` | `connect_timeout` is, for example, `-1`, `infinity` or `"5000"`. |
| `{error, <<"recv_timeout MUST be a non-negative integer">>}` | `recv_timeout` is, for example, `-1`, `infinity` or `1.5`. |
| `{error, <<"max_retries MUST be a non-negative integer">>}` | `max_retries` is, for example, `-1` or `two`. |

`anthropic_client:new/1` does not raise for a missing or invalid key or option. It returns `{error, Reason}`, where `Reason` is a binary. This table shows representative validation failures. Additional errors cover conflicting sources, invalid headers or version, and an application that has not been started.

### Examples

See [Getting started](../../README.md#getting-started) for a first request and an explicit close on the success path. See [Client lifetime](#client-lifetime-and-extensions) for cleanup on failures. With credentials supplied through the environment, these options override the receive timeout and retry limit:

```erlang
Options = #{recv_timeout => 600000, max_retries => 5}.
```

Select a workspace and a user profile at construction:

```erlang
Options = #{
    anthropic_workspace_id => "wrkspc_...",
    anthropic_user_profile_id => "<user profile id>"
}.
```

### Client lifetime and extensions

Start the application with `application:ensure_all_started(anthropic)`. `anthropic_client:new/1` starts an independent supervised context and returns an opaque handle. The constructor opens no network connection. `copy/2` and `with_options/2` derive immutable views of that same context. Use `new/1` for an independent lifetime or a different transport adapter. The creator may exit while another process continues using a view. Each operation has its own owner.

`is_closed/1` reports whether the shared context has stopped admitting work. `close/1` on any view closes the context, cancels admitted work and waits for cleanup. It returns `{error, cleanup_timeout}` if cleanup cannot be confirmed. Within the request's own callback, `ok` acknowledges the close; the coordinator continues cleanup after the callback returns or is cancelled. Borrowed components stay open. Stream handles have their own close operation.

#### Pool options

The Gun pool reads `transport_limits` at construction. The keys are `max_requests` and `max_connections` (positive integers, both default to 8), `max_idle_connections` (0 through `max_connections`, default the lesser of 8 and `max_connections`), `keepalive_expiry_ms` (non-negative integer or `null`, default `null`), `pool_wait` (boolean, default false) and `max_waiters` (non-negative integer, default 0). A finite keep-alive expiry is in milliseconds. Enabling `pool_wait` requires an explicit `max_waiters`. These limits apply per Client context. On pool saturation a request receives `{error, pool_busy}` unless space is available in its configured wait queue. HTTP/1.1 is the default. Use `protocols => [http2]` for strict TLS HTTP/2 or `[http2,http]` for TLS negotiation with HTTP/1.1 fallback. The two orders of dual mode normalize to the same policy. h2c is out of scope.

#### Credential providers

Pass `credentials => #{fetch := Fetch, ownership => borrowed | owned, close => Close}` as a map shape. Only `fetch` is required. Ownership defaults to `borrowed`, and `Close` is an optional `fun(() -> ok)`. Use a configuration `#{credentials := Provider, base_url => string(), headers => [Header]}` via `config` or as a registry entry in `profiles`. Select exactly one explicit source among `api_key`, `auth_token`, `credentials`, `config` and `profile`.

`credentials` accepts a `fetch` callback that receives `#{base_url := Binary, deadline_ms := Deadline}`, where `Deadline` is an absolute monotonic millisecond integer or `undefined`. Return `{ok, #{token => Binary, expires_at_ms => UnixMilliseconds}}` or `{error, ReasonAtom}`. An unexpired token can be reused inside the shared context for the same provider and network origin. A wire 401 drops the rejected token from that scope. The first attempt can retry with a fresh fetch if the retry budget permits. Callbacks use the same inputs for both fetches, while the pinned Python provider receives `force_refresh=True` for the replacement. Concurrent cache misses for the same provider and origin share one fetch. Each waiting request has its own deadline. Cancelling the leader stops its fetch without publishing a token, and a surviving caller can start a replacement. Set `ownership => owned` and supply `close` when the Client should release the provider. `config` adds optional `base_url` and headers to a provider. `profile` names an entry in the caller-supplied `profiles` map. A copied view inherits this validated registry and can select another profile. Profile and config discovery are explicit. When a view replaces credentials, it discards the old profile's default origin and headers. An explicitly selected origin stays in effect unless the view overrides it.

The optional `webhook_key` string overrides `ANTHROPIC_WEBHOOK_SIGNING_KEY`. Omission or `undefined` uses the environment default. A non-string value returns `{error, <<"Invalid webhook signing key">>}` during construction. This setting is independent of request authentication.

The generic request API can carry an explicit `x-stainless-helper` header. Set it on a Client view to scope it to a workflow, or omit it on an individual request. Automatic tags belong to the resource or helper that creates the tagged value, such as Messages parse or Files upload.

Messages creation emits a structured OTP warning for model IDs marked deprecated by the pinned reference. The warning includes the model ID and its end-of-life date. It does not change the request or response.

#### Transport adapter

The `transport` map requires `start => fun((Attempt) -> {ok, Handle} | {error, atom()})`, `cancel => fun((HandleOrRef) -> ok)` and `await_cleanup => fun((HandleOrRef) -> ok | {error, atom()})`. Optional `ownership` defaults to `borrowed`. Supply `close => fun(() -> ok)` for an owned adapter that needs a context-level release.

The attempt includes `method`, binary `url` and `body`, a list of binary name/value `headers`, `owner`, `ref`, the zero-based `attempt` number and `deadline_ms` (absolute monotonic milliseconds or `undefined`). The terminal `Result` is `{ok, #{status := 100..599, headers := Headers, body := Binary}}` or `{error, Atom}`.

A buffered `transport` adapter provides `start`, `cancel` and `await_cleanup` callbacks. The starter receives the normalized attempt, including a unique `ref` and receiver `owner`. It returns a handle and delivers `{anthropic_transport, Ref, Result}` to that receiver. On a started attempt cancellation passes the handle; during startup it passes the attempt reference. The adapter must support both and confirm release through `await_cleanup`. A failed confirmation is reported as `{error, {callback_failed, transport_cleanup}}`. This adapter does not expose SSE or a lazy response body.

#### Response validation

`strict_response_validation` defaults to `false` and Client copies inherit it unless overridden. Modeled JSON resource operations apply their operation-specific stable or beta descriptor. Generic `anthropic_client:request/2` can supply `response_descriptor`. Successful validation preserves the result shape. A mismatch returns `{error, {response_validation, Reason}}`. Through Page it is wrapped as `{error, {page_error, #{reason := {dispatch, {response_validation, Reason}}}}}`.

Raw preserves bytes. Explicit model parses inherit the flag unless their target overrides it. Lazy bodies and SSE remain streams. Binary downloads and Batches JSONL records are outside this validation, while the initial Batches results lookup is modeled. The Erlang trace callback emits documented events without OpenTelemetry propagation or content capture.

When `mode => with_metadata` a status error includes a `class` atom for the generic status family. The service-specific error subtype remains in the decoded response body. Legacy parsed error tuples retain their original shape.

## Related documentation

- [Authentication](https://platform.claude.com/docs/en/manage-claude/authentication)
- [Erlang documentation index](../README.md)
- [Pinned API mapping](../PYTHON-ERLANG-API-MAPPING.md)
