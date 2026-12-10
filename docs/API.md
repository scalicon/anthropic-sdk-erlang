# API reference

See the [Python to Erlang API mapping](PYTHON-ERLANG-API-MAPPING.md) for the corresponding pinned Python definitions.

## `anthropic_client:new/1`

```erlang
-spec new(Opts :: anthropic_client:opts()) -> {ok, anthropic_client:client()} | {error, binary()}.
```

Creates an opaque Client handle for a new supervised context. Start the
`anthropic` application first. The constructor validates settings and
credentials locally. It opens the first connection on request.

Pass either `api_key` or `auth_token`. An omitted or `undefined` credential
does not count as explicit. When both are absent, the first nonempty value in
`ANTHROPIC_API_KEY`, `ANTHROPIC_AUTH_TOKEN` wins, in that order. An invalid
explicit value fails during client construction and prevents fallback. The
pinned Python client builds an empty Bearer value for an explicit empty
string, while Erlang rejects it during construction.

Both credential sources send Bearer authentication by default. To migrate a
deployment that still expects the previous header, pass
`auth_mode => legacy_x_api_key` with an API key. To retain the previous wire
version, pass `version => "2023-06-01"`.

`ANTHROPIC_CUSTOM_HEADERS` accepts newline-separated `name: value` entries.
Names are case-insensitive and the last entry for a name wins. Explicit
`default_headers` override environment entries. A layer can remove a header
with `omit`. Credential, host and HTTP framing headers are protected. Invalid
field names and values fail at construction; folded values and non-ASCII
field values are unsupported. Lines without a colon are ignored.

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

See [Client lifetime and extensions](#client-lifetime-and-extensions) for
timeouts, protocol selection, credential providers, profiles, transport,
middleware and tracing. The server checks credential validity on the request.

A visible ASCII string holds only the characters `$!`..`$~`: no spaces, control
characters such as `\r\n`, or non-ASCII characters. Binaries are rejected, pass
`"sk-ant-..."`, not `<<"sk-ant-...">>`.

### API key resolution

The first match wins:

1. A selected explicit credentials provider or one explicit `api_key` or
   `auth_token`. Invalid or conflicting explicit sources fail construction.
2. `ANTHROPIC_API_KEY`, then `ANTHROPIC_AUTH_TOKEN`. Empty environment
   values are treated as absent. A nonempty value must pass validation.

### Server certificate verification

`cacertfile` sets the trusted store for `https` requests. It is `undefined` by
default. Gun verifies the TLS peer using the system trust store, and checks
the hostname. The SDK supports OTP 27 and later.

Use `cacertfile` for a private CA or a corporate CA. It replaces the system
trust store for that Client. TLS peer and hostname checks remain enabled.

No client certificate is ever sent: the SDK sets neither `certfile` nor `cert`,
so it does not support mTLS.

The file is PEM. You can generate a self-signed one with a single `openssl`
command, or create a certificate signing request (CSR) and have it signed by a
certificate authority; both are described in
[Creating an RSA Public/Private Key Pair and Certificate](https://techdocs.broadcom.com/us/en/vmware-cis/vsphere/vsphere-sdks-tools/9-1/ovf-tool-user-s-guide/ovf-package-signing/creating-an-rsa-public-private-key-pair-and-certificate.html).
A certificate obtained from a CA may need to be converted to PEM first.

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

`anthropic_client:new/1` does not raise for a missing or invalid key or option.
It returns `{error, Reason}`, where `Reason` is a binary. This table shows
representative validation failures. Additional errors cover conflicting sources,
invalid headers or version, and an application that has not been started.

### Examples

Use the [quick start](../README.md#quick-start) for a request with guaranteed
Client cleanup. With credentials supplied through the environment, these options
override the receive timeout and retry limit:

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

Creates a message. It sends `POST /v1/messages` with `Params` as the JSON body
and returns the generated message. The model receives a list of input messages
and generates the next message in the conversation, so the call works for a
single question and for a stateless multi-turn conversation.

The Python SDK equivalent is `client.messages.create`, see its
[usage example](https://platform.claude.com/docs/en/cli-sdks-libraries/sdks/python#usage).

`Client` is the handle returned by `anthropic_client:new/1`. The client supplies credentials,
the URL, the API version and the timeouts. `Params` holds only the request body.

```erlang
{ok, Client} = anthropic_client:new(#{}),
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
| `system` | `binary()` \| `[map()]` | no | System prompt: context and instructions for the model, such as a goal or a role. A list holds text blocks. There is no `system` role in `messages`. |
| `stop_sequences` | `[binary()]` | no | Custom strings that make the model stop. When one is generated, `stop_reason` is `<<"stop_sequence">>` and `stop_sequence` holds the match. |
| `stream` | `boolean()` | no | Receive the answer as a stream of server-sent events, see [Streaming](#streaming). With `true` the result is a stream to read the events from. Default `false`. |
| `tools` | `[map()]` | no | Definitions of tools the model may use. Each client tool has `name`, `description` and `input_schema` (a JSON schema). The model answers with `tool_use` blocks. |
| `tool_choice` | `map()` | no | How the model uses the tools: a specific tool, any tool, decide by itself, or no tools. |
| `thinking` | `map()` | no | Extended thinking configuration. When enabled, the response has `thinking` blocks before the answer. Needs a budget of at least 1024 tokens, which counts towards `max_tokens`. |
| `metadata` | `map()` | no | Metadata about the request, for example `#{user_id => <<"...">>}`. |
| `service_tier` | `binary()` | no | `<<"auto">>` uses priority capacity when it is available. `<<"standard_only">>` uses standard capacity. |
| `speed` | `binary()` \| `null` | no | Inference speed mode: `<<"standard">>` or `<<"fast">>`. |
| `cache_control` | `map()` \| `null` | no | Top-level cache control. Puts a `cache_control` marker on the last cacheable block of the request, for example `#{type => <<"ephemeral">>}`. |
| `container` | `map()` \| `binary()` \| `null` | no | Container identifier to reuse across requests. |
| `diagnostics` | `map()` \| `null` | no | Request diagnostics. With `previous_message_id` the response explains a prompt-cache divergence from that earlier request in `diagnostics`. |
| `inference_geo` | `binary()` \| `null` | no | Geographic region for inference. When it is not set, the default of the workspace is used. |
| `output_config` | `map()` | no | Output configuration, such as the output format. |

Keys that are not listed are sent in the body unchanged. Nested values
(`thinking`, `tools`, `metadata`, ...) are maps with atom or binary keys and follow
the [Messages API reference](https://platform.claude.com/docs/en/api/messages/create).

#### Messages

Each element of `messages` is `#{role := binary(), content := binary() | [map()]}`.

- `role` is `<<"user">>` or `<<"assistant">>`. The model works on alternating
  `user` and `assistant` turns. Consecutive turns with the same role are merged
  into one.
- `content` is a binary or a list of content blocks, each with a `type`. A binary
  is shorthand for one block `#{type => <<"text">>, text => Binary}`, so these two
  messages are equivalent:

```erlang
#{role => <<"user">>, content => <<"Hello, Claude">>}
#{role => <<"user">>, content => [#{type => <<"text">>, text => <<"Hello, Claude">>}]}
```

- When the last message has the `assistant` role, the response continues
  directly from its content. This constrains the start of the answer.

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

`connect_timeout` and `recv_timeout` control the connection and response
budgets. For an HTTPS origin, `cacertfile` replaces the system trust store,
see
[Server certificate verification](#server-certificate-verification).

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

The text of the answer is in the first text block:

```erlang
[#{<<"text">> := Text} | _] = maps:get(<<"content">>, Message).
```

### Redirects

Redirects are never followed, for streamed requests too. A `301`, `302`, `303`,
`307` or `308` answer is returned as `{error, {http_error, #{status => 307, ...}}}`
and nothing is sent to its `Location`, so the credential header and the request
body cannot reach another host, or be sent over plain `http://`. If your
`base_url` sits behind a redirect, set it to the final URL.

Loopback fixtures check that the redirect destination receives no request.

### Retries

`create/2` and `stream/2` retry a request up to `max_retries` more times, with
the rules of the [Python SDK](https://github.com/anthropics/anthropic-sdk-python)
(`_base_client.py` at commit `c7000d81a2ebb2c449b4b46d4aa70718e1ee5df5`):

  * retried: a failed or timed out connection, and an answer with status
    `408`, `409`, `429` or `5xx`. The header `x-should-retry: true` or `false`
    overrides the status;
  * a wire `401` from the first attempt using provider credentials invalidates
    the rejected cached token. The SDK can fetch a fresh token and send one
    retry within the same `max_retries` and total deadline. Static credentials
    do not trigger a refresh;
  * unexpected response content (`invalid_response`, `invalid_content_type`)
    does not trigger retry;
  * the wait is `retry-after-ms`, or `retry-after` in seconds or as an HTTP
    date, when the answer has a positive one; otherwise `0.5 * 2^Retry`
    seconds, at most 8, lowered by up to 25% at random.

Streams are retried only while they are being opened. Once `{ok, Stream}` has
been returned, an error of the stream is handed to the caller and the request
is never sent again.

Gun's built-in retry setting is zero. For a valid request with
`max_retries => 0`, the SDK sends at most one HTTP request. Validation,
deadline expiry and middleware short-circuiting can stop it before sending.

### Buffered generic requests

`anthropic_client:request/2` accepts a map with `method` and a binary
`path`. `get/2`, `delete/2`, `post/2`, `put/2` and `patch/2` set the
method and take the same options. Use `body => #{json => Value}` for JSON or
`body => #{bytes => Bytes}` for raw request bytes. `copy_request/2` returns
an independent descriptor with the supplied fields replaced.

Query entries are maps with a binary `name` and a binary `value` or `omit`.
The URL query is the lowest layer, followed by client `default_query` and
the request query. Each layer replaces all preceding values for the keys it
mentions. Unmentioned values retain their order. Repeated new entries retain
their order, and `omit` removes values for its key up to that point. Headers
use the same replacement rule with case-insensitive names.

The default `mode => parsed` returns `{ok, Value}`. With
`mode => with_metadata`, success is
`{ok, #{value => Value, metadata => #{status => Code, headers => Headers}}}`;
`request_id` is present when observed. Repeated response header entries are
retained.

Buffered requests accept a typed `timeout` map with `connect_ms`,
`receive_ms`, and `total_ms`, all integer milliseconds. An omitted setting
inherits its lower layer. Use `total_ms => undefined` to clear an inherited
deadline, or `total_ms => 0` to fail before sending. A total deadline covers
SDK attempts and backoff. The existing streaming consumption timeout remains
a separate read contract.

### Client lifetime and extensions

Start the application with `application:ensure_all_started(anthropic)`.
`anthropic_client:new/1` starts an independent supervised context and returns
an opaque handle. The constructor opens no network connection. `copy/2` and
`with_options/2` derive immutable views of that same context. Use `new/1`
for an independent lifetime or a different transport adapter. The creator
may exit while another process continues using a view. Each operation has
its own owner.

`is_closed/1` reports whether the shared context has stopped admitting work.
`close/1` on any view closes the context, cancels admitted work and waits
for cleanup. It returns `{error, cleanup_timeout}` if cleanup cannot be
confirmed. Within the request's own callback, `ok` acknowledges the close;
the coordinator continues cleanup after the callback returns or is cancelled.
Borrowed components stay open. Stream handles have their own close operation.

The Gun pool reads `transport_limits` at construction. The
defaults are eight active requests, eight physical connections, up to eight
idle connections capped by `max_connections`, `keepalive_expiry_ms => null`,
`pool_wait => false`, and `max_waiters => 0`. A finite keep-alive expiry is in
milliseconds. Enabling `pool_wait` requires an explicit `max_waiters`. These
limits apply per Client context. On pool saturation a request receives
`{error, pool_busy}` unless space is available in its configured wait queue.
HTTP/1.1 is the default. Use `protocols => [http2]` for strict TLS HTTP/2
or `[http2,http]` for TLS negotiation with HTTP/1.1 fallback. The two
orders of dual mode normalize to the same policy. h2c is out of scope.

`credentials` accepts a `fetch` callback that receives `base_url` and an
optional monotonic `deadline_ms`. Return `{ok, #{token => Binary,
expires_at_ms => UnixMilliseconds}}` or `{error, ReasonAtom}`. An unexpired
token can be reused inside the shared context for the same provider and
network origin. A wire 401 drops the rejected token from that scope. The
first attempt can retry with a fresh fetch if the retry budget permits.
Callbacks use the same inputs for both fetches, while the pinned Python
provider receives `force_refresh=True` for the replacement. Concurrent cache
misses for the same provider and origin share one fetch. Each waiting request
has its own deadline. Cancelling the leader stops its fetch without publishing
a token, and a surviving caller can start a replacement. Set `ownership => owned`
and supply `close` when the Client should release the provider. `config`
adds optional `base_url` and headers to a provider. `profile` names an entry
in the caller-supplied `profiles` map. A copied view inherits this validated
registry and can select another profile. Profile and config discovery are explicit.
When a view replaces credentials, it discards the old profile's default
origin and headers. An explicitly selected origin stays in effect unless
the view overrides it.

The optional `webhook_key` string overrides `ANTHROPIC_WEBHOOK_SIGNING_KEY`.
Omission or `undefined` uses the environment default. A non-string value
returns `{error, <<"Invalid webhook signing key">>}` during construction.
This setting is independent of request authentication.

The generic request API can carry an explicit `x-stainless-helper` header.
Set it on a Client view to scope it to a workflow, or omit it on an
individual request. Automatic tags belong to the resource or helper that
creates the tagged value, such as Messages parse or Files upload.

Messages creation emits a structured OTP warning for model IDs marked
deprecated by the pinned reference. The warning includes the model ID and
its end-of-life date. It does not change the request or response.

A buffered `transport` adapter provides `start`, `cancel` and
`await_cleanup` callbacks. The starter receives the normalized attempt,
including a unique `ref` and receiver `owner`. It returns a handle and
delivers `{anthropic_transport, Ref, Result}` to that receiver. On a started
attempt cancellation passes the handle; during startup it passes the attempt
reference. The adapter must support both and confirm release through
`await_cleanup`. A failed confirmation is reported as
`{error, {callback_failed, transport_cleanup}}`. This adapter does not expose
SSE or a lazy response body.

The `middleware` option is an outermost-first list of two-argument callbacks
for buffered requests and SSE opening. The request view includes a zero-based
`retries_taken` count. A successful wire SSE opening passes an owned reader
in `body => {stream, Stream}`. A short-circuit can supply finite SSE bytes
with `content-type: text/event-stream`.
Each attempt receives a fresh continuation. Calling it twice returns a
middleware callback error on the second call. Rewritten requests are validated
before credentials or transport. The continuation applies rewritten timeout
phases and can shorten the operation's total deadline within the SDK retry
limit. A short-circuit produces an attempt trace with `wire => false`.
`tracing` defaults to `disabled` and
emits operation and attempt events without authentication values, body or URL.
For parsed SSE pulls the same optional hook emits `stream_start` on the
first pull, `stream_item` for each delivered event, and one `stream_stop`
with outcome `read`, `failed` or `closed`. An explicit close before
the first pull emits only the terminal event. Raw pulls do not emit start
or item events. Stream hooks use a separate bounded callback after handoff.

When `mode => with_metadata` a status error includes a `class` atom for the
generic status family. The service-specific error subtype remains in the
decoded response body. Legacy parsed error tuples retain their original shape.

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

## Streaming

Without streaming, `anthropic_client_messages:create/2` returns only when the
whole message has been generated, which can take a long time for a long answer.
With streaming, the API sends the message in small parts while it is being
written, as [server-sent events](https://platform.claude.com/docs/en/api/messages-streaming).
Your code gets the first words almost at once and can show them to the user
straight away.

There are two ways to stream a message, the same two as in the
[Python SDK](https://platform.claude.com/docs/en/cli-sdks-libraries/sdks/python#streaming-responses):

| Erlang | Python | You get |
|--------|--------|---------|
| `anthropic_client_messages:create(Client, Params#{stream => true})` | `client.messages.create(stream=True)` | An `anthropic_stream:stream()`. It hands out the raw events of the API one by one and keeps nothing. |
| `anthropic_client_messages:stream(Client, Params)` | `client.messages.stream()` | An `anthropic_message_stream:stream()`. It hands out the same events, adds easier events on top of them (for example, the text added so far), and builds the complete message while you read. |

Which one to use:

- Use **`stream/2`** in most cases. It gives you the final message, its text,
  and tool calls with their input already decoded, without any work on your
  side.
- Use **`create/2` with `stream => true`** when you only need to pass the raw
  events on, for example to forward them to a browser, and don't need the
  final message.

### Step by step: print an answer while it is written

This complete module prints the answer to a question word by word, as it
arrives. It is in the project as
[`examples/stream_example.erl`](../examples/stream_example.erl):

```erlang
-module(stream_example).
-export([run/0]).

run() ->
    %% 1. Create a client. The API key is read from ANTHROPIC_API_KEY.
    {ok, Client} = anthropic_client:new(#{}),

    %% 2. Send the request with `stream => true`.
    {ok, Stream} = anthropic_client_messages:create(Client, #{
        model => <<"claude-haiku-4-5-20251001">>,
        max_tokens => 1024,
        messages => [#{role => <<"user">>, content => <<"Write a haiku about Erlang.">>}],
        stream => true
    }),

    %% 3. Read the events until the answer is complete.
    print(Stream).

print(Stream) ->
    case anthropic_stream:next(Stream) of
        %% A piece of the text of the answer.
        {ok, #{<<"type">> := <<"content_block_delta">>,
               <<"delta">> := #{<<"type">> := <<"text_delta">>, <<"text">> := Text}}, Next} ->
            io:format("~ts", [Text]),
            print(Next);
        %% Any other event: the start of the message, the end of a block, ...
        {ok, _Event, Next} ->
            print(Next);
        %% 4. The answer is complete.
        eos ->
            io:format("~n");
        %% 5. Something went wrong in the middle of the answer.
        {error, Reason} ->
            {error, Reason}
    end.
```

Run it from the root of the project, with `ANTHROPIC_API_KEY` set:

```erlang
$ rebar3 shell
1> c("examples/stream_example").
{ok,stream_example}
2> stream_example:run().
Processes spawn and die,
messages fly through the mailbox,
the system lives on.
ok
```

What happens at each step:

1. **Create a client.** This is the same client as for a request without
   streaming. See [`anthropic_client:new/1`](#anthropic_clientnew1).
2. **Send the request.** `create/2` sends the request and waits until the API
   starts to answer. If the API refuses the request, for example because the
   API key is wrong, `create/2` returns `{error, {http_error, ...}}` right
   away and there is no stream to read. See [Opening a stream](#opening-a-stream).
3. **Read the events.** Each call to `anthropic_stream:next/1` returns
   `{ok, Event, Next}`. `Event` is one event of the answer, and `Next` is the
   stream to pass to the following call. Always continue with `Next`; don't
   call `next/1` again with a stream you already passed to it.
4. **The end.** When the answer is complete, `next/1` returns `eos` (end of
   stream). The connection is closed, and there is nothing to clean up.
5. **Errors.** The API can report an error in the middle of an answer, for
   example when it is overloaded. `next/1` then returns `{error, Reason}`, and
   the stream is over. See [Reading a stream](#reading-a-stream).

The same with `stream/2` is shorter, because it already picks out the text for
you. It is `run_text/0` of the same example, see
[`anthropic_message_stream:text_stream/3`](#anthropic_message_streamtext_stream3):

```erlang
run_text() ->
    {ok, Client} = anthropic_client:new(#{}),
    {ok, Stream} = anthropic_client_messages:stream(Client, #{
        model => <<"claude-haiku-4-5-20251001">>,
        max_tokens => 1024,
        messages => [#{role => <<"user">>, content => <<"Write a haiku about Erlang.">>}]
    }),
    Print = fun(Text, ok) -> io:format("~ts", [Text]), ok end,
    {ok, ok} = anthropic_message_stream:text_stream(Print, ok, Stream),
    io:format("~n").
```

### Rules for every stream

- **One process.** The parts of the answer are delivered to the mailbox of the
  process that opened the stream. Call `next/1` and `close/1` from that same
  process. To read a stream in another process, open it in that process, see
  [Reading in another process](#reading-in-another-process).
- **Read on demand.** The next part of the answer is read from the connection
  only when you call `next/1`. A slow reader does not fill its mailbox.
- **Timeouts.** The receive timeout bounds opening the answer and waiting for
  each part. An optional total request deadline also covers opening, retries
  and backoff through handoff. After handoff each read has its own timeout.
  See [Timeouts](#timeouts).
- **Read to the end, or close.** Read a stream until `next/1` returns `eos`
  or an error. If you stop before that, call `close/1` to cancel the request
  and confirm cleanup. Handle `{error, cleanup_timeout}` if cleanup cannot be
  confirmed. Close the Client separately when all its work is done.
  See [Stopping early](#stopping-early).
- **Read once.** A stream is a value, not an object that changes as it is
  read. Each `next/1` gives the stream to continue with, and a stream that
  `text_stream/3`, `get_final_message/1` or `get_final_text/1` has read to the
  end cannot be read again. To get both the text and the message, see
  [Print the text and keep the message](#print-the-text-and-keep-the-message).
- **Exceptions of your function.** If the function you pass to
  `text_stream/3` raises, the stream is closed and the exception reaches you
  as it was raised. You don't need to call `close/1` then.

### Events

An event is one part of the answer. `anthropic_stream:next/1` returns it as a
map with binary keys, decoded from the JSON the API sent. Its `type` says
what the event carries.

Every answer has the same order of events:

1. `message_start`: the message begins. It holds the message with an empty
   `content`.
2. For each content block of the message (a text, a tool call, a thinking
   block, ...):
   1. `content_block_start`: the block begins. `index` is its position in
      `content`, starting from `0`.
   2. Any number of `content_block_delta`: a piece of the block.
   3. `content_block_stop`: the block is complete.
3. `message_delta`: the final details of the message, such as `stop_reason`
   and `usage`.
4. `message_stop`: the message is complete. After it, `next/1` returns `eos`.

For example, the question "What is 2+2?" gives these events, one per call to
`next/1`:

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

The kind of piece a `content_block_delta` carries is the `type` of its
`delta`:

| `delta` type | Block type | Carries |
|--------------|------------|---------|
| `text_delta` | `text` | `text`: a piece of the text. |
| `input_json_delta` | `tool_use` | `partial_json`: a piece of the JSON input of a tool call. The pieces only form valid JSON once the block is complete. |
| `thinking_delta` | `thinking` | `thinking`: a piece of the thinking of the model. |
| `signature_delta` | `thinking` | `signature`: the signature of the thinking block, sent once, before `content_block_stop`. |
| `citations_delta` | `text` | `citation`: a citation of the text block. |

Two kinds of events are handled for you:

- `ping` events keep the connection alive and are never returned.
- An `error` event ends the stream with `{error, {api_error, Body}}`, see
  [Reading a stream](#reading-a-stream).

Events of a type that this version of the SDK does not know yet are returned
as they are, so new features of the API reach your code without an SDK
update. (Python SDK v1.12.0 drops them: it yields only the event types it
lists.) All events and their fields are
described in the
[streaming reference](https://platform.claude.com/docs/en/api/messages-streaming).

### The message while it is written

`anthropic_client_messages:stream/2` sends the same request as `create/2` with
`stream => true`. While you read the events, it also builds the message from
them, so at the end you have the same message a request without streaming
returns. It is the equivalent of `client.messages.stream` in the Python SDK.

`anthropic_message_stream:next/1` returns two kinds of events:

- **Raw events**, the same maps with binary keys that `anthropic_stream:next/1`
  returns, see [Events](#events).
- **Derived events**, maps with atom keys, built by the SDK to save you work.
  The `text` event, for example, carries the new piece of text and also all
  the text of its block so far.

Since one kind has atom keys and the other binary keys, a pattern such as
`#{type := text}` can only match a derived event, and `#{<<"type">> := ...}`
only a raw one.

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

Each `content_block_delta` is followed by its derived event. The raw
`content_block_stop` and `message_stop` are **replaced** by derived events of
the same name that carry the complete block and the complete message, as in
the Python SDK, so each stop arrives only once.

| Derived event | When | Carries |
|---------------|------|---------|
| `#{type => text, index, text, snapshot}` | After a `text_delta`. | `text`: the new piece. `snapshot`: all the text of the block so far. |
| `#{type => thinking, index, thinking, snapshot}` | After a `thinking_delta`. | `thinking`: the new piece. `snapshot`: all the thinking of the block so far. |
| `#{type => input_json, index, partial_json, snapshot}` | After an `input_json_delta`. | `partial_json`: the new piece of JSON. `snapshot`: all the JSON of the tool call so far, as a binary. The Python SDK gives a partially parsed object here instead; in Erlang, wait for `content_block_stop` to get the decoded input. |
| `#{type => citation, index, citation, snapshot}` | After a `citations_delta`. | `citation`: the new citation. `snapshot`: all citations of the block so far. |
| `#{type => signature, index, signature}` | After a `signature_delta`. | `signature`: the signature of the thinking block. |
| `#{type => content_block_stop, index, content_block}` | Instead of the raw `content_block_stop`. | `content_block`: the complete block. For a tool call, `input` is the decoded JSON map. |
| `#{type => message_stop, message}` | Instead of the raw `message_stop`. | `message`: the complete message, the same map as the [Response](#response) of `create/2`. |

You rarely need to call `next/1` yourself. These functions read the stream for
you and are named after the
[streaming helpers](https://platform.claude.com/docs/en/cli-sdks-libraries/sdks/python#streaming-helpers)
of the Python SDK:

| Erlang | Python | Does |
|--------|--------|------|
| [`next/1`](#anthropic_message_streamnext1) | `for event in stream` | Returns the next raw or derived event. |
| [`text_stream/3`](#anthropic_message_streamtext_stream3) | `stream.text_stream` | Reads the rest of the stream and calls your function with each piece of text. |
| [`get_final_message/1`](#anthropic_message_streamget_final_message1) | `stream.get_final_message()` | Reads the rest of the stream and returns the complete message. |
| [`get_final_text/1`](#anthropic_message_streamget_final_text1) | `stream.get_final_text()` | Reads the rest of the stream and returns the text of the message. |
| [`current_message_snapshot/1`](#anthropic_message_streamcurrent_message_snapshot1) | `stream.current_message_snapshot` | Returns the message as built from the events read so far. |
| [`close/1`](#anthropic_message_streamclose1) | `stream.close()` | Stops the stream before the answer is complete. |

### Differences from the Python SDK

The streaming API is compared with the Python SDK
[v1.12.0](https://github.com/anthropics/anthropic-sdk-python/tree/v1.12.0)
(commit `22feda09befc5f7740b9c96121e6f3f2034dd7e7`). These differences are
intended:

| Erlang | Python v1.12.0 |
|--------|----------------|
| A stream is a value that is read once, see [Rules for every stream](#rules-for-every-stream). | `MessageStream` is a mutable object: after `text_stream`, `get_final_message()` of the same object still works. |
| `text_stream/3` returns only `{ok, Acc}`. To keep the message too, see [Print the text and keep the message](#print-the-text-and-keep-the-message). | `get_final_message()` can be called after `text_stream`. |
| The `snapshot` of an `input_json` event is the JSON text of the tool call so far, a binary. The decoded `input` comes with `content_block_stop`. | The `snapshot` is the input parsed from the partial JSON. |
| The stream is read from the process that opened it. | Any thread can read the stream. |
| Errors are returned as `{error, Reason}`. | Errors are raised as exceptions. |
| Events of an unknown type are returned as they are. | Events of an unknown type are dropped. |

### Use cases

The examples below use this `Params`, and a `Client` from
[`anthropic_client:new/1`](#anthropic_clientnew1):

```erlang
Params = #{
    model => <<"claude-haiku-4-5-20251001">>,
    max_tokens => 1024,
    messages => [#{role => <<"user">>, content => <<"What is 2+2?">>}]
}.
```

#### Get the whole message, or only its text

When you don't need the pieces, but still want the answer to start arriving
early (for example, to avoid a timeout on a long answer):

```erlang
{ok, Stream} = anthropic_client_messages:stream(Client, Params),
{ok, Message} = anthropic_message_stream:get_final_message(Stream),
io:format("stop reason: ~ts~n", [maps:get(<<"stop_reason">>, Message)]).
```

Only the text, with the text of every text block joined:

```erlang
{ok, Stream} = anthropic_client_messages:stream(Client, Params),
case anthropic_message_stream:get_final_text(Stream) of
    {ok, Text} -> io:format("~ts~n", [Text]);
    {error, no_text_content} -> io:format("The answer has no text, only tool calls.~n");
    {error, Reason} -> io:format("Failed: ~p~n", [Reason])
end.
```

#### Print the text and keep the message

`text_stream/3` gives you only the text. To print the text as it arrives and
also get the complete message at the end, read the derived events yourself:

```erlang
print_and_keep(Stream) ->
    case anthropic_message_stream:next(Stream) of
        {ok, #{type := text, text := Text}, Next} ->
            io:format("~ts", [Text]),
            print_and_keep(Next);
        {ok, _Event, Next} ->
            print_and_keep(Next);
        eos ->
            io:format("~n"),
            {ok, anthropic_message_stream:current_message_snapshot(Stream)};
        {error, Reason} ->
            {error, Reason}
    end.
```

At `eos`, the snapshot of the stream is the complete message. The message is
built from the same events, so no second request is sent. This is `run_final/0`
of [`examples/stream_example.erl`](../examples/stream_example.erl).

In the Python SDK, the same is `get_final_message()` after `text_stream`. That
does not work here: `text_stream/3` reads the stream to the end, and the
stream it was given is not changed by that.

#### Streaming a tool call

When the model calls a tool, the input of the call arrives in pieces of JSON.
You don't have to join them: the derived `content_block_stop` event carries
the whole block, with `input` already decoded into a map.

```erlang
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
{ok, Calls} = tool_calls(Stream, []).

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

Run the tool, then send its result back in a new request. The
[tool use guide](https://platform.claude.com/docs/en/agents-and-tools/tool-use/overview)
describes that loop. If the model sends JSON that does not parse, `next/1`
returns `{error, {invalid_tool_input, Json}}`.

#### Extended thinking

With [extended thinking](https://platform.claude.com/docs/en/build-with-claude/extended-thinking)
enabled, the model thinks before it answers, and the thinking is streamed
too, as `thinking` events before the `text` events:

```erlang
{ok, Stream} = anthropic_client_messages:stream(Client, Params#{
    max_tokens => 4096,
    thinking => #{type => <<"enabled">>, budget_tokens => 2048}
}),
print_thinking(Stream).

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

Call `close/1` when you don't need the rest of the answer, for example when
the user cancels it. The request is cancelled, so the rest is never received.
`current_message_snapshot/1` still gives the message as far as it got:

```erlang
{ok, Stream} = anthropic_client_messages:stream(Client, Params),
{ok, _MessageStart, Stream1} = anthropic_message_stream:next(Stream),
ok = anthropic_message_stream:close(Stream1),
Partial = anthropic_message_stream:current_message_snapshot(Stream1).
```

Don't call `next/1` on a stream after `close/1`. Calling `close/1` on a stream
that has already ended does no harm.

#### Errors in the middle of an answer

The API can fail after the answer has started, for example when it is
overloaded. The events that arrived before the error are returned first, then
`next/1` returns `{error, {api_error, Body}}`, where `Body` is the decoded
error:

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

The error types are listed in
[Errors](https://platform.claude.com/docs/en/api/errors). After an error the
stream is over; to try again, send the request again.

#### Reading in another process

A stream belongs to the process that opened it. To read an answer in a
separate process, for example to keep a `gen_server` free, open the stream in
that process and send the text to whoever needs it:

```erlang
start_reader(Client, Params, Parent) ->
    spawn_link(fun() ->
        {ok, Stream} = anthropic_client_messages:stream(Client, Params),
        Send = fun(Text, ok) -> Parent ! {text, self(), Text}, ok end,
        Result = anthropic_message_stream:text_stream(Send, ok, Stream),
        Parent ! {done, self(), Result}
    end).
```

The parent receives `{text, Reader, Text}` for each piece of text, then
`{done, Reader, {ok, ok}}`, or `{done, Reader, {error, Reason}}` if the stream
failed.

#### Timeouts

`recv_timeout` of the client (`60000` milliseconds by default) works
differently for a stream than for a request without streaming:

| Request | `recv_timeout` is the time allowed for |
|---------|----------------------------------------|
| `create/2` without `stream` | The whole answer. |
| `create/2` with `stream => true`, `stream/2` | The answer to start, and then each next part of it. |

So a stream can run much longer than `recv_timeout`, as long as the parts keep
coming. When no part arrives in time, `next/1` returns `{error, timeout}` and
the request is cancelled. `connect_timeout` is the time allowed to connect,
as for any request.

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

`anthropic_message_stream:next/1` also builds the message, which fails when
the events of the answer do not fit together:

| Result | When |
|--------|------|
| `{error, {unexpected_event, Type}}` | The first event is not `message_start`. |
| `{error, {unknown_content_block, Index}}` | An event belongs to a content block that never started. |
| `{error, {invalid_tool_input, Json}}` | The JSON input of a tool call does not parse once the call is complete. |
| `{error, {incomplete_tool_input, Index}}` | `message_stop` arrived while the tool call at `Index` had no `content_block_stop`. |
| `{error, {incomplete_message, Snapshot}}` | The response ended before `message_stop`, so the message is cut short. `Snapshot` is the message as far as it got. |

For a message stream, `eos` means `message_stop` was received, not just that the
HTTP body ended. `get_final_message/1` and `get_final_text/1` return
`{error, {incomplete_message, Snapshot}}` for a cut answer and never a partial
message as `{ok, _}`. To keep the partial text after a cut or a cancellation, use
the `Snapshot` of the error, or
[`current_message_snapshot/1`](#anthropic_message_streamcurrent_message_snapshot1)
of the stream you cancelled with `close/1`. A text block that was never closed
is not an error by itself: only a missing `message_stop` is. `anthropic_stream`
(raw events) does not know about messages and returns `eos` at the end of the body.

After `eos` or an error the stream is over and its request is closed. Don't
call `next/1` on it again.

## `anthropic_client_messages:stream/2`

```erlang
-spec stream(Client :: anthropic_client:client(), Params :: message_params()) ->
    {ok, anthropic_message_stream:stream()} | {error, term()}.
```

Creates a message and streams it, building the message while it is read. It
sends the same request as [`create/2`](#anthropic_client_messagescreate2) with
`stream => true`. The Python SDK equivalent is `client.messages.stream`.

`Client` and `Params` are the same as for `create/2`. You don't need to put
`stream` into `Params`; this function sets it.

Returns `{ok, Stream}` once the answer has started, or an error, see
[Opening a stream](#opening-a-stream). Read `Stream` with the functions of
`anthropic_message_stream` below, from the same process.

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

Returns the next raw event of a stream opened with
[`create/2`](#anthropic_client_messagescreate2) and `stream => true`. The
event is a map with binary keys, see [Events](#events). It waits up to
`recv_timeout` of the client for the next part of the answer.

Returns `{ok, Event, Next}`, `eos` when the answer is complete, or an error,
see [Reading a stream](#reading-a-stream). Pass `Next` to the following call.

```erlang
{ok, Stream} = anthropic_client_messages:create(Client, Params#{stream => true}),
{ok, #{<<"type">> := <<"message_start">>, <<"message">> := Message}, Stream1} =
    anthropic_stream:next(Stream),
io:format("message ~ts started~n", [maps:get(<<"id">>, Message)]).
```

A complete loop over all events is in
[Step by step](#step-by-step-print-an-answer-while-it-is-written).

## `anthropic_stream:next_raw/1`

Pulls one SSE event from the existing stream, returning
`{ok, Event, NextStream}`, `eos` or `{error, Reason}`. The event map contains
`event`, binary `data`, the last `id`, integer `retry` (or `undefined`) and
original `raw` lines without delimiters. Use this for pings, comments
attached to events, or data that should be inspected before JSON decoding.
Invalid UTF-8 terminates either pull mode with `{error, invalid_utf8}` after
release. If release cannot be confirmed, the pull returns the cleanup error.
Both pull functions consume the same stream. Use the handle returned by
the most recent pull and close it if stopping early.

## `anthropic_stream:close/1`

```erlang
-spec close(Stream :: anthropic_stream:stream()) -> ok | {error, cleanup_timeout | invalid_stream_owner}.
```

Stops a stream opened with `create/2` and `stream => true` before the answer
is complete. The request is cancelled and the rest of the answer is not read.
The driver discards late messages for this stream. Closing a stream that
has already ended does no harm. An unconfirmed cancellation returns
`{error, cleanup_timeout}`.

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

Returns the next event of a stream opened with
[`stream/2`](#anthropic_client_messagesstream2): a raw event with binary keys
or a derived event with atom keys, see
[The message while it is written](#the-message-while-it-is-written). Every
event read also updates the message the stream builds, see
[`current_message_snapshot/1`](#anthropic_message_streamcurrent_message_snapshot1).
The Python SDK equivalent is iterating over the stream: `for event in stream`.

Returns `{ok, Event, Next}`, `eos` when the answer is complete, or an error,
see [Reading a stream](#reading-a-stream). Pass `Next` to the following call.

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

Reads the rest of the stream and calls `Fun` with each new piece of text, like
`lists:foldl/3`: `Fun` gets the piece and the accumulator, and returns the new
accumulator. Everything else in the answer, such as tool calls or thinking,
is skipped. The Python SDK equivalent is `stream.text_stream`.

Returns `{ok, Acc}` with the last accumulator when the answer is complete, or
an error of [`next/1`](#anthropic_message_streamnext1).

Print the text as it arrives:

```erlang
{ok, Stream} = anthropic_client_messages:stream(Client, Params),
Print = fun(Text, ok) -> io:format("~ts", [Text]), ok end,
{ok, ok} = anthropic_message_stream:text_stream(Print, ok, Stream).
```

Count the pieces while printing them:

```erlang
Count = fun(Text, N) -> io:format("~ts", [Text]), N + 1 end,
{ok, Pieces} = anthropic_message_stream:text_stream(Count, 0, Stream).
```

If `Fun` raises, the stream is closed and the exception reaches the caller
with its class, reason and stacktrace. So `Fun` can also stop the answer early
with `throw/1`:

```erlang
Limit = fun(_Text, N) when N >= 100 -> throw(too_long);
           (Text, N) -> io:format("~ts", [Text]), N + 1
        end,
try anthropic_message_stream:text_stream(Limit, 0, Stream) of
    {ok, _Pieces} -> complete;
    {error, Reason} -> {error, Reason}
catch
    throw:too_long -> cut_off
end.
```

`text_stream/3` returns only the accumulator, not the message. To get both,
see [Print the text and keep the message](#print-the-text-and-keep-the-message).

## `anthropic_message_stream:get_final_message/1`

```erlang
-spec get_final_message(Stream :: anthropic_message_stream:stream()) ->
    {ok, #{binary() => json:decode_value()}} | {error, term()}.
```

Reads the rest of the stream and returns the complete message. The message is
the same map as the [Response](#response) of `create/2` without streaming:
`content` holds every content block, with the input of tool calls decoded, and
`usage` holds the final token counts. The Python SDK equivalent is
`stream.get_final_message()`.

Returns `{ok, Message}` only once `message_stop` arrived, an error of
[`next/1`](#anthropic_message_streamnext1) such as
`{error, {incomplete_message, Snapshot}}` when the answer was cut short, or
`{error, empty_stream}` when the answer ended without any event.

```erlang
{ok, Stream} = anthropic_client_messages:stream(Client, Params),
{ok, Message} = anthropic_message_stream:get_final_message(Stream),
#{<<"usage">> := #{<<"output_tokens">> := OutputTokens}} = Message.
```

## `anthropic_message_stream:get_final_text/1`

```erlang
-spec get_final_text(Stream :: anthropic_message_stream:stream()) ->
    {ok, binary()} | {error, term()}.
```

Reads the rest of the stream and returns the text of the message: the text of
every text block, joined. The Python SDK equivalent is
`stream.get_final_text()`.

Returns `{ok, Text}`, an error of
[`get_final_message/1`](#anthropic_message_streamget_final_message1), or
`{error, no_text_content}` when the message has no text block at all, because
the model only called a tool or only thought. Use `get_final_message/1` to
read such a message.

```erlang
{ok, Stream} = anthropic_client_messages:stream(Client, Params),
{ok, Text} = anthropic_message_stream:get_final_text(Stream),
io:format("~ts~n", [Text]).
```

## `anthropic_message_stream:current_message_snapshot/1`

```erlang
-spec current_message_snapshot(Stream :: anthropic_message_stream:stream()) ->
    #{binary() => json:decode_value()} | undefined.
```

Returns the message as built from the events read so far, without reading any
further. Before the first event it is `undefined`. While the answer is being
written, the last block of `content` is the one being written, and
`stop_reason` is `null`. After `eos` it is the complete message. The Python SDK
equivalent is `stream.current_message_snapshot`.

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

Stops a stream opened with `stream/2` before the answer is complete, the same
as [`anthropic_stream:close/1`](#anthropic_streamclose1). The message built so
far stays available from
[`current_message_snapshot/1`](#anthropic_message_streamcurrent_message_snapshot1).
The Python SDK equivalent is `stream.close()`. A successful close returns
`ok`. Handle `{error, cleanup_timeout}` if cleanup cannot be confirmed and
`{error, invalid_stream_owner}` if a different process attempts the close.

## Message batches

The `anthropic_client_messages_batches` module sends many Messages requests at
once for asynchronous processing, at half the token cost. It is the equivalent
of `client.messages.batches` in the
[Python SDK](https://platform.claude.com/docs/en/cli-sdks-libraries/sdks/python#message-batches).
See the
[batch processing guide](https://platform.claude.com/docs/en/build-with-claude/batch-processing).

The flow is create, poll, collect:

1. `create/2` sends the requests. Processing begins immediately.
2. `retrieve/2` returns the batch. Poll it until `processing_status` is `<<"ended">>`.
3. `results/2` returns one result per request.

```erlang
{ok, Client} = anthropic_client:new(#{}),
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

### Limits

| Limit | Value |
|-------|-------|
| Requests per batch | 100,000, or 256 MB, whichever is reached first. |
| Processing time | A batch ends when every request is done, or after 24 hours. Requests not done by then are `expired`. |
| Results | Available for 29 days after the batch was created. |
| `max_tokens` | At least `1` in every request. |

### Requests

Batch operations inherit the Client credentials, timeouts and TLS settings.
Only Batch creation sends the configured `anthropic-user-profile-id`. A
results request uses same-origin validation before sending credentials.

| Function | Method and URL |
|----------|----------------|
| `create/2` | `POST` `base_url` + `/v1/messages/batches` |
| `retrieve/2` | `GET` `base_url` + `/v1/messages/batches/{message_batch_id}` |
| `list/1`, `list/2` | `GET` `base_url` + `/v1/messages/batches`, with the query of [`list/2`](#anthropic_client_messages_batcheslist2) |
| `cancel/2` | `POST` `base_url` + `/v1/messages/batches/{message_batch_id}/cancel`, body `{}` |
| `delete/2` | `DELETE` `base_url` + `/v1/messages/batches/{message_batch_id}` |
| `results/2` | Retrieve the batch, then `GET` its expanded, same-origin `results_url` |

`message_batch_id` is a nonempty UTF-8 binary. The SDK percent-encodes
slash and literal percent so the ID occupies one URI segment. Dot segments,
escaped dot segments and semicolon-prefixed segments return
`{error, {invalid_option, path}}` before sending the affected request.
Empty IDs keep the existing ID validation error.

`anthropic_path:path_template/2` takes a binary template and atom-keyed
bindings with nonempty UTF-8 binary values. Path and query placeholders use
different RFC 3986 encoding rules. In the query, values encode ampersand and
equals so each binding stays within one value. The helper returns
`{ok, Target}` or `{error, invalid_template | invalid_bindings |
invalid_segment | {missing_binding, Name}}`, where `Name` is a binary.
The helper rejects URI fragments, user info, network-path references and
placeholders in the authority. The transport still checks the target origin.

### Common return values

| Result | When |
|--------|------|
| `{error, {http_error, Error}}` | The API answered with a status that is not 2xx. See [HTTP errors](#http-errors). |
| `{error, Reason}` | The request did not get an answer, for example a refused connection or a timeout. `Reason` is the transport error. |
| `{error, <<"Expected a non-empty binary value for message_batch_id but received ...">>}` | `MessageBatchId` is not a non-empty binary. No request is sent. |

The functions return these results and do not raise for them.

### Batch object

`create/2`, `retrieve/2` and `cancel/2` return a batch, and `list/2` returns a
list of them. A batch is a map with binary keys:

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

Creates a batch. It sends `POST /v1/messages/batches` with `Params` as the JSON
body and returns the new batch, with `processing_status` `<<"in_progress">>`.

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

`params` are checked by the API only while the batch is processed: a request
the Messages API would refuse is accepted here and ends as `errored` in the
results.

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

Returns the batch. The request is idempotent, so it is the one to poll for
completion. The Python SDK equivalent is `client.messages.batches.retrieve`.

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

`{ok, Batch}` is a [Batch object](#batch-object). See also
[Common return values](#common-return-values).

## `anthropic_client_messages_batches:list/2`

```erlang
-spec list(Client :: anthropic_client:client()) ->
    {ok, #{binary() => json:decode_value()}} | {error, term()}.
-spec list(Client :: anthropic_client:client(), Params :: list_params()) ->
    {ok, #{binary() => json:decode_value()}} | {error, term()}.
```

Returns one page of batches, the most recently created first. `list/1` is
`list(Client, #{})`. The Python SDK equivalent is `client.messages.batches.list`;
it returns one page and does not fetch the next ones by itself.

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

Cancels a batch that has not ended. The Python SDK equivalent is
`client.messages.batches.cancel`.

The batch moves to `processing_status` `<<"canceling">>` and `cancel_initiated_at`
is set. Requests already in progress may still complete, so the results can
mix `canceled` and `succeeded` requests. The batch then ends like any other.

`{ok, Batch}` is a [Batch object](#batch-object). See also
[Common return values](#common-return-values).

## `anthropic_client_messages_batches:delete/2`

```erlang
-spec delete(Client :: anthropic_client:client(), MessageBatchId :: binary()) ->
    {ok, #{binary() => json:decode_value()}} | {error, term()}.
```

Deletes a batch and its results. Only a batch that has ended can be deleted;
cancel an in-progress batch first. The Python SDK equivalent is
`client.messages.batches.delete`.

```erlang
{ok, #{<<"id">> => <<"msgbatch_01Q7rXk2WmNa9TfBv3LcYpHd">>,
       <<"type">> => <<"message_batch_deleted">>}} =
    anthropic_client_messages_batches:delete(Client, <<"msgbatch_01Q7rXk2WmNa9TfBv3LcYpHd">>).
```

A batch that was deleted gives a 404 `not_found_error` afterwards. See also
[Common return values](#common-return-values).

## `anthropic_client_messages_batches:results/2`

```erlang
-spec results(Client :: anthropic_client:client(), MessageBatchId :: binary()) ->
    {ok, [#{binary() => json:decode_value()}]} | {error, term()}.
```

Returns the results of a batch that has ended. The Python SDK equivalent is
`client.messages.batches.results`.

The SDK retrieves the batch first, expands any `{message_batch_id}` in
`results_url`, then downloads the JSONL. A relative URL resolves under the Client base path. An
absolute URL must match the Client scheme, host and effective port.
Cross-origin URLs are rejected before the second GET. Redirects are not
followed. The response is held in memory and each JSONL record becomes a map.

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

Example of the results of a batch with one valid request and one without
`max_tokens`:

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
