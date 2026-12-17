# API reference

For step-by-step guides, see the [documentation index](README.md). See the [Python to Erlang API mapping](PYTHON-ERLANG-API-MAPPING.md) for the corresponding definitions in the pinned Anthropic Python SDK v2.18.0.

## Contents

- Client: [Construction and options](#anthropic_clientnew1), [credentials and extensions](#client-lifetime-and-extensions), [retries](#retries), [HTTP errors](#http-errors), [concurrency](#concurrent-client-calls).
- Messages: [Create](#anthropic_client_messagescreate2), [streaming](#streaming), [stop reasons](#message-completion), [structured output](#structured-messages-and-snapshots), [beta](#beta-messages-and-message-batches).
- Resources: [Message Batches](#message-batches), [Models](#models), [Files and Skills](#files-and-skills), [User Profiles](#user-profiles), [Organization](#organization), [managed beta resources](#beta-managed-resources).
- Helpers: [Webhooks](#webhooks), [Messages runner](#messages-tool-runner), [Session runner and work leases](#session-tools-and-work-leases), [local MCP adapters](#local-mcp-adapters), [workspace tools](#local-workspace-file-tools), [browser and computer](#browser-and-computer-toolsets), [Bash](#local-bash-session).
- Shared mechanisms: [Model projections](#model-projection-options), [Raw and Body](#generic-raw-and-body-responses), [Page](#generic-page), [Multipart](#multipart-requests), [inline sources](#inline-base64-sources), [limits of this SDK](#limitations).

## `anthropic_client:new/0`

```erlang
-spec new() -> {ok, anthropic_client:client()} | {error, binary()}.
```

Equivalent to `new(#{})`. Start the application once before constructing a Client. Use [Quickstart Setup](first-steps/quickstart.md#setup) for application integration.

## `anthropic_client:new/1`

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
| `max_retries` | `non_neg_integer()` | `2` | Extra SDK attempts. With `0`, there is at most one wire send. See [Retries](#retries). |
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
| `timeout` | `#{connect_ms => Milliseconds, receive_ms => Milliseconds, total_ms => Milliseconds \| undefined}` | `#{}` | Phase overrides, with no total deadline by default. See [Timeouts](#timeouts). |
| `protocols` | `[http \| http2, ...]` | `[http]` | HTTP/1.1, strict TLS HTTP/2 or dual mode. |
| `transport_limits` | `anthropic_limits:options()` | See [pool options](#pool-options) | Shared connection, admission and idle limits. |
| `body_limits` | `anthropic_body:limits()` | See [Body and upload limits](#body-and-upload-limits) | Buffer, read, parse and upload limits. |
| `inline_source_limits` | `anthropic_inline_source:limits()` | See [Inline base64 sources](#inline-base64-sources) | Raw and encoded byte limits for explicit inline sources. |
| `transport` | `anthropic_transport_adapter:adapter()` | Built-in Gun transport | See [transport adapter](#transport-adapter). |
| `middleware` | `[anthropic_http:middleware()]` | `[]` | Outermost-first attempt callbacks. See [Middleware and tracing](#middleware-and-tracing). |
| `tracing` | `disabled \| fun((Event) -> ok)` | `disabled` | Redacted operation, attempt and stream events. |
| `strict_response_validation` | `boolean()` | `false` | Applies the selected descriptor to modeled JSON responses. |
| `webhook_key` | `string()\|undefined` | `ANTHROPIC_WEBHOOK_SIGNING_KEY` if set | Signing secret for local [Webhook verification](#webhooks). |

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

See [Getting started](../README.md#getting-started) for a first request and an explicit close on the success path. See [Client lifetime](#client-lifetime-and-extensions) for cleanup on failures. With credentials supplied through the environment, these options override the receive timeout and retry limit:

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

## `anthropic_client_messages:create/2`

```erlang
-spec create(Client :: anthropic_client:client(), Params :: message_params()) ->
    {ok, #{binary() => json:decode_value()} | anthropic_stream:stream()} | {error, term()}.
```

Creates a message. It sends `POST /v1/messages` with `Params` as the JSON body and returns the generated message. The model receives a list of input messages and generates the next message in the conversation, so the call works for a single question and for a stateless multi-turn conversation.

The Python SDK equivalent is `client.messages.create`, see its [pinned definitions](PYTHON-ERLANG-API-MAPPING.md#messages).

`Client` is the handle returned by `anthropic_client:new/1`. The client supplies credentials, the URL, the API version and the timeouts. `Params` holds only the request body.

```erlang
{ok, Client} = anthropic_client:new(),
{ok, Message} = anthropic_client_messages:create(Client, #{
    model => <<"claude-haiku-4-5-20251001">>,
    max_tokens => 1024,
    messages => [#{role => <<"user">>, content => <<"What is 2+2?">>}]
}).
```

### Params

`Params` is a map with atom keys. Text values are binaries.

| Key | Type | Required | Description |
|-----|------|----------|-------------|
| `model` | `binary()` | yes | The model that completes the prompt, for example `<<"claude-haiku-4-5-20251001">>`. |
| `max_tokens` | `pos_integer()` | yes | Maximum number of tokens to generate. The model may stop before it reaches this number. Each model has its own maximum. |
| `messages` | `[message_param()]` | yes | Input messages, see [Messages](#messages). |
| `system` | `binary()` \| `[map()]` | no | System prompt: context and instructions for the model, such as a goal or a role. A list holds text blocks. The pinned schema supports a mid-conversation system role with separate service placement and model constraints. |
| `stop_sequences` | `[binary()]` | no | Custom strings that make the model stop. When one is generated, `stop_reason` is `<<"stop_sequence">>` and `stop_sequence` holds the match. |
| `stream` | `boolean()` | no | Receive the answer as a stream of server-sent events, see [Streaming](#streaming). With `true` the result is a stream to read the events from. Default `false`. |
| `tools` | `[map()]` | no | Definitions of tools the model may use. Each client tool has `name`, `description` and `input_schema` (a JSON schema). The model answers with `tool_use` blocks. |
| `tool_choice` | `map()` | no | How the model uses the tools: a specific tool, any tool, decide by itself, or no tools. |
| `thinking` | `map()` | no | Extended thinking configuration. When enabled, the response has `thinking` blocks before the answer. See [Extended thinking](#extended-thinking) for adaptive and manual settings. |
| `metadata` | `map()` | no | Metadata about the request, for example `#{user_id => <<"...">>}`. |
| `service_tier` | `binary()` | no | `<<"auto">>` uses priority capacity when it is available. `<<"standard_only">>` uses standard capacity. |
| `speed` | `binary()` \| `null` | no | Inference speed mode: `<<"standard">>` or `<<"fast">>`. |
| `cache_control` | `map()` \| `null` | no | Top-level cache control. Puts a `cache_control` marker on the last cacheable block of the request, for example `#{type => <<"ephemeral">>}`. |
| `container` | `map()` \| `binary()` \| `null` | no | Container identifier to reuse across requests. |
| `diagnostics` | `map()` \| `null` | no | Request diagnostics. With `previous_message_id` the response explains a prompt-cache divergence from that earlier request in `diagnostics`. |
| `inference_geo` | `binary()` \| `null` | no | Geographic region for inference. When it is not set, the default of the workspace is used. |
| `output_config` | `map()` | no | Output configuration, such as the output format. |

Keys that are not listed are sent in the body unchanged. Nested values (`thinking`, `tools`, `metadata`, ...) are maps with atom or binary keys and follow the [Messages API reference](https://platform.claude.com/docs/en/api/messages/create).

#### Messages

Each element of `messages` is `#{role := binary(), content := binary() | [map()]}`.

- Ordinary turns use `<<"user">>` or `<<"assistant">>`. The model works on alternating `user` and `assistant` turns. Consecutive turns with the same role are merged into one.
- `content` is a binary or a list of content blocks, each with a `type`. A binary is shorthand for one block `#{type => <<"text">>, text => Binary}`, so these two messages are equivalent:

```erlang
#{role => <<"user">>, content => <<"Hello, Claude">>}
#{role => <<"user">>, content => [#{type => <<"text">>, text => <<"Hello, Claude">>}]}
```

- When the last message has the `assistant` role, the response continues directly from its content. This constrains the start of the answer.

A conversation with several turns:

```erlang
messages => [
    #{role => <<"user">>, content => <<"Hello there.">>},
    #{role => <<"assistant">>, content => <<"Hi, I'm Claude. How can I help you?">>},
    #{role => <<"user">>, content => <<"Can you explain LLMs in plain English?">>}
]
```

### Request

`create/2` sends:

| Part | Value |
|------|-------|
| URL | `base_url` of the client + `/v1/messages` |
| `content-type` | `application/json` |
| `accept` | `text/event-stream`, only with `stream => true` |
| `authorization` | Bearer followed by the selected API key or auth token. Set `auth_mode => legacy_x_api_key` for the legacy key header. |
| `anthropic-version` | `version` of the client |
| `anthropic-user-profile-id` | `anthropic_user_profile_id` of the client, only when it is not `""` |
| `anthropic-workspace-id` | `anthropic_workspace_id` of the client, only when it is not `""` |
| body | `Params` encoded as JSON |

`connect_timeout` and `recv_timeout` control the connection and response budgets. For an HTTPS origin, `cacertfile` replaces the system trust store, see [Server certificate verification](#server-certificate-verification).

### Return values

| Result | When |
|--------|------|
| `{ok, Message}` | The API answered with a 2xx status. `Message` is the JSON body decoded into a map with binary keys, see [Response](#response). |
| `{ok, Stream}` | Only with `stream => true`: the answer has started. Read it with `anthropic_stream:next/1`, see [Streaming](#streaming). |
| `{error, {invalid_response, Body}}` | The API answered with a 2xx status but the body is empty, is not JSON or is not a JSON object, for example the HTML page of a proxy. `Body` is the raw binary. |
| `{error, {http_error, Error}}` | The API answered with any other status. See [HTTP errors](#http-errors). |
| `{error, Reason}` | The request did not get an answer, for example a refused connection or a timeout. `Reason` is the transport error. |
| `{error, <<"Missed required fields for message API. Please provide model, max_tokens, messages.">>}` | `Params` has no `model`, `max_tokens` or `messages` key. No request is sent. |

`anthropic_client_messages:create/2` returns these results and does not raise for them.

### Response

`Message` is a map with binary keys.

Example of a decoded response:

```erlang
#{<<"id">> => <<"msg_011Cg7Y2g7E7nBAqVAqpNQau">>,
  <<"type">> => <<"message">>,
  <<"role">> => <<"assistant">>,
  <<"model">> => <<"claude-haiku-4-5-20251001">>,
  <<"content">> => [#{<<"type">> => <<"text">>, <<"text">> => <<"2 + 2 = 4">>}],
  <<"stop_reason">> => <<"end_turn">>,
  <<"stop_sequence">> => null,
  <<"stop_details">> => null,
  <<"container">> => null,
  <<"diagnostics">> => null,
  <<"usage">> => #{<<"input_tokens">> => 13,
                   <<"output_tokens">> => 13,
                   <<"cache_creation_input_tokens">> => 0,
                   <<"cache_read_input_tokens">> => 0,
                   <<"cache_creation">> => #{<<"ephemeral_5m_input_tokens">> => 0,
                                             <<"ephemeral_1h_input_tokens">> => 0},
                   <<"service_tier">> => <<"standard">>,
                   <<"inference_geo">> => <<"not_available">>,
                   <<"speed">> => <<"standard">>}}
```

Collect text blocks in content order. The list can be empty, including when the model only requests a tool:

```erlang
Texts = [Text || #{<<"type">> := <<"text">>, <<"text">> := Text} <- maps:get(<<"content">>, Message)].
```

### Message completion

Inspect `maps:get(<<"stop_reason">>, Message)` on a buffered Message or on the Message returned by `anthropic_message_stream:get_final_message/1`. HTTP 200, a successful SDK return and SSE `message_stop` each describe a different layer of completion.

| Stop reason | What to do |
|---|---|
| `<<"end_turn">>` | The model ended its turn normally. Check the content your application needs. |
| `<<"max_tokens">>` | The generation budget was exhausted. Treat the result as potentially truncated. |
| `<<"tool_use">>` | Process the requested client tool calls and submit their results to continue. |
| `<<"stop_sequence">>` | A configured stop sequence ended generation. Inspect `stop_sequence` when it matters. |
| Other values | Handle service-specific reasons such as `pause_turn` and preserve unrecognized values. |

### Redirects

Redirects are never followed, for streamed requests too. A `301`, `302`, `303`, `307` or `308` answer is returned as `{error, {http_error, #{status => 307, ...}}}` and nothing is sent to its `Location`, so the credential header and the request body cannot reach another host, or be sent over plain `http://`. If your `base_url` sits behind a redirect, set it to the final URL.

### Retries

`create/2` and `stream/2` retry a request up to `max_retries` more times, with rules based on the [pinned Python retry policy](https://github.com/anthropics/anthropic-sdk-python/blob/c7000d81a2ebb2c449b4b46d4aa70718e1ee5df5/src/anthropic/_base_client.py#L1014):

  * retried: a failed or timed out connection, and an answer with status `408`, `409`, `429` or `5xx`. The header `x-should-retry: true` or `false` overrides the status;
  * a wire `401` from the first attempt using provider credentials invalidates the rejected cached token. The SDK can fetch a fresh token and send one retry within the same `max_retries` and total deadline. Static credentials do not trigger a refresh;
  * unexpected response content (`invalid_response`, `invalid_content_type`) does not trigger retry;
  * the wait is `retry-after-ms`, or `retry-after` in seconds or as an HTTP date, when the answer has a positive one; otherwise `0.5 * 2^Retry` seconds, at most 8, lowered by up to 25% at random.

Streams are retried only while they are being opened. Once `{ok, Stream}` has been returned, an error of the stream is handed to the caller and the request is never sent again.

Gun's built-in retry setting is zero. For a valid request with `max_retries => 0`, the SDK sends at most one HTTP request. Validation, deadline expiry and middleware short-circuiting can stop it before sending.

### Buffered generic requests

`anthropic_client:request/2` accepts a map with `method` and a binary `path`. `get/2`, `delete/2`, `post/2`, `put/2` and `patch/2` set the method and take the same options. Use `body => #{json => Value}` for JSON or `body => #{bytes => Bytes}` for raw request bytes. `copy_request/2` returns an independent descriptor with the supplied fields replaced.

Query entries are maps with a binary `name` and a binary `value` or `omit`. The URL query is the lowest layer, followed by client `default_query` and the request query. Each layer replaces all preceding values for the keys it mentions. Unmentioned values retain their order. Repeated new entries retain their order, and `omit` removes values for its key up to that point. Headers use the same replacement rule with case-insensitive names.

The default `mode => parsed` returns `{ok, Value}`. With `mode => with_metadata`, success is `{ok, #{value => Value, metadata => #{status => Code, headers => Headers}}}`; `request_id` is present when observed. Repeated response header entries are retained. For raw and lazy results, see [generic representations](#generic-raw-and-body-responses).

Buffered requests accept a typed `timeout` map with `connect_ms`, `receive_ms`, and `total_ms`, all integer milliseconds. An omitted setting inherits its lower layer. Use `total_ms => undefined` to clear an inherited deadline, or `total_ms => 0` to fail before sending. A total deadline covers SDK attempts and backoff. The existing streaming consumption timeout remains a separate read contract.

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

#### Middleware and tracing

A middleware callback has the form `fun(Request, Next) -> Result end`. `Request` uses [generic request fields](#generic-raw-and-body-responses) plus `retries_taken`, and a callback can pass an updated request to `Next`. A callback returns `{error, Reason}` or `{ok, #{status := Status, headers := Headers, body := Body}}`. The body can be a binary, a live `{stream, Stream}` or an owned `{body, BodyHandle}`, as appropriate for the operation.

The `middleware` option is an outermost-first list of two-argument callbacks for buffered requests and SSE opening. The request view includes a zero-based `retries_taken` count. A successful wire SSE opening passes an owned reader in `body => {stream, Stream}`. A short-circuit can supply finite SSE bytes with `content-type: text/event-stream`. Each attempt receives a fresh continuation. Calling it twice returns a middleware callback error on the second call. Rewritten requests are validated before credentials or transport. The continuation applies rewritten timeout phases and can shorten the operation's total deadline within the SDK retry limit. A short-circuit produces an attempt trace with `wire => false`. `tracing` defaults to `disabled` and emits operation and attempt events without authentication values, body or URL. For parsed SSE pulls the same optional hook emits `stream_start` on the first pull, `stream_item` for each delivered event, and one `stream_stop` with outcome `read`, `failed` or `closed`. An explicit close before the first pull emits only the terminal event. Raw pulls do not emit start or item events. Stream hooks use a separate bounded callback after handoff.

The Erlang tracing option accepts `disabled` or a unary event callback. Environment pollers report `work_received`, `work_ack`, `work_processing`, `work_stop` and `work_end` under a single `request_id` per item. Events contain the work and environment IDs and, when available, an outcome. A poller ends the correlation at the next item or on close. Application code is responsible for its own trace context.

#### Response validation

`strict_response_validation` defaults to `false` and Client copies inherit it unless overridden. Modeled JSON resource operations apply their operation-specific stable or beta descriptor. Generic `anthropic_client:request/2` can supply `response_descriptor`. Successful validation preserves the result shape. A mismatch returns `{error, {response_validation, Reason}}`. Through Page it is wrapped as `{error, {page_error, #{reason := {dispatch, {response_validation, Reason}}}}}`.

Raw preserves bytes. Explicit model parses inherit the flag unless their target overrides it. Lazy bodies and SSE remain streams. Binary downloads and Batches JSONL records are outside this validation, while the initial Batches results lookup is modeled. The Erlang trace callback emits documented events without OpenTelemetry propagation or content capture.

When `mode => with_metadata` a status error includes a `class` atom for the generic status family. The service-specific error subtype remains in the decoded response body. Legacy parsed error tuples retain their original shape.

### HTTP errors

`Error` is a map:

| Key | Type | Description |
|-----|------|-------------|
| `status` | `integer()` | HTTP status code, for example `400`, `401`, `429`, `529`. |
| `request_id` | `string()` \| `undefined` | Value of the `request-id` response header. Quote it when you report a problem to Anthropic. |
| `headers` | `[{string(), string()}]` | All response headers, names in lowercase. |
| `body` | `json:decode_value()` \| `binary()` | The response body decoded from JSON. A body that is not JSON is returned as a binary. |

For an error returned by the API, `body` looks like this:

```erlang
{error, {http_error, #{
    status => 401,
    request_id => "req_011CgDb556GVvArpMegdsJ5N",
    body => #{<<"type">> => <<"error">>,
              <<"error">> => #{<<"type">> => <<"authentication_error">>,
                               <<"message">> => <<"invalid x-api-key">>},
              <<"request_id">> => <<"req_011CgDb556GVvArpMegdsJ5N">>}}}}
```

### Error families

Check errors at the API boundary that produced them. Constructor errors are `{error, Binary}`. Generic and resource options can fail locally with `{error, {invalid_option, Field}}`, while strict input or response validation reports the relevant validation error. An HTTP status failure carries the response, and a transport failure can happen without one. The [typed stream](#reading-a-stream), [Body](#lazy-body) and [Page](#generic-page) sections describe their own envelopes and partial results. Keep the primary reason and any separate cleanup status when logging or reporting a failure.

## Streaming

Without streaming, `anthropic_client_messages:create/2` returns only when the whole message has been generated, which can take a long time for a long answer. With streaming, the API sends the message in small parts while it is being written, as [server-sent events](https://platform.claude.com/docs/en/api/messages-streaming). Your code gets the first words almost at once and can show them to the user straight away.

There are two ways to stream a message, the same two as in the [Python SDK](PYTHON-ERLANG-API-MAPPING.md#messages):

| Erlang | Python | You get |
|--------|--------|---------|
| `anthropic_client_messages:create(Client, Params#{stream => true})` | `client.messages.create(stream=True)` | An `anthropic_stream:stream()`. It hands out the raw events of the API one by one and keeps nothing. |
| `anthropic_client_messages:stream(Client, Params)` | `client.messages.stream()` | An `anthropic_message_stream:stream()`. It hands out the same events, adds easier events on top of them (for example, the text added so far), and builds the complete message while you read. |

Which one to use:

- Use **`stream/2`** in most cases. It gives you the final message, its text, and tool calls with their input already decoded, without any work on your side.
- Use **`create/2` with `stream => true`** when you only need to pass the raw events on, for example to forward them to a browser, and don't need the final message.

### Step by step: print an answer while it is written

Open [messages_stream.erl](https://github.com/scalicon/anthropic-sdk-erlang/blob/main/examples/messages_stream.erl) for the complete example. From the project root, export `ANTHROPIC_API_KEY` and start `rebar3 shell`, then run:

```erlang
{ok, _} = application:ensure_all_started(anthropic).
c("examples/messages_stream.erl").
messages_stream:run().
```

`run/0` reads typed text and completed blocks, prints the accumulated Message from the same stream, then closes the stream and Client. `run_text/0` prints only text, and `run_final/0` returns the final Message.

### Rules for every stream

- **One process.** The parts of the answer are delivered to the mailbox of the process that opened the stream. Call `next/1` and `close/1` from that same process. To read a stream in another process, open it in that process, see [Reading in another process](#reading-in-another-process).
- **Read on demand.** The next part of the answer is read from the connection only when you call `next/1`. A slow reader does not fill its mailbox.
- **Timeouts.** The receive timeout bounds opening the answer and waiting for each part. An optional total request deadline also covers opening, retries and backoff through handoff. After handoff each read has its own timeout. See [Timeouts](#timeouts).
- **Close after use.** EOF normally releases the network lease. For typed streams, the owner still holds the terminal cache until `close/1` or owner exit. Close after collecting the final result, or close early to cancel and confirm release. Handle `{error, cleanup_timeout}` if cleanup cannot be confirmed. Close the Client separately.
- **One pass through events.** Each `next/1` returns the continuation. An older cursor keeps its own immutable snapshot and cannot replay events. Final accessors can reuse the cached terminal outcome on the original typed handle while it remains open.
- **Exceptions of your function.** If the function you pass to `text_stream/3` raises, the stream is closed and the exception reaches you as it was raised. You don't need to call `close/1` then.

### Events

An event is one part of the answer. `anthropic_stream:next/1` returns it as a map with binary keys, decoded from the JSON the API sent. Its `type` says what the event carries.

Every answer has the same order of events:

1. `message_start`: the message begins. It holds the message with an empty `content`.
2. For each content block of the message (a text, a tool call, a thinking block, ...):
   1. `content_block_start`: the block begins. `index` is its position in `content`, starting from `0`.
   2. Any number of `content_block_delta`: a piece of the block.
   3. `content_block_stop`: the block is complete.
3. `message_delta`: the final details of the message, such as `stop_reason` and `usage`.
4. `message_stop`: the message is complete. After it, `next/1` returns `eos`.

For example, the question "What is 2+2?" gives these events, one per call to `next/1`:

```erlang
#{<<"type">> => <<"message_start">>,
  <<"message">> => #{<<"id">> => <<"msg_011Cg7Y2g7E7nBAqVAqpNQau">>,
                     <<"type">> => <<"message">>,
                     <<"role">> => <<"assistant">>,
                     <<"model">> => <<"claude-haiku-4-5-20251001">>,
                     <<"content">> => [],
                     <<"stop_reason">> => null,
                     <<"stop_sequence">> => null,
                     <<"usage">> => #{<<"input_tokens">> => 13, <<"output_tokens">> => 1}}}

#{<<"type">> => <<"content_block_start">>,
  <<"index">> => 0,
  <<"content_block">> => #{<<"type">> => <<"text">>, <<"text">> => <<>>}}

#{<<"type">> => <<"content_block_delta">>,
  <<"index">> => 0,
  <<"delta">> => #{<<"type">> => <<"text_delta">>, <<"text">> => <<"2 + 2">>}}

#{<<"type">> => <<"content_block_delta">>,
  <<"index">> => 0,
  <<"delta">> => #{<<"type">> => <<"text_delta">>, <<"text">> => <<" = 4">>}}

#{<<"type">> => <<"content_block_stop">>, <<"index">> => 0}

#{<<"type">> => <<"message_delta">>,
  <<"delta">> => #{<<"stop_reason">> => <<"end_turn">>, <<"stop_sequence">> => null},
  <<"usage">> => #{<<"output_tokens">> => 13}}

#{<<"type">> => <<"message_stop">>}
```

The kind of piece a `content_block_delta` carries is the `type` of its `delta`:

| `delta` type | Block type | Carries |
|--------------|------------|---------|
| `text_delta` | `text` | `text`: a piece of the text. |
| `input_json_delta` | `tool_use` | `partial_json`: a piece of the JSON input of a tool call. The pieces only form valid JSON once the block is complete. |
| `thinking_delta` | `thinking` | `thinking`: a piece of the thinking of the model. |
| `signature_delta` | `thinking` | `signature`: the signature of the thinking block, sent once, before `content_block_stop`. |
| `citations_delta` | `text` | `citation`: a citation of the text block. |

Two kinds of events are handled for you:

- `ping` events keep the connection alive and are never returned.
- An `error` event ends the stream with `{error, {api_error, Body}}`, see [Reading a stream](#reading-a-stream).

Events of a type that this version of the SDK does not know yet are returned as they are, so new features of the API reach your code without an SDK update. All events and their fields are described in the [streaming reference](https://platform.claude.com/docs/en/api/messages-streaming).

### The message while it is written

`anthropic_client_messages:stream/2` sends the same request as `create/2` with `stream => true`. While you read the events, it also builds the message from them, so at the end you have the same message a request without streaming returns. It is the equivalent of `client.messages.stream` in the Python SDK.

`anthropic_message_stream:next/1` returns two kinds of events:

- **Raw events**, the same maps with binary keys that `anthropic_stream:next/1` returns, see [Events](#events).
- **Derived events**, maps with atom keys, built by the SDK to save you work. The `text` event, for example, carries the new piece of text and also all the text of its block so far.

Since one kind has atom keys and the other binary keys, a pattern such as `#{type := text}` can only match a derived event, and `#{<<"type">> := ...}` only a raw one.

For the answer "2 + 2 = 4" from [Events](#events), `next/1` returns:

```erlang
#{<<"type">> => <<"message_start">>, ...}                                  %% raw
#{<<"type">> => <<"content_block_start">>, <<"index">> => 0, ...}          %% raw
#{<<"type">> => <<"content_block_delta">>, <<"index">> => 0, ...}          %% raw
#{type => text, index => 0, text => <<"2 + 2">>, snapshot => <<"2 + 2">>}  %% derived
#{<<"type">> => <<"content_block_delta">>, <<"index">> => 0, ...}          %% raw
#{type => text, index => 0, text => <<" = 4">>, snapshot => <<"2 + 2 = 4">>}
#{type => content_block_stop, index => 0,
  content_block => #{<<"type">> => <<"text">>, <<"text">> => <<"2 + 2 = 4">>}}
#{<<"type">> => <<"message_delta">>, ...}                                  %% raw
#{type => message_stop, message => Message}                                %% derived
```

Each `content_block_delta` is followed by its derived event. The raw `content_block_stop` and `message_stop` are **replaced** by derived events of the same name that carry the complete block and the complete message, as in the Python SDK, so each stop arrives only once.

| Derived event | When | Carries |
|---------------|------|---------|
| `#{type => text, index, text, snapshot}` | After a `text_delta`. | `text`: the new piece. `snapshot`: all the text of the block so far. |
| `#{type => thinking, index, thinking, snapshot}` | After a `thinking_delta`. | `thinking`: the new piece. `snapshot`: all the thinking of the block so far. |
| `#{type => input_json, index, partial_json, snapshot}` | After an `input_json_delta`. | `partial_json`: the new piece of JSON. `snapshot`: all the JSON of the tool call so far, as a binary. The Python SDK gives a partially parsed object here instead; in Erlang, wait for `content_block_stop` to get the decoded input. |
| `#{type => citation, index, citation, snapshot}` | After a `citations_delta`. | `citation`: the new citation. `snapshot`: all citations of the block so far. |
| `#{type => signature, index, signature}` | After a `signature_delta`. | `signature`: the signature of the thinking block. |
| `#{type => content_block_stop, index, content_block}` | Instead of the raw `content_block_stop`. | `content_block`: the complete block. For a tool call, `input` is the decoded JSON map. |
| `#{type => message_stop, message}` | Instead of the raw `message_stop`. | `message`: the complete message, the same map as the [Response](#response) of `create/2`. |

You rarely need to call `next/1` yourself. These functions read the stream for you and are named after the [streaming helpers](PYTHON-ERLANG-API-MAPPING.md#stream-operations) of the Python SDK:

| Erlang | Python | Does |
|--------|--------|------|
| [`next/1`](#anthropic_message_streamnext1) | `for event in stream` | Returns the next raw or derived event. |
| [`text_stream/3`](#anthropic_message_streamtext_stream3) | `stream.text_stream` | Reads the rest of the stream and calls your function with each piece of text. |
| [`get_final_message/1`](#anthropic_message_streamget_final_message1) | `stream.get_final_message()` | Reads the rest of the stream and returns the complete message. |
| [`get_final_text/1`](#anthropic_message_streamget_final_text1) | `stream.get_final_text()` | Reads the rest of the stream and returns the text of the message. |
| [`current_message_snapshot/1`](#anthropic_message_streamcurrent_message_snapshot1) | `stream.current_message_snapshot` | Returns the message as built from the events read so far. |
| [`close/1`](#anthropic_message_streamclose1) | `stream.close()` | Stops the stream before the answer is complete. |

### Python streaming reference

See the [pinned streaming mapping](PYTHON-ERLANG-API-MAPPING.md#stream-operations) for Python v2.18.0. Erlang exposes explicit cursor continuations and owner-side close. A derived `input_json` event keeps its binary prefix as `snapshot` and can also include a decoded `parsed_snapshot`.

### Use cases

These snippets assume an open `Client`. Blocks with function definitions are module fragments. Maps shown as results are illustrative. For complete runnable commands, see the [example index](../examples/README.md#contents).

The snippets use this `Params`, and a `Client` from [`anthropic_client:new/1`](#anthropic_clientnew1):

```erlang
Params = #{
    model => <<"claude-haiku-4-5-20251001">>,
    max_tokens => 1024,
    messages => [#{role => <<"user">>, content => <<"What is 2+2?">>}]
}.
```

#### Get the whole message, or only its text

When you don't need the pieces, but still want the answer to start arriving early (for example, to avoid a timeout on a long answer):

```erlang
{ok, Stream} = anthropic_client_messages:stream(Client, Params),
Result = anthropic_message_stream:get_final_message(Stream),
ok = anthropic_message_stream:close(Stream),
{ok, Message} = Result,
maps:get(<<"stop_reason">>, Message).
```

Only the text, with the text of every text block joined:

```erlang
{ok, Stream} = anthropic_client_messages:stream(Client, Params),
TextResult = anthropic_message_stream:get_final_text(Stream),
ok = anthropic_message_stream:close(Stream),
case TextResult of
    {ok, Text} -> io:format("~ts~n", [Text]);
    {error, no_text_content} -> io:format("The answer has no text blocks.~n");
    {error, Reason} -> io:format("Failed: ~p~n", [Reason])
end.
```

#### Print the text and keep the message

The owner can print text, read the terminal result from the same typed handle, then close.

```erlang
-module(stream_text_guide).
-export([run/2]).

run(Client, Params) ->
    {ok, Stream} = anthropic_client_messages:stream(Client, Params),
    Print = fun(Text, ok) -> io:format("~ts", [Text]), ok end,
    {ok, ok} = anthropic_message_stream:text_stream(Print, ok, Stream),
    Result = anthropic_message_stream:get_final_message(Stream),
    ok = anthropic_message_stream:close(Stream),
    Result.
```

In [messages_stream.erl](https://github.com/scalicon/anthropic-sdk-erlang/blob/main/examples/messages_stream.erl), `run/0` prints text and completed blocks, and `run_final/0` calls the final Message accessor directly.

#### Streaming a tool call

When the model calls a tool, the input of the call arrives in pieces of JSON. You don't have to join them: the derived `content_block_stop` event carries the whole block, with `input` already decoded into a map.

```erlang
-module(stream_tool_calls_guide).
-export([run/1]).

run(Client) ->
    Tools = [#{
        name => <<"get_weather">>,
        description => <<"Get the current weather in a city">>,
        input_schema => #{
            type => <<"object">>,
            properties => #{city => #{type => <<"string">>}},
            required => [<<"city">>]
        }
    }],
    {ok, Stream} = anthropic_client_messages:stream(Client, #{
        model => <<"claude-haiku-4-5-20251001">>,
        max_tokens => 1024,
        tools => Tools,
        messages => [#{role => <<"user">>, content => <<"What is the weather in Lviv?">>}]
    }),
    CallsResult = tool_calls(Stream, []),
    ok = anthropic_message_stream:close(Stream),
    CallsResult.

%% Collects every tool call of the answer.
tool_calls(Stream, Calls) ->
    case anthropic_message_stream:next(Stream) of
        {ok, #{type := content_block_stop,
               content_block := #{<<"type">> := <<"tool_use">>} = Call}, Next} ->
            tool_calls(Next, [Call | Calls]);
        {ok, _Event, Next} ->
            tool_calls(Next, Calls);
        eos ->
            {ok, lists:reverse(Calls)};
        {error, Reason} ->
            {error, Reason}
    end.
```

Each call is a map such as:

```erlang
#{<<"type">> => <<"tool_use">>,
  <<"id">> => <<"toolu_01T1x1fJ34qAmk2tNTrN7Up6">>,
  <<"name">> => <<"get_weather">>,
  <<"input">> => #{<<"city">> => <<"Lviv">>}}
```

Run the tool, then send its result back in a new request. The [tool use guide](https://platform.claude.com/docs/en/agents-and-tools/tool-use/overview) describes that loop. If the model sends JSON that does not parse, `next/1` returns `{error, {invalid_tool_input, Json}}`.

#### Extended thinking

With [extended thinking](https://platform.claude.com/docs/en/build-with-claude/thinking), the stream can yield `thinking` events before `text` events. Choose a configuration that the selected model supports. See the service's model-specific guidance before using legacy manual mode.

| Mode | Params value | Budget |
|---|---|---|
| Adaptive | `#{type => <<"adaptive">>}` | The model manages thinking within the request's output budget. Omit `budget_tokens`. |
| Manual | `#{type => <<"enabled">>, budget_tokens => N}` | Use at least 1024 tokens and keep the budget below `max_tokens`. Supported only on compatible models. |
| Disabled | `#{type => <<"disabled">>}` | No thinking budget. |

```erlang
-module(thinking_guide).
-export([run/2]).

run(Client, Prompt) ->
    {ok, Stream} = anthropic_client_messages:stream(Client, #{
        model => <<"claude-sonnet-5-5">>, max_tokens => 4096,
        thinking => #{type => <<"adaptive">>},
        messages => [#{role => <<"user">>, content => Prompt}]
    }),
    Result = print_thinking(Stream),
    ok = anthropic_message_stream:close(Stream),
    Result.

print_thinking(Stream) ->
    case anthropic_message_stream:next(Stream) of
        {ok, #{type := thinking, thinking := Thinking}, Next} ->
            io:format("[thinking] ~ts", [Thinking]),
            print_thinking(Next);
        {ok, #{type := text, text := Text}, Next} ->
            io:format("~ts", [Text]),
            print_thinking(Next);
        {ok, _Event, Next} ->
            print_thinking(Next);
        eos ->
            ok;
        {error, Reason} ->
            {error, Reason}
    end.
```

#### Stopping early

Call `close/1` when you don't need the rest of the answer, for example when the user cancels it. The request is cancelled, so the rest is never received. `current_message_snapshot/1` still gives the message as far as it got:

```erlang
{ok, Stream} = anthropic_client_messages:stream(Client, Params),
{ok, _MessageStart, Stream1} = anthropic_message_stream:next(Stream),
ok = anthropic_message_stream:close(Stream1),
Partial = anthropic_message_stream:current_message_snapshot(Stream1).
```

Don't call `next/1` on a stream after `close/1`. Calling `close/1` on a stream that has already ended does no harm.

#### Errors in the middle of an answer

The API can fail after the answer has started, for example when it is overloaded. The events that arrived before the error are returned first, then `next/1` returns `{error, {api_error, Body}}`, where `Body` is the decoded error:

```erlang
handle(Stream) ->
    case anthropic_message_stream:next(Stream) of
        {ok, _Event, Next} ->
            handle(Next);
        eos ->
            ok;
        {error, {api_error, #{<<"error">> := #{<<"type">> := <<"overloaded_error">>}}}} ->
            %% Try again later.
            {error, overloaded};
        {error, timeout} ->
            %% No part of the answer arrived within recv_timeout.
            {error, timeout};
        {error, Reason} ->
            {error, Reason}
    end.
```

The error types are listed in [Errors](https://platform.claude.com/docs/en/api/errors). After an error the stream is over; to try again, send the request again.

#### Reading in another process

A stream belongs to the process that opened it. To read an answer in a separate process, for example to keep a `gen_server` free, open the stream in that process and send the text to whoever needs it:

```erlang
start_reader(Client, Params, Parent) ->
    spawn_link(fun() ->
        {ok, Stream} = anthropic_client_messages:stream(Client, Params),
        Send = fun(Text, ok) -> Parent ! {text, self(), Text}, ok end,
        Result = anthropic_message_stream:text_stream(Send, ok, Stream),
        Cleanup = anthropic_message_stream:close(Stream),
        Parent ! {done, self(), Result, Cleanup}
    end).
```

The parent receives `{text, Reader, Text}` for each piece of text, then `{done, Reader, Result, Cleanup}`. Check the stream outcome and cleanup independently.

#### Timeouts

`recv_timeout` of the client (`60000` milliseconds by default) works differently for a stream than for a request without streaming:

| Request | `recv_timeout` is the time allowed for |
|---------|----------------------------------------|
| `create/2` without `stream` | The whole answer. |
| `create/2` with `stream => true`, `stream/2` | The answer to start, and then each next part of it. |

So a stream can run much longer than `recv_timeout`, as long as the parts keep coming. When no part arrives in time, `next/1` returns `{error, timeout}` and the request is cancelled. `connect_timeout` is the time allowed to connect, as for any request.

### Opening a stream

`create/2` with `stream => true` and `stream/2` return:

| Result | When |
|--------|------|
| `{ok, Stream}` | The answer has started. Read it with `next/1`. |
| `{error, {http_error, Error}}` | The API refused the request, for example because of a wrong API key or a missing parameter. See [HTTP errors](#http-errors). |
| `{error, timeout}` | The answer did not start within `recv_timeout`. |
| `{error, {not_a_stream, Body}}` | The server answered with a success status other than `200` and sent the whole body at once. The Anthropic API does not do this; it can happen with a proxy in between. |
| `{error, {invalid_content_type, ContentType}}` | The server answered `200` but its `Content-Type` is not `text/event-stream` (parameters such as `charset` are ignored), for example the HTML page of a proxy. An answer with no `Content-Type` is accepted as a stream. |
| `{error, Reason}` | The request did not get an answer, for example a refused connection. `Reason` is the transport error. |
| `{error, <<"Missed required fields for message API. Please provide model, max_tokens, messages.">>}` | `Params` has no `model`, `max_tokens` or `messages` key. No request is sent. |

### Reading a stream

`anthropic_stream:next/1` and `anthropic_message_stream:next/1` return:

| Result | When |
|--------|------|
| `{ok, Event, Stream}` | The next event. Pass `Stream` to the next call. |
| `eos` | The answer is complete. |
| `{error, {api_error, Body}}` | The API reported an error in the middle of the answer, for example an overloaded server. `Body` is the decoded error, such as `#{<<"type">> => <<"error">>, <<"error">> => #{<<"type">> => <<"overloaded_error">>, <<"message">> => <<"Overloaded">>}}`. The events that arrived before it are returned first. |
| `{error, {invalid_event, Data}}` | An event is not valid JSON. `Data` is the event as received. |
| `{error, timeout}` | No part of the answer arrived within `recv_timeout`. |
| `{error, Reason}` | The connection failed. `Reason` is the transport error. |

`anthropic_message_stream:next/1` also builds the message, which fails when the events of the answer do not fit together:

| Result | When |
|--------|------|
| `{error, {unexpected_event, Type}}` | The first event is not `message_start`. |
| `{error, {unknown_content_block, Index}}` | An event belongs to a content block that never started. |
| `{error, {invalid_tool_input, Json}}` | The JSON input of a tool call does not parse once the call is complete. |
| `{error, {incomplete_tool_input, Index}}` | `message_stop` arrived while the tool call at `Index` had no `content_block_stop`. |
| `{error, {incomplete_message, Snapshot}}` | The response ended before `message_stop`, so the message is cut short. `Snapshot` is the message as far as it got. |

A typed stream yields `eos` on a completed Message or an empty stream. Its final accessor distinguishes an empty stream with `{error, empty_stream}`. Once a Message starts, the final result requires `message_stop`. `get_final_message/1` and `get_final_text/1` return `{error, {incomplete_message, Snapshot}}` for a cut answer and never a partial message as `{ok, _}`. To keep the partial text after a cut or a cancellation, use the `Snapshot` of the error, or [`current_message_snapshot/1`](#anthropic_message_streamcurrent_message_snapshot1) of the stream you cancelled with `close/1`. A missing text-block stop alone does not invalidate a completed Message. Tool input has the stronger completion rules listed above. `anthropic_stream` (raw events) does not know about messages and returns `eos` at the end of the body.

After `eos` or an error, stop reading. A terminal error can carry its own cleanup result. Follow the [close rules](#rules-for-every-stream) for typed handles.

## `anthropic_client_messages:stream/2`

```erlang
-spec stream(Client :: anthropic_client:client(), Params :: message_params()) ->
    {ok, anthropic_message_stream:stream()} | {error, term()}.
```

Creates a message and streams it, building the message while it is read. It sends the same request as [`create/2`](#anthropic_client_messagescreate2) with `stream => true`. The Python SDK equivalent is `client.messages.stream`.

`Client` and `Params` are the same as for `create/2`. You don't need to put `stream` into `Params`; this function sets it.

Returns `{ok, Stream}` once the answer has started, or an error, see [Opening a stream](#opening-a-stream). Read `Stream` with the functions of `anthropic_message_stream` below, from the same process.

```erlang
{ok, Stream} = anthropic_client_messages:stream(Client, #{
    model => <<"claude-haiku-4-5-20251001">>,
    max_tokens => 1024,
    messages => [#{role => <<"user">>, content => <<"What is 2+2?">>}]
}),
{ok, Text} = anthropic_message_stream:get_final_text(Stream).
```

## `anthropic_stream:next/1`

```erlang
-spec next(Stream :: anthropic_stream:stream()) ->
    {ok, anthropic_stream:event(), anthropic_stream:stream()} | eos | {error, term()}.
```

Returns the next raw event of a stream opened with [`create/2`](#anthropic_client_messagescreate2) and `stream => true`. The event is a map with binary keys, see [Events](#events). It waits up to `recv_timeout` of the client for the next part of the answer.

Returns `{ok, Event, Next}`, `eos` when the answer is complete, or an error, see [Reading a stream](#reading-a-stream). Pass `Next` to the following call.

Malformed fields used by typed SSE processing return `{error, {stream_error, #{reason := {invalid_stream_event, Type}, cleanup := Cleanup}}}`. Unexpected internal failures use `stream_decoding_failed` or `stream_projection_failed` as the reason. `Cleanup` is `confirmed` when the lease release is acknowledged and `unconfirmed` otherwise. When release cannot be confirmed, the same envelope preserves the original processing error independently. Subsequent reads by the owner return the cached error.

```erlang
{ok, Stream} = anthropic_client_messages:create(Client, Params#{stream => true}),
{ok, #{<<"type">> := <<"message_start">>, <<"message">> := Message}, Stream1} =
    anthropic_stream:next(Stream),
io:format("message ~ts started~n", [maps:get(<<"id">>, Message)]).
```

A complete loop over all events is in [Step by step](#step-by-step-print-an-answer-while-it-is-written).

## `anthropic_stream:next_raw/1`

Pulls one SSE event from the existing stream, returning `{ok, Event, NextStream}`, `eos` or `{error, Reason}`. The event map contains `event`, binary `data`, the last `id`, integer `retry` (or `undefined`) and original `raw` lines without delimiters. Use this for pings, comments attached to events, or data that should be inspected before JSON decoding. Invalid UTF-8 terminates either pull mode with `{error, invalid_utf8}` after release. If release cannot be confirmed, the pull returns the cleanup error. Both pull functions consume the same stream. Use the handle returned by the most recent pull and close it if stopping early.

## `anthropic_stream:close/1`

```erlang
-spec close(Stream :: anthropic_stream:stream()) -> ok | {error, cleanup_timeout | invalid_stream_owner}.
```

Stops a stream opened with `create/2` and `stream => true` before the answer is complete. The request is cancelled and the rest of the answer is not read. The driver discards late messages for this stream. Closing a stream that has already ended does no harm. An unconfirmed cancellation returns `{error, cleanup_timeout}`.

```erlang
{ok, Stream} = anthropic_client_messages:create(Client, Params#{stream => true}),
{ok, _MessageStart, Stream1} = anthropic_stream:next(Stream),
ok = anthropic_stream:close(Stream1).
```

## `anthropic_message_stream:next/1`

```erlang
-spec next(Stream :: anthropic_message_stream:stream()) ->
    {ok, anthropic_message_stream:item(), anthropic_message_stream:stream()} | eos | {error, term()}.
```

Returns the next event of a stream opened with [`stream/2`](#anthropic_client_messagesstream2): a raw event with binary keys or a derived event with atom keys, see [The message while it is written](#the-message-while-it-is-written). Every event read also updates the message the stream builds, see [`current_message_snapshot/1`](#anthropic_message_streamcurrent_message_snapshot1). The Python SDK equivalent is iterating over the stream: `for event in stream`.

Returns `{ok, Event, Next}`, `eos` when the answer is complete, or an error, see [Reading a stream](#reading-a-stream). Pass `Next` to the following call.

```erlang
{ok, Stream} = anthropic_client_messages:stream(Client, Params),
{ok, #{<<"type">> := <<"message_start">>}, Stream1} = anthropic_message_stream:next(Stream).
```

Complete loops are in [Use cases](#use-cases).

## `anthropic_message_stream:text_stream/3`

```erlang
-spec text_stream(Fun, Acc0 :: term(), Stream :: anthropic_message_stream:stream()) ->
    {ok, Acc :: term()} | {error, term()}
    when Fun :: fun((Text :: binary(), Acc :: term()) -> NewAcc :: term()).
```

Reads the rest of the stream and calls `Fun` with each new piece of text, like `lists:foldl/3`: `Fun` gets the piece and the accumulator, and returns the new accumulator. Everything else in the answer, such as tool calls or thinking, is skipped. The Python SDK equivalent is `stream.text_stream`.

Returns `{ok, Acc}` with the last accumulator when the answer is complete, or an error of [`next/1`](#anthropic_message_streamnext1).

Print the text as it arrives:

```erlang
{ok, Stream} = anthropic_client_messages:stream(Client, Params),
Print = fun(Text, ok) -> io:format("~ts", [Text]), ok end,
PrintResult = anthropic_message_stream:text_stream(Print, ok, Stream),
ok = anthropic_message_stream:close(Stream),
PrintResult.
```

Count the pieces while printing them:

```erlang
{ok, Stream} = anthropic_client_messages:stream(Client, Params),
Count = fun(Text, N) -> io:format("~ts", [Text]), N + 1 end,
CountResult = anthropic_message_stream:text_stream(Count, 0, Stream),
ok = anthropic_message_stream:close(Stream),
CountResult.
```

If the callback raises, the stream closes and the caller receives the original exception. Close the handle explicitly after a normal result.

`text_stream/3` returns only the accumulator, not the message. To get both, see [Print the text and keep the message](#print-the-text-and-keep-the-message).

## `anthropic_message_stream:get_final_message/1`

```erlang
-spec get_final_message(Stream :: anthropic_message_stream:stream()) ->
    {ok, #{binary() => json:decode_value()}} | {error, term()}.
```

Reads the rest of the stream and returns the complete message. The message is the same map as the [Response](#response) of `create/2` without streaming: `content` holds every content block, with the input of tool calls decoded, and `usage` holds the final token counts. The Python SDK equivalent is `stream.get_final_message()`.

Returns `{ok, Message}` only once `message_stop` arrived, an error of [`next/1`](#anthropic_message_streamnext1) such as `{error, {incomplete_message, Snapshot}}` when the answer was cut short, or `{error, empty_stream}` when the answer ended without any event.

```erlang
{ok, Stream} = anthropic_client_messages:stream(Client, Params),
FinalResult = anthropic_message_stream:get_final_message(Stream),
ok = anthropic_message_stream:close(Stream),
{ok, #{<<"usage">> := #{<<"output_tokens">> := OutputTokens}}} = FinalResult.
```

## `anthropic_message_stream:get_final_text/1`

```erlang
-spec get_final_text(Stream :: anthropic_message_stream:stream()) ->
    {ok, binary()} | {error, term()}.
```

Reads the rest of the stream and returns the text of the message: the text of every text block, joined. The Python SDK equivalent is `stream.get_final_text()`.

Returns `{ok, Text}`, an error of [`get_final_message/1`](#anthropic_message_streamget_final_message1), or `{error, no_text_content}` when the message has no text block at all, because the model only called a tool or only thought. Use `get_final_message/1` to read such a message.

```erlang
{ok, Stream} = anthropic_client_messages:stream(Client, Params),
FinalText = anthropic_message_stream:get_final_text(Stream),
ok = anthropic_message_stream:close(Stream),
{ok, Text} = FinalText,
io:format("~ts~n", [Text]).
```

## `anthropic_message_stream:current_message_snapshot/1`

```erlang
-spec current_message_snapshot(Stream :: anthropic_message_stream:stream()) ->
    #{binary() => json:decode_value()} | undefined.
```

Returns the message as built from the events read so far, without reading any further. Before the first event it is `undefined`. While the answer is being written, the last block of `content` is the one being written, and `stop_reason` is `null`. The last continuation after consuming `message_stop` holds the complete Message. Earlier cursors keep their earlier snapshots, even if a final accessor can now return the cached Message. The Python SDK equivalent is `stream.current_message_snapshot`.

Use it to keep what has arrived when you stop early:

```erlang
{ok, Stream} = anthropic_client_messages:stream(Client, Params),
{ok, _, Stream1} = anthropic_message_stream:next(Stream),
{ok, _, Stream2} = anthropic_message_stream:next(Stream1),
ok = anthropic_message_stream:close(Stream2),
Partial = anthropic_message_stream:current_message_snapshot(Stream2).
```

## `anthropic_message_stream:close/1`

```erlang
-spec close(Stream :: anthropic_message_stream:stream()) ->
    ok | {error, cleanup_timeout | invalid_stream_owner}.
```

Releases the typed stream terminal cache and, if the network lease is still active, cancels and releases it. Call from the owner even after successful EOF. The message built so far stays available from [`current_message_snapshot/1`](#anthropic_message_streamcurrent_message_snapshot1). The Python SDK equivalent is `stream.close()`. A successful close returns `ok`. Handle `{error, cleanup_timeout}` if cleanup cannot be confirmed and `{error, invalid_stream_owner}` if a different process attempts the close.

## Models

`anthropic_client_models:list/2,3` lists models in service order. Its parameter map accepts `after_id`, `before_id`, `limit` (1–1000), and an ordered `lifecycle` list of up to three binary values from `<<"active">>`, `<<"deprecated">>` and `<<"retired">>`. Omit any key to use the service default. The optional `query` option overrides named query entries while preserving repeated entries in the override. Ordered query options take literal wire names. To reproduce a Python `extra_query={"tag": ["one", "two"]}`, pass two entries named `<<"tag[]">>` with values `<<"one">>` and `<<"two">>`.

`anthropic_client_models:retrieve/2,3` takes `#{model_id := ModelId}`, where `ModelId` is a nonempty UTF-8 binary. The SDK encodes it as one URI segment. Invalid identifiers return a path error before network I/O.

Both methods return `{ok, Value}` for the decoded binary-key JSON map by default. Use `mode => with_metadata` for observed response metadata, `mode => raw` for a buffered Response, or `mode => lazy` for an owner-bound Body. Lists also support `mode => page` for cursor continuations. Close an unconsumed lazy Body with `anthropic_body:close/1`. The `workspace_id` option sets the workspace header and explicit `headers` take precedence. The GET requests carry no body, including when `extra_json` is provided.

`anthropic_client_beta_models:list/2,3` and `retrieve/2,3` expose the same native representations for beta models. Their parameter maps accept `betas => [binary()]`, which sets the comma-separated beta header. An explicit beta header in `headers` overrides the named flags.

## Files and Skills

`anthropic_session_skills:download(Client, Params, Options)` prepares local copies of a managed session's skill files. Supply an existing, application-owned binary `workdir` and either a parsed `session` or a `session_id`. The helper resolves version aliases before fetching archive bytes. It returns `{ok, Installation, Failures}` so an unavailable skill does not discard another skill that was installed. Use `anthropic_session_skills:directories/1` to read the installed paths. `close/1` removes the installation's own directories. Owner death also initiates cleanup. The caller still owns the Client.

Archives use the existing Body buffer limit and separate `max_entries` and `max_unpacked_bytes` bounds. Defaults are 4096 entries and 32 MiB of unpacked regular-file data. ZIP32, TAR and gzip-compressed TAR are supported. The Erlang helper reports bzip2, xz and ZIP64 as unsupported. It leaves pre-existing destinations intact and reports a collision. Archive member paths are checked before writing, and archived links and special files are skipped.

`anthropic_client_files:list/2,3` accepts `ids`, `limit` and `page`. Select `mode => page` for the service's opaque cursor. The `retrieve_metadata/2,3`, `download/2,3` and `delete/2,3` functions take `#{file_id := FileId}`. Download returns the original binary bytes. Explicit `raw` and `lazy` modes return Response and Body respectively.

Use `anthropic_client_files:upload/2,3` with `#{file => #{source => #{bytes => Bytes}, filename => <<"upload.bin">>}}`. File and producer sources use the same ownership and replay rules as [multipart requests](#multipart-requests). Optional `expires_in_seconds` sets the file's lifetime. Extra form fields override the named expiration.

`anthropic_client_beta_files` provides the same operations and response modes. Its list parameters accept `scope_id`. Every operation accepts an optional `betas` list of binary flags. Explicit `anthropic-beta` headers take precedence over these flags. The `workspace_id` option sets the workspace header.

`anthropic_client_skills` and `anthropic_client_skills_versions` provide `create`, `list`, `retrieve` and `delete` in arities 2 and 3. A skill file uses `#{path => <<"demo/SKILL.md">>, source => #{bytes => Bytes}}`. The `path` is the relative multipart filename sent to the server. The `source` specifies how to read bytes. An absolute filename, a backslash or a dot segment fails multipart validation. Version calls take a `skill_id`, and retrieve/delete calls also take a `version`. Use `mode => page` for opaque Skills list continuations.

`anthropic_client_beta_skills` and `anthropic_client_beta_skills_versions` accept the same file and identifier shapes plus optional `betas`. To download a beta skill version, call `anthropic_client_beta_skills_versions:download/2,3` with `#{skill_id => SkillId, version => Version}`. The default result contains archive bytes. Explicit `raw` or `lazy` gives a Response or Body.

## User Profiles

`anthropic_client_user_profiles:create/2,3` accepts optional profile fields. `retrieve/2,3` and `delete/2,3` take `#{user_profile_id := ProfileId}`. `update/2,3` also accepts changed profile fields; a provided `null` stays null and an omitted field stays absent. Use `list/2,3` to filter and page through profiles. `anthropic_client_user_profiles_action_urls:create/2,3` takes the same ID plus `action => #{type => <<"enroll_end_user">>}` to obtain a verification portal URL.

Beta User Profiles adds `policy_attestations` to create and update, and `create_enrollment_url/2,3` for the enrollment URL associated with an ID. The [Beta User Profiles mapping](PYTHON-ERLANG-API-MAPPING.md#beta-user-profiles) also covers action URLs, eligibility list metadata and downloads, and Google-managed data controls. The application still supplies authorization for these service operations.

Google data-control retrieve and update append the required `user-profiles-2026-09-04` and `google-managed-data-controls-2026-09-01` flags to any named `betas`. An explicit `anthropic-beta` request header overrides the combined value.

## Organization

`anthropic_client_organization:retrieve/2,3` takes an empty parameters map and returns the organization associated with the credentials supplied to the client. Organization users and API key records are exposed through `anthropic_client_organization_users` and `anthropic_client_organization_api_keys`. These calls use the existing client credentials. Required administrative privileges are enforced by the service.

Organization analytics reports use `list(Client, Params)` or `list(Client, Params, Options)`. The [Python mapping](PYTHON-ERLANG-API-MAPPING.md#organization-analytics) lists the report modules. Supply dates as ISO 8601 binaries. Artifacts requires `date`, and summaries requires `starting_date`. With `mode => page`, the SDK keeps the filters and options when following the service's opaque page cursor.

`anthropic_client_beta_organization_external_storage:list/2,3` accepts `user_profile_ids => [ProfileId]` in Params. It sends one query entry per ID, in order, with a maximum of ten entries. An empty binary in the list matches storage without a profile. An omitted filter or `null` sends no profile filter.

`anthropic_client_organization_workspaces` exposes `create`, `retrieve`, `update`, `archive` and `list` in arities 2 and 3. Member calls take `workspace_id` in Params. List accepts `after_id` or `before_id` and preserves the corresponding direction when following a Page.

## Beta managed resources

Use the beta resource modules with the same Client and response modes as stable resources. Their request maps accept `betas` where supported by the operation. Filters with timestamp bounds accept ISO 8601 binaries, and cursor lists can return an immutable Page.

- [Agents and versions](PYTHON-ERLANG-API-MAPPING.md#beta-agents)
- [Deployments and deployment runs](PYTHON-ERLANG-API-MAPPING.md#beta-deployments-and-runs)
- [Dreams](PYTHON-ERLANG-API-MAPPING.md#beta-dreams)
- [Memory stores, records and history](PYTHON-ERLANG-API-MAPPING.md#beta-memory-stores)
- [Vaults](PYTHON-ERLANG-API-MAPPING.md#beta-vaults)

Memory paths are fields sent to the service. For conditional updates use `precondition => #{type => <<"content_sha256">>, content_sha256 => Digest}`. For conditional deletion use `expected_content_sha256` in Params. Both methods leave failures reported by the service as HTTP errors.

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

## Beta Messages and Message Batches

`anthropic_client_beta_messages` exposes `create`, `count_tokens`, `parse` and `stream` in arities 2 and 3. Use the same Client for stable and beta requests. Pass `betas => [Flag, ...]` in Params, where each flag is a binary. The SDK joins flags with commas in the `anthropic-beta` header and leaves `betas` out of the JSON body. Omitting the field or using `omit` adds no caller flags; an explicit `[]` sends an empty flag value when the operation has no required flag. An operation can append its required flag. An explicit `anthropic-beta` header in Options overrides the generated value. This applies to buffered create, `create` with `stream => true`, and the `stream` helper. Options `workspace_id` and `user_profile_id` set their respective headers.

```erlang
{ok, Message} = anthropic_client_beta_messages:create(Client, #{
    model => <<"claude-haiku-4-5-20251001">>,
    max_tokens => 64,
    messages => [#{role => <<"user">>, content => <<"Say hello.">>}],
    betas => [<<"context-management-2025-06-27">>]
}).
```

Use `mcp_servers => [#{type => url, name => Name, url => Url}]` to configure a remote MCP server for the Anthropic service to use. The SDK serializes this configuration and sends it to Anthropic. Authorization tokens are optional and belong to the particular server definition.

For beta `parse` and `stream`, a descriptor in `output_format` conflicts with a non-null `output_config.format` in named Params. `extra_json` is applied afterwards and can replace the entire wire config. Validation of the response still uses the locally selected descriptor.

Pass `#{mode => raw, output_format => #{descriptor => Id}}` to beta `parse/3` to obtain a buffered Response before local projection. The original body and metadata are available immediately. Call `anthropic_response:parse(Response, structured_output)` to return `{ok, ParsedMessage, UpdatedResponse}` or a structured output error with the original Message, failing block index and successful earlier projections. This target uses the descriptor selected for the request. The `json` target continues to decode the original bytes without applying that projection.

`anthropic_client_beta_messages:thread/2,3` constructs an immutable conversation view. The Params map requires `model` and `max_tokens`, and `messages` defaults to `[]`. After a buffered turn, use the returned next thread to continue:

```erlang
{ok, Initial} = anthropic_client_beta_messages:thread(
    Client, #{model => <<"claude-sonnet-4-6">>, max_tokens => 128}
),
Turn = #{messages => [#{role => <<"user">>, content => <<"Hello">>}]},
{ok, Message, Next} = anthropic_message_thread:send(Initial, Turn, #{}).
```

Construction and `append/2`, `update/2`, `fork/1`, `state/1` and `params/1` are local. The fork starts a new server thread on its first turn, with the copied history, staged messages and request settings. An unthreaded fork stays unthreaded. `params/1` returns `#{params := Params, options := Options}` with full staged and recorded history. The inner `params` map contains wire tool definitions. The optional outer `tools` list retains runnable bindings and wire-only definitions in order. Pass `tools` to `update/2` to replace the registered tool list. Definitions are kept in the supplied wire order. If more than one registered callable has a name, the last callable handles it. `send/3` and `parse/3` return the new view on success. A continuing thread sends staged input with the preceding Message ID. A recognized thread rejection can replay recorded history within the original total deadline. The default `unsupported_request_behavior` is `error`. Set it to `continue_unthreaded` to continue without a server thread when a specific unsupported-request response arrives or the server loses a just-recreated thread. Close the shared Client through its owner.

If local structured validation fails after a complete server reply, `parse/3` returns `{error, {thread_request, Failure}}`. `Failure.reason` contains the structured output error and successful earlier projections. `Failure.partial` holds the unmodified Message, and `Failure.thread` advances past its ID. Continue from that returned view to follow the server's conversation. The input view remains unchanged.

`anthropic_message_thread:stream/3` returns an owned message stream and a `finish` function. Pass the current cursor to `finish` to get the final parsed message and the next view. If the stream ends after a message starts, a failed `finish` can return `{error, {thread_request, Failure}}` with `reason`, `cleanup`, `partial` and a recovery `thread`. The partial snapshot contains the observed Message and the count of completed blocks. The recovery view keeps complete blocks and any unfinished text while discarding unfinished tool input. A new turn with no additional messages retries the unanswered input on a new server thread. A turn with additional messages keeps the partial reply in history. The thread passed to `stream/3` remains immutable.

### Scheduled conversation compaction

`anthropic_tool_runner:compact_before_next_turn(Runner, Config)` schedules one summary request. Pass `null` for the default configuration or `#{type => <<"summarize">>, instructions => Text}` to supply instructions. A second call replaces the pending configuration. A conflicting server-side compaction edit returns `{error, conflicting_compaction_edit}`. Invalid instructions or a different type return `{error, invalid_compaction}`.

The call performs no I/O. Supply the compaction beta in the runner's Messages parameters as required by the API. The runner resumes unfinished turns before summarizing and includes completed tool results in the history. The summary is yielded through the runner's selected buffered or streaming mode. A summary with no content preserves the original history.

Use `anthropic_message_thread:tool_runner(Thread, Options)` to start a runner from an existing thread view. The options are `stream` (default `false`), `max_iterations` (default `infinity`) and `request` for turn options. The runner uses the existing continuation without changing the original Erlang view. It borrows the Client. Close the runner with `anthropic_tool_runner:close/1`.

When the service records a `fallback_message` iteration, the next Thread turn starts a fresh server thread with the recorded history. A returned container ID is reused if no ID was selected. When the request supplies a container map, the SDK fills an absent, null or empty ID and preserves the other fields, including skills.

### Memory tool with application storage

`anthropic_memory_tool:new(Handlers, Options)` returns `{ok, Tool}` for use in beta runner `tools`. The required handler keys are `view`, `create`, `str_replace`, `insert`, `delete` and `rename`. Each callback receives a typed command map and the tool context containing its cancellation reference and monotonic deadline. It returns an ordinary tool result. An invalid command produces an error block without invoking a handler.

`Options` accepts an optional `cache_control` wire map. The constructor does no I/O. The application owns storage, resolves paths and applies its storage limits. `anthropic_memory_tool:clear/2` invokes the optional administrative callback under the supplied tool context. Without that callback it returns `{error, clear_not_supported}`.

`anthropic_local_memory:open(BaseDir, #{max_file_bytes => Max})` provides a filesystem-backed store. `BaseDir` is a trusted existing directory supplied by the application. The store creates its `memories` child when needed. Call `anthropic_local_memory:open(Options)` to explicitly open the default `./memory/memories` relative to the BEAM working directory. Opening creates missing directories and keeps existing contents. Client creation does not open a local memory store. File reads and writes default to a 1 MiB limit per file. Use `anthropic_local_memory:tool/1` in the runner's tool list. Symlinks, special files and traversal components are rejected as command targets. Recursive delete unlinks any symbolic links inside the selected directory without following them. Edits and new files publish completed bytes from temporary siblings. The application coordinates other writers to the same directory. `anthropic_local_memory:clear/2` explicitly removes the store's contents within the supplied tool operation context.

### Resource-backed function tools

`anthropic_tool:factory(Definition, Callbacks)` accepts `acquire/1`, `execute/3` and `release/2` functions in the callback map. Acquire receives a tool context and returns `{ok, Resource}` or `{error, Reason}`. Execute receives the resource, the observed call and its context. Release receives the resource and its cleanup context. The default `acquisition => lazy` shares one resource across calls to the tool instance. Use `eager` to acquire during construction. Call `anthropic_tool:close/1` for an application-owned tool. It returns `{error, busy}` while a call uses the resource. Owner termination stops new calls and waits for existing users to release their checkout. By default a Session runner has permission to release a registered factory tool. Set `ownership => borrowed` to leave explicit close to the application. Ordinary tools and MCP sessions remain borrowed.

### Local workspace file tools

`anthropic_agent_toolset:new(#{root => Root}, Options)` returns `{ok, Workspace}` or `{error, invalid_workspace}`. The required binary `Root` names an existing application-owned directory. An optional binary `workdir` defaults to the root. Relative file paths start at the workdir. Absolute paths must resolve within the root or a directory explicitly listed in `allowed_roots`. Relative paths start at the workdir. The SDK follows symbolic links for explicitly named file paths and checks the final target against the permitted roots before opening or creating it. Directory searches do not recurse into symlinks. Special files and link cycles are rejected. The application coordinates other writers to the workspace.

Pass `anthropic_agent_toolset:tools(Workspace)` to a Messages or Session runner. The returned tools are `read`, `write`, `edit`, `glob` and `grep`. To prepare Session Skills first, call `anthropic_agent_toolset:setup_skills(Workspace, #{client => Client, session => Session})`. It returns `{ok, Prepared, Findings}` or `{error, Reason}`. The Session snapshot takes precedence over an optional `session_id`, which otherwise requires a lookup. Missing Client or Session information leaves the workspace as-is. Repeated setup of the returned prepared view reuses its installation. Skill setup supports ZIP, TAR and TAR.GZ archives. TAR.BZ2 and TAR.XZ produce a per-skill finding with `reason => unsupported_archive`. Setup preserves existing directories it does not own. Call `anthropic_agent_toolset:close(Prepared)` to confirm cleanup of owned Skill directories. The Client and original workspace remain application-owned.

`read` returns UTF-8 text or a base64 image or document block from a recognized file signature. A text `view_range` selects inclusive one-based line numbers. Omitting it, passing `null` or passing `[]` reads the whole file. A nonempty range requires two integers. A nonpositive end reads through EOF. If a selected range exceeds the text budget, the error distinguishes one line that cannot be narrowed from a multi-line range. Writes create missing parents and publish through an atomic temporary file. Writes and edits preserve existing regular-file read, write and execute permissions. New workspace files use private permissions. Edits require one exact occurrence unless `replace_all` is true. An omitted or `null` value uses the single-occurrence rule.

Glob patterns are relative to the selected directory. A leading `./` is optional. A trailing slash selects directories, and a terminal `**` selects directories recursively, including the matching starting directory.

`Options` accepts positive byte limits up to 4294967295. Without `max_file_bytes`, reads default to 110,000 bytes and writes and edits to 256 KiB. A supplied limit also caps the raw media bytes. The separate `max_image_base64_bytes` and `max_pdf_bytes` default to 5 MiB of encoded image data and 20 MiB of raw PDF data.

`glob` and `grep` default an omitted or `null` search path to the working directory. `glob` accepts relative patterns with `*`, `?`, bracket classes and whole-component `**`. It returns up to 200 paths, newest first. `grep` uses the OTP regular-expression engine, returns path and line number, and skips binary files and lines over 2000 bytes. Searches visit up to 50000 entries. Grep returns a truncation marker when output would exceed 100 KiB. The runnable tools borrow the workspace. They do not open a shell or own a network session. Requests use their runner's cancellation reference and deadline.

### Browser and computer toolsets

`anthropic_beta_toolsets:browser(Driver, Options)` and `anthropic_beta_toolsets:computer(Driver, Options)` construct borrowed-driver toolsets for beta Messages. Drivers declare the member names they implement and a function `execute(Action, Context)`. Browser drivers also provide `state(Context)` for current tabs and state changes. The SDK never opens a browser or desktop on the application's behalf.

| Option | Purpose |
|---|---|
| `configs` | Per-member definitions. |
| `confirm` | Application approval, returning `true`, `false` or `{error, Text}`. |
| `url_policy`, `file_policy` | Browser policy callbacks for URLs, uploads and download path disclosure. |
| `tool_configs => #{cache_control => Value}` | Toolset wire cache settings. Omission leaves the field absent. Explicit `null` sends JSON null. |

The input descriptor is selected by family and member. The SDK validates it and applies the policies before invoking the driver. Invalid input reports the first field problem without repeating the rejected value. The action exposes the validated `input` and the original `raw_input` separately. A call from a Messages runner also includes its observed `tool_use` block, including caller metadata when present. Drivers use `input` for execution, including normalized history commands and approved upload paths. For local execution the driver determines coordinate-list lengths and supported durations and scroll amounts. The OpenAPI bounds still apply to strict validation of API payloads.

Screenshot driver results require binary `data`. Omit `media_type` for `image/png`, or supply `image/jpeg`, `image/gif` or `image/webp`. The driver supplies the base64 data. The SDK forwards that binary unchanged.

Browser upload paths and document IDs require an explicit file policy. URL and upload policies receive the validated input's named `tab_id`, or `undefined` when absent or empty. Browser confirmation receives `tab_id` and `tab_url` from the last validated state report. If the input names no tab, confirmation uses the active tab. A named tab absent from the report keeps its ID and has `undefined` for the URL. Browser state is read after a refused action as well as after a successful one. Download paths are disclosed only when the file policy approves them.

`anthropic_browser_file_policy:new/1` builds a default-deny policy for application-owned Unix directories. Pass its `callbacks/1` result as the Browser `file_policy` option. Configure existing absolute `upload_roots`, an `upload_document_ids` allowlist and a separate existing `download_dir`. Download path disclosure requires `expose_download_paths => true`. The constructor rejects overlap in either direction. Upload and disclosure checks refuse symlinks and traversal. Relative paths are refused. The driver still owns the browser and decides where downloads are written.

Pass the handle in a Messages runner's `tools` list or call `anthropic_beta_toolset:execute/3` directly. The runner routes a member by `toolset_name` without shadowing a named custom tool. A call naming a tab is passed to the driver even if the current tab report omits it. The driver can return `{error, Text}` for a missing tab, and the runner publishes that text as an ordinary tool failure. A driver may also return `{error, Blocks}` with ordered text or media blocks. Error results sent to Messages contain only text. Decoder and driver contract errors such as `{toolset_usage, invalid_browser_state}` terminate the runner without sending a fabricated tool result. Close the SDK handle with `anthropic_beta_toolset:close/1`. It cancels an active local callback and waits for its termination, returning `{error, cleanup_timeout}` if the barrier does not complete. A close from the callback itself returns `{ok, pending}` once the toolset stops admission. It gives the callback time to return and discards its result. An external close can wait for confirmed termination within the same budget. Driver session cleanup remains with the application.

### Environment work cursor

`anthropic_client_beta_environments_work:poller/2,3` requires `#{environment_id => Id, environment_key => Key}`. It returns an owned cursor that borrows the Client and scopes requests to the supplied Bearer credential. The optional `worker_id` is generated once if omitted or empty. The `block_ms` option defaults to 999, accepts 1–999 milliseconds, and uses `null` to omit the wire query field. `reclaim_older_than_ms` optionally forwards a positive duration.

`anthropic_environment_poller:next/1` acknowledges a work item before yielding `{ok, Item}`. With `drain => true`, the first empty poll yields `eof`. `auto_stop` defaults to `true`. The cursor then releases its previous item before the next poll or when closed. Use `auto_stop => false` to hand item ownership to an application process after delivery. A cursor that loses its owner during acknowledgment attempts to stop the item before exiting. Close the cursor with `anthropic_environment_poller:close/1` and separately close the borrowed Client when its other views are finished.

The cursor emits OTP Logger reports for an empty queue, periodic idle, successful claims and retry backoff. The reports contain event, attempt and timing fields where applicable. They omit credentials, server IDs and response content. Configure the Logger domain `[anthropic, environment, poller]` for these reports.

### Session tools and work leases

`anthropic_client_beta_sessions_events:tool_runner/2,3` takes `#{session_id => Id, tools => Tools}`. It opens the event stream when first advanced, reads status and history, and dispatches recognized calls. The default `max_idle` is 60000 milliseconds and the default `max_concurrent_calls` is 1. Idle expiry triggers a fresh status and history check on the borrowed Client. A newer live event supersedes that check. Refreshed active status clears an older idle observation. The native runner keeps its SSE reader during the check. An optional `environment_key` scopes its requests. Each `anthropic_session_tool_runner:next/1` returns `{ok, Dispatch}`, `eof` or `{error, Reason}`. `Dispatch` includes the observed event, tool-use ID, confirmation, result and posted flag. A denied call yields an observation without invoking a tool. `anthropic_session_tool_runner:until_done/1` drives the same runner to completion or confirmed idle, discards per-call observations, and returns `ok` or the first runner error. Use `close/1` to release the handle.

When an idle subagent stops accepting a running tool, the runner cancels its callback and reports a stopped-tool error after confirming callback cleanup. It can publish that error to an idle thread, while a terminated thread gets only the local observation. Other active threads can still publish.

Transient publication failures can be retried without running the tool again. While the runner is active, backoff is bounded and each send has its own timeout, additionally capped by an explicit `timeout.total_ms`. Each send inherits the Client's `max_retries`, while the runner independently retries transient publication failures. When stopping, the standalone send window is 300 seconds from the first attempt. A worker uses the current lease TTL. Graceful shutdown allows up to 30 seconds for already started publications to drain before cancelling outstanding work. Owner death and lease replacement cancel publication. A Session name shared by several callables dispatches to the last declared callable. An Erlang function tool can explicitly supply `on_close => fun(Context) -> ok end` in its definition. This local callback is omitted from the wire definition. Session runners invoke registered hooks in declaration order during close, with a cleanup deadline and cancellation reference in the callback context. A raised hook is logged without its payload, and later hooks can still run. Only register a hook when the runner has permission to release that resource. Messages runners and borrowed MCP sessions keep their existing ownership.

If the service rejects a tool result with HTTP 400 or 413, the runner can submit one replacement error event for the same tool-use ID within the same retry sequence. It returns that event if accepted, or the original result with `posted => false` if the replacement fails. The error text uses the observed native response body and JSON representation. Python appends its exception metadata, such as the request path.

To display a preview while reading a Session or Bedrock Session stream, pass each observed event to `anthropic_session_event:accumulate_managed_agents_event(Snapshot, Event)`. Start with `undefined`. The function returns `{ok, SnapshotOrUndefined}` or a tagged error for an out-of-order delta. The buffered `agent.message` replaces the preview, including its temporary epoch timestamp.

`anthropic_client_beta_environments_work:worker/2,3` creates a worker with an explicit tool list or an application-owned `workdir` for local file tools. With a work directory, the worker installs available Session Skills and can call a `tools` factory after retrieving the Session. The factory receives `client`, `session`, `workdir`, `skill_directories` and `memory_roots`. The SDK releases owned installations within the lease cleanup budget and leaves the caller's workspace and Client open. `anthropic_environment_worker:run/1` consumes environment work, while `handle_item/2` claims one supplied item before running its Session. If a work secret carries a session token, the worker uses that token for item-scoped requests. The initial heartbeat checks ownership before any tools run. An expired heartbeat cannot start a Session. A completed Session cannot stop work after its last observed lease expires. Close the worker and the borrowed Client through their respective APIs.

With a `workdir`, attached memories require a scoped Sessions token in the work item. The SDK confines service mount paths to that workspace, refuses existing mount directories and installs UTF-8 records. `memory_sync_interval` defaults to 15000 milliseconds and accepts integers from 5000 through 4294967295. Set it to `null` to skip attached memories. Built-in workspace tools enforce each mount's read-only access. Application tool factories receive the access mode as `#{path => Path, read_only => Boolean}` and enforce it for their own tools.

After a yielded tool call, a due reconciliation checks local and remote digests. Conditional updates use the observed remote digest. A remote conflicting edit wins unless the observed digest confirms an earlier unacknowledged local write. Each synchronization pass has a 30000-millisecond total budget. When the Session reports idle without a locally active tool, the worker flushes changed files while the runner is still open. The flush never deletes. Built-in `write` and `edit` for an attached read-write store wait for service acceptance before replacing local bytes. Edits also check their original local bytes. `memory_conflict` reports a changed remote version, `memory_not_confirmed` reports an unconfirmed write, and `memory_saved_locally_unconfirmed` means the service accepted the write but the SDK could not confirm local publication. The mount serializes these tool writes with reconciliation. Tools outside the mount still publish locally. `memory_sync_deletions` defaults to `enabled`, also accepts `log_only` and `disabled`, and checks the mount marker before deleting a remote record. A regular pass waits at least 30000 milliseconds after first observing the file's absence. A clean final pass can confirm deletion immediately, while the write flush never deletes. The worker reports final synchronization or flush errors separately from the Session outcome.

Closing a worker with an active operation returns `{ok, pending}` while it cancels the operation. The blocked operation reports the outcome. If a heartbeat is interrupted before its result is known, the operation reports cancellation with `cleanup => {error, lease_unconfirmed}`. The SDK does not send an unchecked stop for that lease.

### Messages tool runner

Call `anthropic_client_beta_messages:tool_runner(Client, Params, Options)` with `#{model := binary(), max_tokens := non_neg_integer(), messages := [Message], tools := [Tool]}`. It returns `{ok, Runner}` or an error such as `invalid_runner_params`, `invalid_runner_options` or a tool registration error. The runner borrows the Client. Omit `thread` for server-thread behavior, or set `thread => false` to send full history. Tools can mix local callables, [MCP adapters](#local-mcp-adapters) and wire-only definitions.

| Option | Default | Effect |
|---|---|---|
| `stream` | `false` | Return a process-owned typed stream per turn when true. |
| `run_tools_eagerly` | `false` | Requires streaming. Dispatch completed calls as they become eligible. |
| `max_iterations` | `infinity` | Non-negative turn budget. Zero yields EOF before a request. At the limit the runner can resolve the last turn's calls once without sending another turn. |
| `output_format` | Omitted | Optional local [structured output descriptor](#structured-messages-and-snapshots). |
| `request` | `#{}` | Resource request options, including timeout overrides. |

`anthropic_tool_runner:next/1` starts the first request and returns `{ok, ParsedMessageOrStream}`, `eof` or `{error, Reason}`. `anthropic_tool_runner:until_done/1` drains the runner and returns `{ok, ParsedMessage}` or an error (including `empty_runner` if no turn ran). Advancing a streamed turn finalizes its live stream and dispatches its tools. Close the runner from its owner with `anthropic_tool_runner:close/1`. `{ok, pending}` means an active operation accepted cancellation and is draining. Close the borrowed Client separately once finished with its other work.

An ordinary tool failure becomes a `tool_result` with `is_error => true`. A callback can return `{error, {tool_error, Content}}` with text or ordered content blocks. The SDK replaces malformed UTF-8 in tool text with U+FFFD before publishing. `anthropic_tool_runner:generate_tool_call_response/1` yields `{ok, ToolResultMessage}`, `none` or an error. It caches results for the current turn so access and follow-up failure do not invoke tools again.

An eager call becomes eligible when the model advances to the next block or ends with `tool_use`. Use `anthropic_tool_runner:defer_tool_call/2` with the call ID or a map containing it, before dispatch, to hold it. Later calls in the same toolset wait behind the held call. `anthropic_tool_runner:deferred_tool_calls/1` lists the held calls in observed order. See the runnable [deferred runner example](../examples/README.md#tools_runner_deferred_streamingerl). Use `anthropic_tool_runner:add_tools/2` and `anthropic_tool_runner:remove_tools/2` with inline-tools to stage definition changes.

`anthropic_tool_runner:set_messages_params/2` replaces the next turn's Messages parameters with a map containing `model`, `max_tokens` and `messages`. Omitted beta and scope fields are inherited, except an omitted user profile is dropped when the previous billing policy is removed. Set parameters between turns. An open stream returns `{error, busy}` and a change to a threaded system or tools definition returns `{error, immutable_thread_definition}`. A successful update invalidates unpublished cached tool results.

### Local MCP adapters

`anthropic_mcp:mcp_tool(Definition, #{adapter => Pid}, Options)` validates a tool definition and borrows a local adapter process. `Definition` requires `name` as a binary and `input_schema` as a JSON object. An omitted or `null` description is published as the empty string. An explicit binary description is preserved. Optional tool settings are `cache_control` (a map with binary `type` and optional binary `ttl`), `defer_loading`, `eager_input_streaming` and `strict` (booleans), `input_examples` (a list of JSON objects) and `allowed_callers` (a list of `direct`, `code_execution_20250825`, `code_execution_20260120` or `code_execution_20260521`). A setting of `null` is omitted from the wire definition. Explicit `false` and empty lists are retained. The content conversion helpers also omit an explicit `null` cache setting. `anthropic_mcp:call_tool/3` sends one invocation over the supplied adapter. The application owns discovery, the connected session and its teardown. Conversion helpers also work on supplied values without a session.

Create a runnable tool with an application-supplied adapter PID and pass the resulting `Tool` in the runner's `tools` list:

```erlang
{ok, Tool} = anthropic_mcp:mcp_tool(
    #{name => <<"lookup">>, input_schema => #{<<"type">> => <<"object">>}},
    #{adapter => AdapterPid},
    #{strict => false}
).
```

For a direct invocation, use `anthropic_mcp:call_tool(Tool, Arguments, Options)`. `Arguments` is a JSON object. Options defaults to an empty map, which uses `deadline => infinity` and a fresh cancellation reference. A finite `deadline` is an absolute monotonic millisecond value. Supply `cancel_ref => CancelRef` to request cancellation with `{anthropic_cancel, CancelRef}` sent to the calling process.

| Direction | Message |
|---|---|
| SDK to adapter | `{mcp_call_tool, #{name := Name, arguments := Arguments}, #{ref := Ref, reply_to := RelayPid, deadline := Deadline}}` |
| Adapter to relay | `{mcp_result, Ref, {ok, ToolValue}}` or `{mcp_result, Ref, {error, SessionError}}` |
| SDK to adapter on cancellation, deadline or owner death | `{mcp_cancel, Ref, Reason}` |
| Adapter to relay after local release | `{mcp_cancelled, Ref, confirmed}` or `{mcp_cancelled, Ref, unconfirmed}` |

Correlate each request by `Ref`. `ToolValue` is `#{content := [Content], is_error := boolean(), structured_content => JsonObjectOrNull}`. A session error can be `session_closed`, `session_unavailable`, `deadline`, `{protocol_error, IntegerCode}`, `invalid_result` or `adapter_failed`. Conversion reports `{invalid_mcp_value, Reason}` or `{unsupported_mcp_value, Reason}`. A cancellation report has `#{reason := Reason, cleanup := confirmed | unconfirmed}`. The relay waits for a result according to the invocation deadline, which can be `infinity`. If it sends a cancellation after an explicit cancel, deadline expiry or owner death, it waits up to five seconds for confirmation of local cleanup. Confirmation applies to the invocation. The application still owns the session and determines what its transport can cancel remotely.

| Helper | Input and result |
|---|---|
| `anthropic_mcp:definition/1` | A runnable tool to its wire definition map, without the adapter binding. |
| `anthropic_mcp:mcp_content/1,2` | Text, supported image or embedded resource to `{ok, Block}`. Audio and resource links return an unsupported-value error. |
| `anthropic_mcp:mcp_message/1,2` | `#{role := Role, content := Content}` to `{ok, #{role := Role, content := [Block]}}`. |
| `anthropic_mcp:mcp_resource_to_content/1,2` | `#{contents := Resources}` to the first supported resource's projected block, or a conversion error. A malformed first supported resource fails. |
| `anthropic_mcp:mcp_resource_to_file/1` | The first resource to `{ok, #{bytes := Binary}}` with optional filename and media type. No file is written. |
| `anthropic_mcp:tool_result/1` | Error results return `{error, {tool_error, Blocks}}`. Success gives `{ok, Blocks}` when ordinary content is present, or `{ok, JsonText}` for a structured-only object. |

Content maps use `#{type => text, text => Binary}`, `#{type => image, mime_type => Mime, data => Base64}` or `#{type => resource, resource => Resource}`. A resource has a binary `uri`, optional `mime_type` and one of `text` or `blob` (base64). Content projection accepts JPEG, PNG, GIF and WebP, PDF resources and UTF-8 text resources (`text/*` or unspecified MIME). Image and PDF base64 is passed through. Optional `#{cache_control => #{type := Binary, ttl => Binary}}` applies to projected content. Omit it or use `null` to leave it absent.

### Local Bash session

`anthropic_shell:open/1` requires a binary `workdir` and starts Bash only when called. Provide an explicit binary-to-binary `environment` map to add variables to the shell environment. The default command timeout is 295000 milliseconds and the default retained output limit is 262144 bytes. Both accept positive integers. The creating process calls `run/2` serially with `#{command => Command}` and can supply a shorter absolute monotonic `deadline`. The result contains `output`, `truncated` and `exit_code`. A timeout reports partial output and an independent cleanup result. `cleanup => confirmed` means the SDK observed the owned Bash process exit. `restart/1` creates a new Bash process from the original options. `close/1` confirms Bash exit or returns `{error, cleanup_timeout}`.

User commands read EOF from standard input by default. Use an explicit redirection to supply input. Changes to the command's standard descriptors are scoped to that command. Working directory and variables persist.

Execute only commands the application trusts. Bash uses the BEAM account's permissions. Its working directory provides no isolation. Detached descendant processes can outlive the session.

`anthropic_client_beta_messages_batches` exposes `create`, `retrieve`, `list`, `cancel`, `delete` and `results` in arities 2 and 3. Member calls take a Params map containing `message_batch_id`. For `results`, the preliminary lookup uses Client defaults and the named workspace. Per-call beta headers and query overrides apply to the download. Both hops share the same total deadline and only the download supplies returned metadata.

## Message batches

The `anthropic_client_messages_batches` module sends many Messages requests at once for asynchronous processing. It is the equivalent of `client.messages.batches` in the [Python SDK](PYTHON-ERLANG-API-MAPPING.md#message-batches). See the [batch processing guide](https://platform.claude.com/docs/en/build-with-claude/batch-processing).

The flow is create, poll, collect:

1. `create/2` sends the requests. Processing begins immediately.
2. `retrieve/2` returns the batch. Poll it until `processing_status` is `<<"ended">>`.
3. `results/2` returns one result per request.

```erlang
{ok, Client} = anthropic_client:new(),
{ok, #{<<"id">> := BatchId}} = anthropic_client_messages_batches:create(Client, #{
    requests => [
        #{custom_id => <<"my-first-request">>,
          params => #{model => <<"claude-haiku-4-5-20251001">>,
                      max_tokens => 1024,
                      messages => [#{role => <<"user">>, content => <<"Hello, world">>}]}},
        #{custom_id => <<"my-second-request">>,
          params => #{model => <<"claude-haiku-4-5-20251001">>,
                      max_tokens => 1024,
                      messages => [#{role => <<"user">>, content => <<"Hi again, friend">>}]}}
    ]
}),
%% ... later, once processing_status is <<"ended">>:
{ok, Results} = anthropic_client_messages_batches:results(Client, BatchId),
[io:format("~s: ~p~n", [Id, Message])
 || #{<<"custom_id">> := Id,
      <<"result">> := #{<<"type">> := <<"succeeded">>, <<"message">> := Message}} <- Results].
```

### Stable and beta Batch arguments

| Operation | `anthropic_client_messages_batches` | `anthropic_client_beta_messages_batches` |
|---|---|---|
| `create/2,3` and `list/2,3` | Params map, optional final Options map. Stable also has `list/1`. | Params map, optional final Options map. |
| `retrieve/2,3`, `cancel/2,3`, `delete/2,3`, `results/2,3` | Binary batch ID, optional final Options map. | `#{message_batch_id := BinaryId}` with optional named fields, then optional Options map. |

### Limits

| Limit | Value |
|-------|-------|
| Requests per batch | 100,000, or 256 MB, whichever is reached first. |
| Processing time | A batch ends when every request is done, or after 24 hours. Requests not done by then are `expired`. |
| Results | Available for 29 days after the batch was created. |
| `max_tokens` | At least `1` in every request. |

### Requests

Batch operations inherit the Client credentials, timeouts and TLS settings. Only Batch creation sends the configured `anthropic-user-profile-id`. A results request uses same-origin validation before sending credentials.

| Function | Method and URL |
|----------|----------------|
| `create/2` | `POST` `base_url` + `/v1/messages/batches` |
| `retrieve/2` | `GET` `base_url` + `/v1/messages/batches/{message_batch_id}` |
| `list/1`, `list/2` | `GET` `base_url` + `/v1/messages/batches`, with the query of [`list/2`](#anthropic_client_messages_batcheslist2) |
| `cancel/2` | `POST` `base_url` + `/v1/messages/batches/{message_batch_id}/cancel`, body `{}` |
| `delete/2` | `DELETE` `base_url` + `/v1/messages/batches/{message_batch_id}` |
| `results/2` | Retrieve the batch, then `GET` its expanded, same-origin `results_url` |

`message_batch_id` is a nonempty UTF-8 binary. The SDK percent-encodes slash and literal percent so the ID occupies one URI segment. Dot segments, escaped dot segments and semicolon-prefixed segments return `{error, {invalid_option, path}}` before sending the affected request. Empty IDs keep the existing ID validation error.

`anthropic_path:path_template/2` takes a binary template and atom-keyed bindings with nonempty UTF-8 binary values. Path and query placeholders use different RFC 3986 encoding rules. In the query, values encode ampersand and equals so each binding stays within one value. The helper returns `{ok, Target}` or `{error, invalid_template | invalid_bindings | invalid_segment | {missing_binding, Name}}`, where `Name` is a binary. The helper rejects URI fragments, user info, network-path references and placeholders in the authority. The transport still checks the target origin.

### Common return values

| Result | When |
|--------|------|
| `{error, {http_error, Error}}` | The API answered with a status that is not 2xx. See [HTTP errors](#http-errors). |
| `{error, Reason}` | The request did not get an answer, for example a refused connection or a timeout. `Reason` is the transport error. |
| `{error, <<"Expected a non-empty binary value for message_batch_id but received ...">>}` | `MessageBatchId` is not a non-empty binary. No request is sent. |

The functions return these results and do not raise for them.

### Batch object

`create/2`, `retrieve/2` and `cancel/2` return a batch, and `list/2` returns `{ok, PageMap}` with the batches in `<<"data">>`. A batch is a map with binary keys:

| Key | Type | Description |
|-----|------|-------------|
| `id` | `binary()` | Batch ID, for example `<<"msgbatch_01Q7rXk2WmNa9TfBv3LcYpHd">>`. |
| `type` | `binary()` | Always `<<"message_batch">>`. |
| `processing_status` | `binary()` | `<<"in_progress">>`, `<<"canceling">>` or `<<"ended">>`. |
| `request_counts` | `map()` | Number of requests in each state: `processing`, `succeeded`, `errored`, `canceled`, `expired`. Requests stay in `processing` until the whole batch ends. The sum is the number of requests in the batch. |
| `created_at` | `binary()` | RFC 3339 time the batch was created. |
| `expires_at` | `binary()` | RFC 3339 time processing stops, 24 hours after creation. |
| `ended_at` | `binary()` \| `null` | RFC 3339 time processing ended. |
| `cancel_initiated_at` | `binary()` \| `null` | RFC 3339 time `cancel/2` was called. |
| `archived_at` | `binary()` \| `null` | RFC 3339 time the results became unavailable. |
| `results_url` | `binary()` \| `null` | URL of the `.jsonl` results file. Set only once processing has ended. |

Example of a batch that has ended:

```erlang
#{<<"id">> => <<"msgbatch_01Q7rXk2WmNa9TfBv3LcYpHd">>,
  <<"type">> => <<"message_batch">>,
  <<"processing_status">> => <<"ended">>,
  <<"request_counts">> => #{<<"processing">> => 0, <<"succeeded">> => 1,
                            <<"errored">> => 1, <<"canceled">> => 0,
                            <<"expired">> => 0},
  <<"created_at">> => <<"2026-11-15T11:19:00.212387+00:00">>,
  <<"expires_at">> => <<"2026-11-16T11:19:00.212387+00:00">>,
  <<"ended_at">> => <<"2026-11-15T11:20:56.807110+00:00">>,
  <<"cancel_initiated_at">> => null,
  <<"archived_at">> => null,
  <<"results_url">> => <<"https://api.anthropic.com/v1/messages/batches/msgbatch_01Q7rXk2WmNa9TfBv3LcYpHd/results">>}
```

## `anthropic_client_messages_batches:create/2`

```erlang
-spec create(Client :: anthropic_client:client(), Params :: create_params()) ->
    {ok, #{binary() => json:decode_value()}} | {error, term()}.
```

Creates a batch. It sends `POST /v1/messages/batches` with `Params` as the JSON body and returns the new batch, with `processing_status` `<<"in_progress">>`.

The Python SDK equivalent is `client.messages.batches.create`.

### Params

| Key | Type | Required | Description |
|-----|------|----------|-------------|
| `requests` | `[batch_request()]`, non-empty | yes | The requests of the batch. |

Each `batch_request()` is a map:

| Key | Type | Required | Description |
|-----|------|----------|-------------|
| `custom_id` | `binary()` | yes | 1 to 64 letters, digits, `-` or `_`, unique within the batch. It identifies the request in the results. |
| `params` | `message_params()` | yes | The same params as [`anthropic_client_messages:create/2`](#params). |

`params` are checked by the API only while the batch is processed: a request the Messages API would refuse is accepted here and ends as `errored` in the results.

`create/2` sets `max_retries => 0`. Use `create/3` to inherit the Client retry count or override it for this operation. A retry may create another batch if the first request reached the service.

### Return values

| Result | When |
|--------|------|
| `{ok, Batch}` | The batch was created. See [Batch object](#batch-object). |
| `{error, <<"Missed required field for message batches API. Please provide non-empty requests.">>}` | `Params` has no `requests` key, or it is `[]`. No request is sent. |

See also [Common return values](#common-return-values).

## `anthropic_client_messages_batches:retrieve/2`

```erlang
-spec retrieve(Client :: anthropic_client:client(), MessageBatchId :: binary()) ->
    {ok, #{binary() => json:decode_value()}} | {error, term()}.
```

Returns the batch. The request is idempotent, so it is the one to poll for completion. The Python SDK equivalent is `client.messages.batches.retrieve`.

```erlang
wait(Client, BatchId) ->
    case anthropic_client_messages_batches:retrieve(Client, BatchId) of
        {ok, #{<<"processing_status">> := <<"ended">>} = Batch} ->
            {ok, Batch};
        {ok, _} ->
            timer:sleep(60000),
            wait(Client, BatchId);
        Error ->
            Error
    end.
```

`{ok, Batch}` is a [Batch object](#batch-object). See also [Common return values](#common-return-values).

## `anthropic_client_messages_batches:list/2`

```erlang
-spec list(Client :: anthropic_client:client()) ->
    {ok, #{binary() => json:decode_value()}} | {error, term()}.
-spec list(Client :: anthropic_client:client(), Params :: list_params()) ->
    {ok, #{binary() => json:decode_value()}} | {error, term()}.
```

Returns one page of batches, the most recently created first. `list/1` is `list(Client, #{})`. The Python SDK equivalent is `client.messages.batches.list`; it returns one page and does not fetch the next ones by itself.

### Params

All keys are optional and are sent as the query of the URL.

| Key | Type | Description |
|-----|------|-------------|
| `limit` | `1..1000` | Number of batches per page. The API default is `20`. |
| `after_id` | `binary()` | Returns the page right after this batch. |
| `before_id` | `binary()` | Returns the page right before this batch. |

### Response

`Page` is a map with binary keys:

| Key | Type | Description |
|-----|------|-------------|
| `data` | `[Batch]` | The batches, see [Batch object](#batch-object). |
| `has_more` | `boolean()` | `true` when there are more batches after this page. |
| `first_id` | `binary()` \| `null` | ID of the first batch, the `before_id` of the previous page. |
| `last_id` | `binary()` \| `null` | ID of the last batch, the `after_id` of the next page. |

Read every page:

```erlang
all(Client, Params, Acc) ->
    case anthropic_client_messages_batches:list(Client, Params) of
        {ok, #{<<"data">> := Data, <<"has_more">> := true, <<"last_id">> := LastId}} ->
            all(Client, Params#{after_id => LastId}, Acc ++ Data);
        {ok, #{<<"data">> := Data}} ->
            {ok, Acc ++ Data};
        Error ->
            Error
    end.
```

See also [Common return values](#common-return-values).

## `anthropic_client_messages_batches:cancel/2`

```erlang
-spec cancel(Client :: anthropic_client:client(), MessageBatchId :: binary()) ->
    {ok, #{binary() => json:decode_value()}} | {error, term()}.
```

Cancels a batch that has not ended. The Python SDK equivalent is `client.messages.batches.cancel`.

The batch moves to `processing_status` `<<"canceling">>` and `cancel_initiated_at` is set. Requests already in progress may still complete, so the results can mix `canceled` and `succeeded` requests. The batch then ends like any other.

`{ok, Batch}` is a [Batch object](#batch-object). See also [Common return values](#common-return-values).

## `anthropic_client_messages_batches:delete/2`

```erlang
-spec delete(Client :: anthropic_client:client(), MessageBatchId :: binary()) ->
    {ok, #{binary() => json:decode_value()}} | {error, term()}.
```

Deletes a batch and its results. Only a batch that has ended can be deleted; cancel an in-progress batch first. The Python SDK equivalent is `client.messages.batches.delete`.

```erlang
{ok, #{<<"id">> => <<"msgbatch_01Q7rXk2WmNa9TfBv3LcYpHd">>,
       <<"type">> => <<"message_batch_deleted">>}} =
    anthropic_client_messages_batches:delete(Client, <<"msgbatch_01Q7rXk2WmNa9TfBv3LcYpHd">>).
```

A batch that was deleted gives a 404 `not_found_error` afterwards. See also [Common return values](#common-return-values).

## `anthropic_client_messages_batches:results/2`

```erlang
-spec results(Client :: anthropic_client:client(), MessageBatchId :: binary()) ->
    {ok, [#{binary() => json:decode_value()}]} | {error, term()}.
```

Returns the results of a batch that has ended. The Python SDK equivalent is `client.messages.batches.results`.

The SDK retrieves the batch first, expands any `{message_batch_id}` in `results_url`, then downloads the JSONL. A relative URL resolves under the Client base path. An absolute URL must match the Client scheme, host and effective port. Cross-origin URLs are rejected before the second GET. Redirects are not followed. The response is held in memory and each JSONL record becomes a map.

Results are not in the order of the requests; match them by `custom_id`.

### Response

Each result is a map with binary keys:

| Key | Type | Description |
|-----|------|-------------|
| `custom_id` | `binary()` | The `custom_id` of the request. |
| `result` | `map()` | The outcome, by its `type`, see below. |

| `type` of `result` | Other keys | Description |
|--------------------|------------|-------------|
| `<<"succeeded">>` | `message` | The request succeeded. `message` is the same map as the [Response](#response) of `anthropic_client_messages:create/2`. |
| `<<"errored">>` | `error` | The request failed and is not billed. `error` is the error body, as `body` in [HTTP errors](#http-errors). An `invalid_request_error` needs a fixed request; other types can be retried. |
| `<<"canceled">>` | | The batch was canceled before the request ran. Not billed. |
| `<<"expired">>` | | The batch reached its 24-hour limit before the request ran. Not billed. |

Example of the results of a batch with one valid request and one without `max_tokens`:

```erlang
{ok, [#{<<"custom_id">> => <<"my-first-request">>,
        <<"result">> => #{<<"type">> => <<"succeeded">>,
                          <<"message">> => #{<<"id">> => <<"msg_011CaB7xQ9mKp2LrT5vWnYhE">>,
                                             <<"type">> => <<"message">>,
                                             <<"role">> => <<"assistant">>,
                                             <<"content">> => [#{<<"type">> => <<"text">>,
                                                                 <<"text">> => <<"Hello! How can I help you today?">>}],
                                             <<"stop_reason">> => <<"end_turn">>,
                                             ...}}},
      #{<<"custom_id">> => <<"my-second-request">>,
        <<"result">> => #{<<"type">> => <<"errored">>,
                          <<"error">> => #{<<"type">> => <<"error">>,
                                           <<"error">> => #{<<"type">> => <<"invalid_request_error">>,
                                                            <<"message">> => <<"max_tokens: Field required">>,
                                                            <<"details">> => null},
                                           <<"request_id">> => null}}}]}
```

### Return values

| Result | When |
|--------|------|
| `{ok, Results}` | The batch has ended. `Results` is the list described in [Response](#response-2). |
| `{error, <<"No results_url for the given batch; has it finished processing? in_progress">>}` | The batch has not ended, its `results_url` is `null`. The status is at the end of the message. The file is not requested. |
| `{error, {invalid_jsonl, Reason}}` | A line of the file is not JSON. |

See also [Common return values](#common-return-values).

## Field presence in requests

Leave a map key absent to inherit an applicable client option or leave a JSON field unspecified. An explicit `null` is a JSON value and a typed descriptor must permit it. The values `false`, `0` and `<<>>` are present.

In ordered query and header entries, `value => omit` removes the inherited entry. Header matching is case-insensitive. Protected authentication and protocol headers retain their separate validation rules.

In `anthropic_serialization:serialize/3`, the atom `omit` removes object entries before validation, including entries in nested objects. Omission of a required field produces a `missing` error in strict mode. The marker is rejected as an array element or an entire JSON value. Use absence for Python's `NotGiven` concept. For a generic JSON request without a descriptor, send JSON values with the unwanted map keys already removed.

### Model projection options

`anthropic_model:construct/3` takes a binary descriptor ID, a JSON-compatible value and `#{validation => tolerant | strict}`. The options map is required; `#{}` selects the default, `tolerant`. The result is `{ok, Model}` with an opaque `anthropic_model:model()`, or `{error, ModelError}`. `ModelError` can be `{model_error, #{descriptor := Id, path := Path, reason := Reason}}` or a `{schema_error, Details}` for descriptor or graph failures. Paths use binary keys and zero-based array indices. Validation can report `missing`, `invalid_type`, `null_not_allowed`, alias collisions or discriminator errors.

`anthropic_model:construct/3` has strict and tolerant modes. Strict mode validates declared field types and rejects simultaneous canonical and wire-alias keys for one field. Tolerant mode preserves suitable JSON values even when they do not match a declared type. For example, a JSON string containing digits stays a string. `fields_set/1` lists canonical descriptor fields supplied in the input. An allowed unknown field may appear in the projection without appearing in `fields_set/1`.

Strict validation also enforces numeric ranges, string lengths and declared list bounds where the descriptor defines them. A nullable field accepts JSON null as a present value. An absent field can have a response default and remain outside `fields_set/1`. Serializing an absent request field leaves service defaults to the server.

For a base64 image or PDF source, pass the already encoded binary in `data`. The projection treats it as a JSON string. File and stream uploads use the explicit [multipart source interface](#multipart-requests).

The tool input-schema projections validate declared JSON Schema members and preserve additional JSON keywords such as `additionalProperties`. Strict projection requires `type` to be `object` for these tool schemas. The pinned Python input annotation also admits a general dictionary.

Use the qualified descriptor ID in the mapping for SDK names reused across resource namespaces. A query projection validates a JSON-compatible map before it is passed to the ordered query serializer.

Some operation descriptors group request arguments that belong to different parts of the HTTP request. Constructing the model validates the full input map. Use `#{location => body}` or `#{location => query}` to select that part when serializing. Resource header and path arguments stay in the model and are handled separately by the resource call.

For an operation that takes one argument as the entire request body, such as a bundle target, body serialization returns that argument directly. Multipart descriptors expose binary-part names and cardinality for schema inspection. Send bytes, files or producers as ordered `multipart` parts through `anthropic_client:request/2`. JSON projection of a multipart descriptor returns `invalid_option`.

The stable and beta Messages create projections distinguish streaming from non-streaming input. A streaming projection requires `<<"stream">> => true` on the wire, while a non-streaming projection accepts an omitted flag or `false`. Batch create projections validate each nested message as non-streaming. Top-level location selection keeps resource headers separate and leaves the nested batch request body intact.

Some conversation-history blocks fit both a request block and a response block. Strict projection reports `ambiguous_union` at the block's index. Tolerant projection can preserve the original JSON for replay.

The parsed text descriptors can track a supplied JSON-compatible `parsed_output` as a local field. Model dumps and generated wire schemas exclude it. These projections do not run a user-defined parser or create Python objects.

The beta parse request projection accepts an explicit JSON Schema format object as a local option. When constructing a generic HTTP request, place the format in `output_config.format` yourself. The descriptor validates presence and shape without performing the resource-level format merge.

Use `by_alias`, `include`, `exclude`, `exclude_defaults`, `exclude_unset` and `exclude_none` to control model dumps. Nested selectors use canonical field names or zero-based list indices. The output always contains native JSON-compatible values. Python dump options such as `mode` and `indent` are rejected with `invalid_option`. Computed Python fields and arbitrary Pydantic validators are outside the native descriptor interface. `date` and `date-time` descriptor formats retain their annotations in structured output schemas. Model values keep their original UTF-8 binary representation. Strict model construction checks that a `date-time` string contains a valid calendar date and, if present, a valid time and offset. The SDK keeps the original string, including the offset and fractional seconds. Base64 data stays encoded until explicitly decoded by a consumer.

`model_dump_json/2` produces compact UTF-8 JSON. Object key order and indentation can differ from Python output.

| Call | Output and defaults |
|---|---|
| `anthropic_model:fields_set/1` | List of explicitly supplied canonical root fields; `[]` for a scalar or array root. |
| `anthropic_model:model_dump/2` | `{ok, JsonValue}`. With `#{}`, emits canonical names and includes defaults. |
| `anthropic_model:to_map/2` | `{ok, JsonValue}`, which can also be a scalar or array. Defaults to `by_alias => true, exclude_unset => true`. |
| `anthropic_model:model_dump_json/2`, `anthropic_model:to_json/2` | `{ok, Utf8Binary}`, with the corresponding dump or wire options. |
| `anthropic_serialization:serialize/3` | Takes an ID, input and `#{location := body \| query, validation => strict \| tolerant}`. Returns `{ok, JsonValue}` for the selected location; validation defaults to `strict`. Pass query outputs to the ordered query interface explicitly. |
| `anthropic_serialization:transform_schema/1` | Accepts a binary descriptor ID or a binary-keyed JSON Schema object. Returns `{ok, SchemaObject}` or `{error, {schema_error, Details}}`. It transforms structural children for structured output, including object properties and supported combinators. It rejects invalid schemas and applies graph/tree bounds. It does not parse model instances or send requests. |

Dump and serialization failures return `{error, ModelError}`. Dump flags are booleans. The `include` and `exclude` maps accept `true` or another selector as the value of each canonical key or index. With `model_dump/2`, boolean flags default to `false`. An omitted selector applies no filter.

```erlang
Id = <<"BetaCompactionConfigParam">>,
Input = #{<<"type">> => <<"summarize">>, <<"instructions">> => null},
{ok, Model} = anthropic_model:construct(Id, Input, #{}),
true = lists:member(<<"instructions">>, anthropic_model:fields_set(Model)),
{ok, Input} = anthropic_model:model_dump(Model, #{exclude_unset => true}),
{ok, Input} = anthropic_serialization:serialize(Id, Input, #{location => body}),
{ok, _Schema} = anthropic_serialization:transform_schema(Id).
```

The descriptor accepts an omitted instruction or explicit JSON null. Strict validation applies the pinned OpenAPI limit of 16,384 Unicode code points to a string instruction. The corresponding Python TypedDict declares an optional string and does not enforce the length.

## Generic Raw and Body responses

Use the generic Client methods for HTTP representations. For `anthropic_client:request/2`, supply a request map with `#{method := get | delete | post | put | patch, path := binary()}`. For `anthropic_client:get/2`, `delete/2`, `post/2`, `put/2` and `patch/2`, the method comes from the function and the map requires `path`. With no `body` key the request has no body. Non-GET requests can supply `#{json => Value}`, `#{bytes => Binary}` or [multipart parts](#multipart-requests) as the body. Optional `query` and `headers` are ordered name/value maps and inherit Client defaults. `timeout` overrides supplied Client timeout fields. `max_retries` overrides the Client retry count; the SDK default is two. `extra_json` overlays binary-keyed fields on a non-GET JSON object (or creates one with no body supplied). `idempotency_key` is a compatibility option with no wire effect. `follow_redirects` defaults to `false` and rejects `true`.

| Request `mode` | Success |
|---|---|
| `parsed` (default) | `{ok, Value}`, where `Value` is a decoded JSON object. |
| `with_metadata` | `{ok, #{value := Value, metadata := Metadata}}`. |
| `raw` | `{ok, Response}`, an `anthropic_response:response()`. The entity is buffered and the lease released before success. |
| `lazy` | `{ok, Body}`, an `anthropic_body:body()` owned by the calling process. Handoff follows receipt of response headers. |

Request failures return `{error, Reason}`. Invalid options return `{error, {invalid_option, Field}}`; HTTP failures use the [HTTP error shape](#http-errors). Entity failures can carry a separate failure and cleanup outcome. Raw and lazy accept identity content encoding; other encodings are rejected. The buffered injected transport adapter does not offer lazy mode or multipart uploads. The Messages SSE helpers and resource-level Batches methods keep their own documented modes.

### Raw Response

- `anthropic_response:metadata/1` returns `#{status := Status, headers := Headers}` with optional binary `request_id`, binary `workspace_id` and `protocol => http | http2` when observed. Headers are an ordered list of `#{name := binary(), value := binary()}` maps. Repeated headers remain separate entries.
- `anthropic_response:body/1` returns the original entity binary.
- `anthropic_response:parse/2` returns `{ok, Value, UpdatedResponse}` or `{error, {response_error, #{reason := Reason, metadata := Metadata, body := Bytes}}}`. Targets are `bytes` (unchanged binary), `text` (valid UTF-8 binary), `json` (a decoded JSON value), and `#{descriptor := Id, validation => tolerant | strict}` (an opaque model, default `tolerant`). Reasons include `invalid_utf8`, `invalid_json`, `invalid_target` and `{validation, ModelError}`.

Keep `UpdatedResponse` to reuse the single cached target and value. The cache key includes the validation mode for model targets. If a value exceeds the cache budget, parsing succeeds without caching it. Alternate targets can replace the cache. A failed parse leaves the original Response usable for another target and does not perform I/O.

Use Models list to inspect a real buffered response. This function borrows its Client.

```erlang
-module(models_raw_guide).
-export([run/1]).

run(Client) ->
    {ok, Raw} = anthropic_client_models:list(Client, #{limit => 2}, #{mode => raw}),
    #{status := 200} = anthropic_response:metadata(Raw),
    {ok, Decoded, Updated} = anthropic_response:parse(Raw, json),
    {Decoded, Updated}.
```

### Lazy Body

| Call | Result |
|---|---|
| `anthropic_body:metadata/1` | Observed metadata, in the same shape as for a raw Response. |
| `anthropic_body:read/2` | `{ok, Bytes, NextBody}`, `eof`, or `{error, BodyError}`. Pass `default` or a maximum chunk size of 1–65,536 bytes. |
| `anthropic_body:buffer/1` | `{ok, Response}` or `{error, BodyError}`. Requires an untouched Body and collects it under the buffer and bulk time limits. |
| `anthropic_body:close/1` | `ok` when release is confirmed, or `{error, BodyError}`. Safe after successful EOF or close. |
| `anthropic_body:fold_jsonl/3` | `{ok, Acc}` or `{error, {jsonl_error, Details}}`. Pulls records with `fun(Value, Acc) -> {cont, Acc1} \| {halt, Acc1}`; halt closes the Body. |

Operate from the owner process and pass only `NextBody` to the next read. Older cursors cannot replay bytes. EOF ends consumption; closing early discards unread bytes. Owner death cancels the operation. Request `timeout.total_ms` governs through handoff. Consumption then uses the Body read timeout and, for bulk operations, a separate bulk deadline. There is no automatic retry after handoff.

`BodyError` is `{body_error, #{reason := Reason, partial := Bytes, bytes_consumed := Count, cleanup := Cleanup}}` with optional observed `metadata`. Reasons include `stale_body`, `body_consumed`, `body_closed`, `invalid_body_owner`, `body_limit`, `timeout` and `cleanup_timeout`. A driver's failure can be reported as `{transport, Reason}`. `partial` holds available bytes for the failing operation, such as the collected prefix on buffer failure. The cleanup value is `confirmed`, `pending` or `unconfirmed`. Check it independently of the reason; a failed precondition can leave the Body open. JSONL error details include one-based `line`, `reason`, `partial => #{acc, records_delivered, bytes}` and `cleanup`.

Buffer and parse a Models list Body from its owner process.

```erlang
-module(models_body_guide).
-export([run/1]).

run(Client) ->
    {ok, Body} = anthropic_client_models:list(Client, #{limit => 2}, #{mode => lazy}),
    Buffered = anthropic_body:buffer(Body),
    ok = anthropic_body:close(Body),
    {ok, Raw} = Buffered,
    anthropic_response:parse(Raw, json).
```

To save a download, `anthropic_body:write_to_file/3` takes the Body, a destination and `#{overwrite => boolean(), total_ms => Milliseconds}`. Both options are optional. It writes to a temporary sibling and publishes the completed file after cleanup, refusing an existing destination by default. `overwrite => true` opts into atomic replacement. Success returns `{ok, #{path := Path, bytes_written := Count}}`. `anthropic_body:write_to_sink/2` accepts `#{ownership := owned | borrowed, write := Write, cancel := Cancel, close => Close}` and returns `{ok, #{bytes_written := Count}}`. `Write(Bytes, Context)` and `Cancel(Context)`/ `Close(Context)` return `ok | {error, atom()}`. Context contains `max_bytes`, `deadline_ms` (absolute monotonic milliseconds) and `cancelled` (zero-argument function). An owned sink requires `close`; a borrowed sink remains the caller's responsibility. Both functions can return `{error, {sink_error, #{reason := Reason, partial := #{bytes_written := Count}, cleanup := confirmed | unconfirmed}}}` with optional `partial_path` for a file.

### Body and upload limits

Use `body_limits` in Client options, or `limits` in a raw, lazy or multipart request. Each map is optional and accepts the following integer keys. Unknown keys and out-of-range values are rejected. Per key, request limits override Client limits and SDK defaults. A per-read size changes that pull only. Supplying `limits` with ordinary buffered JSON is invalid. These keys leave the Client pool defaults unchanged.

| Key | Inclusive range | Default | Applies to |
|---|---:|---:|---|
| `chunk_bytes` | 1,024–65,536 | 65,536 (64 KiB) | Default Body pull size. |
| `max_buffer_bytes` | 65,536–33,554,432 | 8,388,608 (8 MiB) | Raw Response collection and Body buffering. |
| `max_cache_bytes` | 0–8,388,608 | 2,097,152 (2 MiB) | One parsed Response value, measured by Erlang external term size; zero disables caching. |
| `max_jsonl_line_bytes` | 1,024–4,194,304 | 1,048,576 (1 MiB) | Each line accumulated by the lazy JSONL reader. |
| `max_multipart_bytes` | 1–134,217,728 | 33,554,432 (32 MiB) | Encoded request, including framing, metadata and data, per attempt. |
| `bulk_total_ms` | 1–4,294,967,295 | 300,000 | Bulk buffering, JSONL and sinks. File sink `total_ms` can override it with the same range. |

The SDK gates pending entity delivery at 256 KiB and 32 entries, separately from the size returned by `read/2`. Transient allocations in Gun, TLS and the kernel fall outside those SDK bounds. A processed Gun command does not establish how much outbound HTTP/2 data the peer has credited or received.

## Generic Page

`anthropic_client:get_api_list/2` fetches the first page and returns `{ok, Page}` or `{error, PageError}`. Its second argument is `#{request := Request, kind := Kind, items => ItemMode}`. `Request` is a generic GET or POST request map with `method` and `path`; omit `body` or use a JSON object with POST. Omit `mode` or use `parsed` or `with_metadata`. The SDK captures metadata for both. The response must have a JSON `data` list. `ItemMode` defaults to `parsed` (native JSON), or use `#{descriptor := Id, validation => tolerant | strict}` for per-item projections (default `tolerant`).

| `kind` | Continuation | Additional stop conditions |
|---|---|---|
| `cursor` | `last_id` → `after_id`; with a nonempty `before_id` in the current target, `first_id` → `before_id`. | `has_more: false` |
| `token` | `next_page` → `page_token`. | `has_more: false` or empty `data` |
| `page_cursor` | `next_page` → `page`. | No additional condition. |
| `bidirectional` | `next_page` → `page`; direction is encoded by the cursor. | No additional condition. |
| `report` | `next_page` → `page`. | `has_more: false` |

A missing, null or empty cursor has no continuation. Reuse the same Client view and request options; continuation replaces its query keys and preserves unrelated entries. Built-in policies emit query continuations.

- `anthropic_page:items/1` and `anthropic_page:metadata/1` return the observed items and metadata. `has_next_page/1` returns a boolean; `next_page_info/1` returns `{ok, #{query := OrderedPairs}}` or `none`. Info can be present on a terminal page. These accessors perform no I/O.
- `anthropic_page:next/1` returns `{ok, NextPage}`, `eos` for terminal (without a request, including after Client close), or `{error, PageError}`. It performs one explicit fetch. Calling it again on the same immutable snapshot makes another request.
- `anthropic_page:fold_pages/3` takes the initial Page, a map `#{'fun' := Fun, acc := Initial}` and `#{max_pages => N, max_items => M}`. `Fun(Page, Acc)` returns `{cont, Acc1}` or `{halt, Acc1}`. The default budgets are 1,000 pages (including the first) and 100,000 items; either accepts an explicit integer in 1–4,294,967,295. The fold checks budgets and repeated continuations and returns `{ok, Acc}` or `{error, {page_fold_error, #{reason := Reason, pages := N, items := M, acc := Partial}}}`. The reason is a `PageError` or `callback_failed`.

`PageError` is `{page_error, #{reason := Reason}}` with optional observed `metadata`. Reasons include `invalid_page`, `invalid_continuation`, `client_closed`, `{dispatch, Reason}`, and the fold's `cycle`, `page_limit` and `item_limit`. `Batches.list` still returns one decoded map.

Count models across a bounded number of pages.

```erlang
-module(models_page_guide).
-export([run/1]).

run(Client) ->
    {ok, First} = anthropic_client_models:list(Client, #{limit => 2}, #{mode => page}),
    Count = fun(Page, Acc) -> {cont, Acc + length(anthropic_page:items(Page))} end,
    anthropic_page:fold_pages(First, #{'fun' => Count, acc => 0}, #{max_pages => 10}).
```

## Multipart requests

The generic Client sends a nonempty ordered list of `anthropic_multipart:part()` values as `body => #{multipart => Parts}` on a non-GET request. Each part requires binary `name` and exactly one `source` variant:

| Source | Meaning |
|---|---|
| `#{bytes => Binary}` | In-memory binary, replayable. |
| `#{file => Path}` | Open a file path (binary or filename string). The SDK owns the descriptor, checks its identity and resets it for replay. It does not reopen a replaced pathname. |
| `#{producer => Producer}` | Use explicit read and lifecycle callbacks. |

Optional part fields are binary basename `filename`, binary `content_type` and `headers => [#{name := binary(), value := binary()}]`. Omit fields you do not need. The SDK generates the boundary and top-level Content-Type. Part metadata rejects unsafe path/control characters and reserved framing headers; the encoded head is limited to 8,192 bytes.

`Producer` requires `ownership => owned | borrowed`, `replay => never | rewind`, `read => Read`, and `cancel => Cancel`. Optional `size` is a non-negative byte count checked against actual output. `rewind => Rewind` is required with `replay => rewind`; `close => Close` is required for `owned`. `Read(Context)` returns `{ok, Bytes}` (nonempty, at most `max_bytes`), `eof`, or `{error, atom()}`. The control callbacks take the same map and return `ok | {error, atom()}`.

The callback context carries zero-based `attempt`, `max_bytes` (up to 65,536, zero for control callbacks), `deadline_ms` (absolute monotonic milliseconds) and a zero-argument `cancelled` predicate for the callback deadline. Callbacks run under monitored cancellation and can execute in different processes. An interrupted attempt calls `cancel`; the SDK closes owned producers on release and never closes borrowed ones. An upload containing a `never` producer disables retries. A replayable producer rewinds before a subsequent attempt; unconfirmed cleanup prevents replay. Producer failures return `{error, {producer_error, #{phase := Phase, reason := Reason, partial := #{bytes_sent := Count}, cleanup := Cleanup}}}`. An early HTTP error can retain its status/body with `upload_cleanup` recorded separately.

The Files resource selects the endpoint and constructs the multipart request. Generic multipart is also available for an explicitly configured custom API.

```erlang
-module(upload_guide).
-export([run/2]).

run(Client, Path) ->
    anthropic_client_files:upload(Client, #{
        file => #{filename => <<"sample.pdf">>, content_type => <<"application/pdf">>,
                  source => #{file => Path}}
    }).
```

## Concurrent Client calls

A Client or any of its immutable views may be shared between Erlang processes. Each process can call the same synchronous MFA and own its own request. Starting parallel calls with `spawn_monitor/1` provides the concurrency commonly obtained with the Python async client.

Give each request a `timeout => #{total_ms => Milliseconds}` and use a separate overall deadline when joining the workers. Match results by reference and handle the monitor's DOWN independently. A lazy Body or stream remains with its request owner. Consume and close it in that process, then send the resulting value to the caller. Owner termination cancels its work. Closing any Client view closes the shared context and confirms cleanup or returns a cleanup error.

See the runnable [concurrent requests example](../examples/README.md#sdkconcurrent_clienterl).

## Stable resource options

Messages and Message Batches accept an optional last options map on the documented three-argument calls. The original calls retain the operation-specific buffered defaults and the existing SSE result when named `stream => true` is passed to Messages create.

| Operation | Additional representation support |
|---|---|
| `anthropic_client_messages:create/3`, `anthropic_client_messages:count_tokens/3` | `mode => raw\|lazy\|with_metadata`; named SSE create uses its raw stream handle in parsed mode. Named SSE cannot use with_metadata. |
| `anthropic_client_messages:parse/2`, `anthropic_client_messages:parse/3` | Structured parsed result, optionally with metadata. |
| `anthropic_client_messages:stream/3` | Owned message stream, opened eagerly. |
| `anthropic_client_messages_batches:create/3`, `retrieve/3`, `cancel/3`, `delete/3` | Resource raw Response, lazy Body or buffered result with metadata. |
| `anthropic_client_messages_batches:list/3` | Raw, lazy, with_metadata or `mode => page` for an immutable cursor Page. |
| `anthropic_client_messages_batches:results/3` | Raw/lazy/with_metadata for the download hop, or a decoded JSONL list in parsed mode. Fold lazy JSONL with `anthropic_body:fold_jsonl/3`. |

Pass ordered `headers` and `query` maps in lists; explicit resource options override Client and named resource settings. Operation-supported `workspace_id` and `user_profile_id` go to headers. `timeout` uses milliseconds and `max_retries` overrides the Client default on the new calls. `validation => strict` opts into the operation's wire descriptor where present. `mode => raw` returns a bounded Response and `mode => lazy` returns an owned Body. Handle errors and always close a Body after use. These representations expose bytes; parsing them does not implicitly create the Python SSE/JSONL wrapper. Raw/lazy `limits` retain the ranges in [body limits](#body-and-upload-limits).

The Batches results caller retrieves the batch before downloading `results_url`. Only workspace selection and Client defaults apply to the retrieve. Call headers/query and connect/read/retry overrides apply to the download; a total deadline covers both. A caller may override the download's `Accept: application/binary` header. Download metadata refers only to the observed second response. Origin and redirect restrictions still apply.

### Inline base64 sources

Create, count_tokens, parse and stream, including nested Messages in a batch, accept explicit inline data in a base64 source object:

```erlang
#{type => <<"base64">>, media_type => <<"image/png">>, data => #{file => Path}}
#{type => <<"base64">>, media_type => <<"image/png">>, data => #{bytes => RawBytes}}
```

A binary directly in `data` is already encoded. File paths are used only inside an explicit file source. Source preparation happens once after merging body extras, before credentials and network sends. Query options do no file I/O. Only regular files are read. With a file source the SDK owns its read descriptor. Errors expose a field path, budget or I/O reason and cleanup status.

The optional `inline_source_limits` map can be set on the Client, a Client view or a supported resource call, with per-key overrides in that order. `max_source_raw_bytes` and `max_total_raw_bytes` default to 6 MiB each. `max_source_base64_bytes` and `max_total_base64_bytes` default to 8 MiB each. Raw and padded base64 totals are each counted across all explicit sources in one request. Each occurrence charges `4 * ceil(raw_bytes / 3)` base64 bytes. The range is 0–4,294,967,295 bytes per key. Missing or undefined inherits; zero permits empty inputs under that budget. These configurable SDK defaults apply to explicit sources. Ready strings, other JSON and multipart limits are independent.

### Structured Messages and snapshots

`anthropic_client_messages:count_tokens/2` and `count_tokens/3` take `model` and `messages`. The output descriptor is selected by `output_format => #{descriptor => Id}` on count_tokens, parse and stream. A descriptor replaces `output_config.format` while keeping its other keys. Then `extra_json` replaces top-level values, including the entire `output_config`; `omit` removes a key. The selected local parser remains in force for parse and stream. Counts have no local parser. For a user-defined wire JSON Schema, pass the format in Params. For example, add this to a Messages create request:

```erlang
WireParams = Params#{output_config => #{
    format => #{type => <<"json_schema">>, schema => #{
        <<"type">> => <<"object">>,
        <<"properties">> => #{<<"answer">> => #{<<"type">> => <<"string">>}},
        <<"required">> => [<<"answer">>],
        <<"additionalProperties">> => false
    }}
}}.
```

For local projection call `anthropic_client_messages:parse(Client, Params, #{output_format => #{descriptor => Id}})` with an existing descriptor ID. Wire JSON Schema sets the service output format. Local projection validates against a built-in descriptor and has no public runtime descriptor registration API.

A structured result is `#{message := Message, parsed_output := Projections}`. Each projection is `#{index := Index, value := Value}`, where `Index` is the zero-based position in the original content list. A structured_output_error includes that same index, response metadata, cleanup status and an immutable partial result with the original message or observed snapshot and earlier successful projections. No retry follows a local parse failure. On the stream helper, explicit null selects JSON null validation at text block stop; other valid JSON values or non-JSON text then fail. Omitting the option selects no local parser.

`anthropic_stream:metadata/1` and `anthropic_message_stream:metadata/1` expose the opening response. Use `anthropic_message_stream:until_done/1` to drain, or `anthropic_message_stream:get_final_parsed_message/1` to obtain the final structured result. `anthropic_message_stream:parsed_snapshot/1,2` parse the derived text prefix, including an unfinished value string. A tool delta's binary `snapshot` is kept and successful partial JSON appears separately as `parsed_snapshot`. Automatic tool projection and explicit prefix helpers have a configurable `snapshot_limits.max_parse_bytes` (default 1 MiB, 0–4,294,967,295, undefined inherits from the default). The budget applies per parse and leaves stream accumulation and delivery unchanged. Over-budget explicit calls return `{error, snapshot_limit}`.

Final accessors use the [typed stream terminal cache](#rules-for-every-stream).

## Resource exports

The following catalog lists exported operation arities for resource modules. Parameter and result details for each binding are in the [Python to Erlang API mapping](PYTHON-ERLANG-API-MAPPING.md). Resource options and response modes in this reference apply where that operation supports them.

| Module | Operations |
|---|---|
| `anthropic_client_beta_agents` | `archive/2`, `archive/3`, `create/2`, `create/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `update/2`, `update/3` |
| `anthropic_client_beta_agents_versions` | `list/2`, `list/3` |
| `anthropic_client_beta_bedrock_agents` | `archive/2`, `archive/3`, `create/2`, `create/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `update/2`, `update/3` |
| `anthropic_client_beta_bedrock_agents_versions` | `list/2`, `list/3` |
| `anthropic_client_beta_bedrock_memory_stores` | `archive/2`, `archive/3`, `create/2`, `create/3`, `delete/2`, `delete/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `update/2`, `update/3` |
| `anthropic_client_beta_bedrock_memory_stores_memories` | `create/2`, `create/3`, `delete/2`, `delete/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `update/2`, `update/3` |
| `anthropic_client_beta_bedrock_memory_stores_memory_versions` | `list/2`, `list/3`, `redact/2`, `redact/3`, `retrieve/2`, `retrieve/3` |
| `anthropic_client_beta_bedrock_sessions` | `archive/2`, `archive/3`, `create/2`, `create/3`, `delete/2`, `delete/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `update/2`, `update/3` |
| `anthropic_client_beta_bedrock_sessions_events` | `list/2`, `list/3`, `send/2`, `send/3`, `stream/2`, `stream/3` |
| `anthropic_client_beta_bedrock_sessions_threads` | `archive/2`, `archive/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3` |
| `anthropic_client_beta_bedrock_sessions_threads_events` | `list/2`, `list/3`, `stream/2`, `stream/3` |
| `anthropic_client_beta_compliance_review_cases` | `list/2`, `list/3`, `respond/2`, `respond/3`, `retrieve/2`, `retrieve/3` |
| `anthropic_client_beta_compliance_review_items` | `retrieve/2`, `retrieve/3` |
| `anthropic_client_beta_compliance_review_notices` | `list/2`, `list/3` |
| `anthropic_client_beta_deployment_runs` | `list/2`, `list/3`, `retrieve/2`, `retrieve/3` |
| `anthropic_client_beta_deployments` | `archive/2`, `archive/3`, `pause/2`, `pause/3`, `retrieve/2`, `retrieve/3`, `run/2`, `run/3`, `unpause/2`, `unpause/3`, `create/2`, `create/3`, `list/2`, `list/3`, `update/2`, `update/3` |
| `anthropic_client_beta_dreams` | `archive/2`, `archive/3`, `cancel/2`, `cancel/3`, `create/2`, `create/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3` |
| `anthropic_client_beta_environments` | `archive/2`, `archive/3`, `create/2`, `create/3`, `delete/2`, `delete/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `update/2`, `update/3` |
| `anthropic_client_beta_environments_work` | `ack/2`, `ack/3`, `heartbeat/2`, `heartbeat/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `stats/2`, `stats/3`, `stop/2`, `stop/3`, `update/2`, `update/3`, `poll/2`, `poll/3`, `poller/2`, `poller/3`, `worker/2`, `worker/3` |
| `anthropic_client_beta_files` | `list/2`, `list/3`, `retrieve_metadata/2`, `retrieve_metadata/3`, `delete/2`, `delete/3`, `download/2`, `download/3`, `upload/2`, `upload/3` |
| `anthropic_client_beta_memory_stores` | `archive/2`, `archive/3`, `delete/2`, `delete/3`, `retrieve/2`, `retrieve/3`, `create/2`, `create/3`, `update/2`, `update/3`, `list/2`, `list/3` |
| `anthropic_client_beta_memory_stores_memories` | `create/2`, `create/3`, `delete/2`, `delete/3`, `retrieve/2`, `retrieve/3`, `update/2`, `update/3`, `list/2`, `list/3` |
| `anthropic_client_beta_memory_stores_memory_versions` | `redact/2`, `redact/3`, `retrieve/2`, `retrieve/3`, `list/2`, `list/3` |
| `anthropic_client_beta_messages` | `create/2`, `create/3`, `count_tokens/2`, `count_tokens/3`, `parse/2`, `parse/3`, `stream/2`, `stream/3`, `wire_params/1`, `thread/2`, `thread/3`, `tool_runner/2`, `tool_runner/3` |
| `anthropic_client_beta_messages_batches` | `create/2`, `create/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `delete/2`, `delete/3`, `cancel/2`, `cancel/3`, `results/2`, `results/3` |
| `anthropic_client_beta_models` | `list/2`, `list/3`, `retrieve/2`, `retrieve/3` |
| `anthropic_client_beta_organization` | `retrieve/2`, `retrieve/3` |
| `anthropic_client_beta_organization_analytics_apps_chat_projects` | `list/2`, `list/3` |
| `anthropic_client_beta_organization_analytics_artifacts` | `list/2`, `list/3` |
| `anthropic_client_beta_organization_analytics_connectors` | `list/2`, `list/3` |
| `anthropic_client_beta_organization_analytics_cost` | `list/2`, `list/3` |
| `anthropic_client_beta_organization_analytics_cost_report` | `list/2`, `list/3` |
| `anthropic_client_beta_organization_analytics_plugins` | `list/2`, `list/3` |
| `anthropic_client_beta_organization_analytics_projects` | `list/2`, `list/3` |
| `anthropic_client_beta_organization_analytics_skills` | `list/2`, `list/3` |
| `anthropic_client_beta_organization_analytics_summaries` | `list/2`, `list/3` |
| `anthropic_client_beta_organization_analytics_usage` | `list/2`, `list/3` |
| `anthropic_client_beta_organization_analytics_usage_report` | `list/2`, `list/3` |
| `anthropic_client_beta_organization_analytics_user_cost_report` | `list/2`, `list/3` |
| `anthropic_client_beta_organization_analytics_user_usage_report` | `list/2`, `list/3` |
| `anthropic_client_beta_organization_analytics_users` | `list/2`, `list/3` |
| `anthropic_client_beta_organization_api_keys` | `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `update/2`, `update/3` |
| `anthropic_client_beta_organization_claude_code_managed_settings_configuration` | `retrieve/2`, `retrieve/3`, `update/2`, `update/3` |
| `anthropic_client_beta_organization_claude_code_managed_settings_rbac_group_default` | `retrieve/2`, `retrieve/3`, `update/2`, `update/3` |
| `anthropic_client_beta_organization_claude_code_managed_settings_rbac_groups` | `delete/2`, `delete/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `set/2`, `set/3` |
| `anthropic_client_beta_organization_claude_tag_bundles` | `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `update/2`, `update/3` |
| `anthropic_client_beta_organization_claude_tag_bundles_targets` | `delete/2`, `delete/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `create/2`, `create/3` |
| `anthropic_client_beta_organization_claude_tag_slack_channels` | `create/2`, `create/3`, `delete/2`, `delete/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `update/2`, `update/3` |
| `anthropic_client_beta_organization_claude_tag_slack_workspaces` | `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `update/2`, `update/3` |
| `anthropic_client_beta_organization_compliance_settings` | `retrieve/2`, `retrieve/3`, `update/2`, `update/3` |
| `anthropic_client_beta_organization_external_keys` | `delete/2`, `delete/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `validate/2`, `validate/3`, `create/2`, `create/3`, `update/2`, `update/3` |
| `anthropic_client_beta_organization_external_storage` | `activate/2`, `activate/3`, `create/2`, `create/3`, `delete/2`, `delete/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `update/2`, `update/3` |
| `anthropic_client_beta_organization_federation_issuers` | `archive/2`, `archive/3`, `create/2`, `create/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `update/2`, `update/3` |
| `anthropic_client_beta_organization_federation_rules` | `archive/2`, `archive/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `create/2`, `create/3`, `update/2`, `update/3` |
| `anthropic_client_beta_organization_federation_rules_workspaces` | `add/2`, `add/3`, `list/2`, `list/3`, `remove/2`, `remove/3` |
| `anthropic_client_beta_organization_invites` | `create/2`, `create/3`, `delete/2`, `delete/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3` |
| `anthropic_client_beta_organization_plugin_marketplaces` | `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `update/2`, `update/3`, `validate_repository/2`, `validate_repository/3`, `validate_archive/2`, `validate_archive/3` |
| `anthropic_client_beta_organization_plugins` | `delete/2`, `delete/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `update/2`, `update/3`, `create/2`, `create/3` |
| `anthropic_client_beta_organization_plugins_installation_settings` | `list/2`, `list/3`, `remove/2`, `remove/3`, `set/2`, `set/3` |
| `anthropic_client_beta_organization_plugins_shares` | `list/2`, `list/3` |
| `anthropic_client_beta_organization_plugins_versions` | `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `create/2`, `create/3`, `download/2`, `download/3` |
| `anthropic_client_beta_organization_providers_google_projects_data_controls` | `retrieve/2`, `retrieve/3`, `update/2`, `update/3` |
| `anthropic_client_beta_organization_rate_limits` | `list/2`, `list/3` |
| `anthropic_client_beta_organization_rbac_groups` | `create/2`, `create/3`, `delete/2`, `delete/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `update/2`, `update/3` |
| `anthropic_client_beta_organization_rbac_groups_members` | `add/2`, `add/3`, `list/2`, `list/3`, `remove/2`, `remove/3` |
| `anthropic_client_beta_organization_rbac_roles` | `list/2`, `list/3`, `retrieve/2`, `retrieve/3` |
| `anthropic_client_beta_organization_rbac_roles_permissions` | `list/2`, `list/3` |
| `anthropic_client_beta_organization_service_accounts` | `archive/2`, `archive/3`, `create/2`, `create/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `update/2`, `update/3` |
| `anthropic_client_beta_organization_service_accounts_workspaces` | `add/2`, `add/3`, `list/2`, `list/3`, `remove/2`, `remove/3` |
| `anthropic_client_beta_organization_spend_limits` | `delete/2`, `delete/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `set/2`, `set/3` |
| `anthropic_client_beta_organization_spend_limits_effective` | `list/2`, `list/3` |
| `anthropic_client_beta_organization_spend_limits_increase_requests` | `approve/2`, `approve/3`, `deny/2`, `deny/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3` |
| `anthropic_client_beta_organization_telemetry_destinations` | `create/2`, `create/3`, `delete/2`, `delete/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `test/2`, `test/3`, `update/2`, `update/3` |
| `anthropic_client_beta_organization_telemetry_destinations_workspaces` | `add/2`, `add/3`, `list/2`, `list/3`, `remove/2`, `remove/3` |
| `anthropic_client_beta_organization_users` | `list/2`, `list/3`, `remove/2`, `remove/3`, `retrieve/2`, `retrieve/3`, `update/2`, `update/3`, `sign_out/2`, `sign_out/3` |
| `anthropic_client_beta_organization_webhooks` | `create/2`, `create/3`, `delete/2`, `delete/3`, `list/2`, `list/3`, `regenerate_signing_secret/2`, `regenerate_signing_secret/3`, `retrieve/2`, `retrieve/3`, `update/2`, `update/3` |
| `anthropic_client_beta_organization_workspaces` | `archive/2`, `archive/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `create/2`, `create/3`, `update/2`, `update/3` |
| `anthropic_client_beta_organization_workspaces_members` | `add/2`, `add/3`, `list/2`, `list/3`, `remove/2`, `remove/3`, `retrieve/2`, `retrieve/3`, `update/2`, `update/3` |
| `anthropic_client_beta_organization_workspaces_rate_limits` | `list/2`, `list/3`, `update/2`, `update/3` |
| `anthropic_client_beta_organization_workspaces_service_accounts` | `add/2`, `add/3`, `list/2`, `list/3`, `remove/2`, `remove/3`, `retrieve/2`, `retrieve/3`, `update/2`, `update/3` |
| `anthropic_client_beta_sessions` | `archive/2`, `archive/3`, `create/2`, `create/3`, `delete/2`, `delete/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `update/2`, `update/3` |
| `anthropic_client_beta_sessions_events` | `list/2`, `list/3`, `send/2`, `send/3`, `stream/2`, `stream/3`, `tool_runner/2`, `tool_runner/3` |
| `anthropic_client_beta_sessions_resources` | `add/2`, `add/3`, `delete/2`, `delete/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `update/2`, `update/3` |
| `anthropic_client_beta_sessions_threads` | `archive/2`, `archive/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3` |
| `anthropic_client_beta_sessions_threads_events` | `list/2`, `list/3`, `stream/2`, `stream/3` |
| `anthropic_client_beta_skills` | `create/2`, `create/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `delete/2`, `delete/3` |
| `anthropic_client_beta_skills_versions` | `create/2`, `create/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `delete/2`, `delete/3`, `download/2`, `download/3` |
| `anthropic_client_beta_tunnels` | `archive/2`, `archive/3`, `create/2`, `create/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `reveal_token/2`, `reveal_token/3`, `rotate_token/2`, `rotate_token/3` |
| `anthropic_client_beta_tunnels_certificates` | `archive/2`, `archive/3`, `create/2`, `create/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3` |
| `anthropic_client_beta_user_profiles` | `create/2`, `create/3`, `update/2`, `update/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `delete/2`, `delete/3`, `create_enrollment_url/2`, `create_enrollment_url/3` |
| `anthropic_client_beta_user_profiles_action_urls` | `create/2`, `create/3` |
| `anthropic_client_beta_user_profiles_eligibility_lists` | `download/2`, `download/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3` |
| `anthropic_client_beta_user_profiles_providers_google_data_controls` | `retrieve/2`, `retrieve/3`, `update/2`, `update/3` |
| `anthropic_client_beta_vaults` | `archive/2`, `archive/3`, `create/2`, `create/3`, `delete/2`, `delete/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `update/2`, `update/3` |
| `anthropic_client_beta_vaults_credentials` | `archive/2`, `archive/3`, `create/2`, `create/3`, `delete/2`, `delete/3`, `list/2`, `list/3`, `mcp_oauth_validate/2`, `mcp_oauth_validate/3`, `retrieve/2`, `retrieve/3`, `update/2`, `update/3` |
| `anthropic_client_beta_webhooks` | `parse_unverified/1`, `unwrap/3`, `unwrap/4`, `unwrap_at/4` |
| `anthropic_client_files` | `list/2`, `list/3`, `retrieve_metadata/2`, `retrieve_metadata/3`, `delete/2`, `delete/3`, `download/2`, `download/3`, `upload/2`, `upload/3`, `list_resource/4`, `download_resource/4`, `download_target/3`, `file_request/4`, `upload_resource/4` |
| `anthropic_client_messages` | `create/2`, `create/3`, `count_tokens/2`, `count_tokens/3`, `parse/2`, `parse/3`, `stream/2`, `stream/3`, `invoke_beta/4` |
| `anthropic_client_messages_batches` | `create/2`, `retrieve/2`, `list/1`, `list/2`, `delete/2`, `cancel/2`, `results/2`, `create/3`, `retrieve/3`, `list/3`, `delete/3`, `cancel/3`, `results/3`, `create_resource/4`, `list_resource/4`, `member_resource/4`, `results_resource/4` |
| `anthropic_client_models` | `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `list_resource/4`, `retrieve_resource/4` |
| `anthropic_client_organization` | `retrieve/2`, `retrieve/3`, `retrieve_resource/4` |
| `anthropic_client_organization_analytics_apps_chat_projects` | `list/2`, `list/3`, `list_resource/4` |
| `anthropic_client_organization_analytics_artifacts` | `list/2`, `list/3`, `list_resource/4` |
| `anthropic_client_organization_analytics_connectors` | `list/2`, `list/3`, `list_resource/4` |
| `anthropic_client_organization_analytics_plugins` | `list/2`, `list/3`, `list_resource/4` |
| `anthropic_client_organization_analytics_skills` | `list/2`, `list/3`, `list_resource/4` |
| `anthropic_client_organization_analytics_summaries` | `list/2`, `list/3`, `list_resource/4` |
| `anthropic_client_organization_analytics_users` | `list/2`, `list/3`, `list_resource/4` |
| `anthropic_client_organization_api_keys` | `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `update/2`, `update/3`, `list_resource/4`, `retrieve_resource/4`, `update_resource/4` |
| `anthropic_client_organization_compliance_settings` | `retrieve/2`, `retrieve/3`, `update/2`, `update/3`, `retrieve_resource/4`, `update_resource/4` |
| `anthropic_client_organization_external_keys` | `delete_resource/4`, `list_resource/4`, `retrieve_resource/4`, `validate_resource/4`, `create/2`, `create/3`, `delete/2`, `delete/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `update/2`, `update/3`, `validate/2`, `validate/3` |
| `anthropic_client_organization_federation_issuers` | `archive_resource/4`, `create_resource/4`, `list_resource/4`, `retrieve_resource/4`, `update_resource/4`, `archive/2`, `archive/3`, `create/2`, `create/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `update/2`, `update/3` |
| `anthropic_client_organization_federation_rules` | `archive_resource/4`, `list_resource/4`, `retrieve_resource/4`, `archive/2`, `archive/3`, `create/2`, `create/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `update/2`, `update/3` |
| `anthropic_client_organization_federation_rules_workspaces` | `add_resource/4`, `list_resource/4`, `remove_resource/4`, `add/2`, `add/3`, `list/2`, `list/3`, `remove/2`, `remove/3` |
| `anthropic_client_organization_invites` | `create/2`, `create/3`, `delete/2`, `delete/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `create_resource/4`, `list_resource/4`, `member/4` |
| `anthropic_client_organization_rate_limits` | `list/2`, `list/3`, `list_resource/4` |
| `anthropic_client_organization_rbac_groups` | `create_resource/4`, `delete_resource/4`, `list_resource/4`, `retrieve_resource/4`, `update_resource/4`, `create/2`, `create/3`, `delete/2`, `delete/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `update/2`, `update/3` |
| `anthropic_client_organization_rbac_groups_members` | `add_resource/4`, `list_resource/4`, `remove_resource/4`, `add/2`, `add/3`, `list/2`, `list/3`, `remove/2`, `remove/3` |
| `anthropic_client_organization_rbac_roles` | `list_resource/4`, `retrieve_resource/4`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3` |
| `anthropic_client_organization_rbac_roles_permissions` | `list_resource/4`, `list/2`, `list/3` |
| `anthropic_client_organization_service_accounts` | `archive_resource/4`, `create_resource/4`, `list_resource/4`, `retrieve_resource/4`, `update_resource/4`, `archive/2`, `archive/3`, `create/2`, `create/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `update/2`, `update/3` |
| `anthropic_client_organization_service_accounts_workspaces` | `add_resource/4`, `list_resource/4`, `remove_resource/4`, `add/2`, `add/3`, `list/2`, `list/3`, `remove/2`, `remove/3` |
| `anthropic_client_organization_spend_limits_effective` | `list_resource/4`, `list/2`, `list/3` |
| `anthropic_client_organization_spend_limits_increase_requests` | `approve_resource/4`, `deny_resource/4`, `list_resource/4`, `retrieve_resource/4`, `approve/2`, `approve/3`, `deny/2`, `deny/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3` |
| `anthropic_client_organization_users` | `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `update/2`, `update/3`, `remove/2`, `remove/3`, `list_resource/4`, `update_resource/4`, `member/5` |
| `anthropic_client_organization_workspaces` | `archive/2`, `archive/3`, `create/2`, `create/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `update/2`, `update/3`, `list_resource/4`, `lookup_resource/4` |
| `anthropic_client_organization_workspaces_members` | `add_resource/4`, `list_resource/4`, `remove_resource/4`, `retrieve_resource/4`, `update_resource/4`, `add/2`, `add/3`, `list/2`, `list/3`, `remove/2`, `remove/3`, `retrieve/2`, `retrieve/3`, `update/2`, `update/3` |
| `anthropic_client_organization_workspaces_rate_limits` | `list/2`, `list/3`, `update/2`, `update/3`, `list_resource/4`, `update_resource/4` |
| `anthropic_client_organization_workspaces_service_accounts` | `add_resource/4`, `list_resource/4`, `remove_resource/4`, `retrieve_resource/4`, `update_resource/4`, `add/2`, `add/3`, `list/2`, `list/3`, `remove/2`, `remove/3`, `retrieve/2`, `retrieve/3`, `update/2`, `update/3` |
| `anthropic_client_skills` | `create/2`, `create/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `delete/2`, `delete/3`, `create_resource/4`, `list_resource/4`, `member/4`, `upload_skill/5` |
| `anthropic_client_skills_versions` | `create/2`, `create/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `delete/2`, `delete/3`, `create_resource/4`, `list_resource/4`, `member/4` |
| `anthropic_client_user_profiles` | `create/2`, `create/3`, `list/2`, `list/3`, `retrieve/2`, `retrieve/3`, `update/2`, `update/3`, `delete/2`, `delete/3` |
| `anthropic_client_user_profiles_action_urls` | `create/2`, `create/3` |
| `anthropic_resource_request` | `build/4`, `deadline/2`, `remaining/2`, `normalize/1`, `with_betas/2`, `dispatch/5`, `query_fields/2`, `form_parts/1`, `member/5`, `list_endpoint/4`, `with_endpoint/4`, `request_endpoint/4`, `with_betas/3`, `sse_endpoint/4` |

## Limitations

| Area | Current scope |
|---|---|
| Providers | The Client targets the direct Anthropic API. The portable credential and buffered transport callbacks are extension points. Resource namespaces with provider names can still be Anthropic API resources. |
| HTTP | TLS peer and hostname verification are required for HTTPS. No redirect following, cleartext HTTP/2 or mutual TLS. |
| Local MCP | Integrates with an application-owned, open session through the adapter protocol. Session connection, discovery and teardown belong to the application. |
| Local Bash | Uses the BEAM user's permissions. There is no sandbox. Confirmed close covers the owned Bash process. Descendants can outlive it. |
| Skill archives | ZIP32, TAR and TAR.GZ are supported. TAR.BZ2, TAR.XZ and ZIP64 are unsupported. Existing destinations remain intact on collision. |
| Structured output | Local projection uses built-in descriptors. User JSON Schema can be sent to the API through `output_config`. |

## Related documentation

- [Claude API documentation](https://platform.claude.com/docs/en/api/messages)
- [Claude API errors](https://platform.claude.com/docs/en/api/errors)
- [Thematic documentation](README.md)
- [Runnable examples](../examples/README.md)
