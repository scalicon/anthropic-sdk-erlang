# API reference

## `anthropic_client:new/1`

```erlang
-spec new(Opts :: anthropic_client:opts()) -> {ok, anthropic_client:client()} | {error, binary()}.
```

Creates a client configuration for the Anthropic API. The client is a map with
atom keys that holds the credentials, the API URL, the API version and the
timeout and retry settings.

`Opts` is merged over the defaults, so every key you pass wins. Keys that are
not listed below are kept in the result unchanged.

```erlang
1> anthropic_client:new(#{api_key => "sk-ant-..."}).
{ok, #{api_key => "sk-ant-...",
       base_url => "https://api.anthropic.com",
       version => "2023-06-01",
       connect_timeout => 5000,
       recv_timeout => 60000,
       max_retries => 2,
       beta => [],
       anthropic_user_profile_id => "",
       anthropic_workspace_id => "",
       cacertfile => undefined}}
```

### Options

| Key | Type                            | Default | Description |
|-----|---------------------------------|---------|-------------|
| `api_key` | `string()`, non-empty           | `ANTHROPIC_API_KEY` environment variable | API key. See [API key resolution](#api-key-resolution). |
| `base_url` | `string()`                      | `"https://api.anthropic.com"` | Base URL of the API. |
| `version` | `string()`                      | `"2023-06-01"` | Value of the `anthropic-version` header. |
| `connect_timeout` | `non_neg_integer()`, milliseconds | `5000` | Time allowed to establish a connection. |
| `recv_timeout` | `non_neg_integer()`, milliseconds | `60000` | Time allowed to receive a response. |
| `max_retries` | `non_neg_integer()`             | `2` | Maximum number of retries for transient errors. |
| `beta` | `[string()]`                    | `[]` | List of beta feature flags. |
| `anthropic_user_profile_id` | `string()`                      | `""` | User profile ID to attribute the requests to. Use it when acting on behalf of a party other than your organization. `anthropic_client_messages:create/2` sends it as the `anthropic-user-profile-id` header. An empty string sends no header. |
| `anthropic_workspace_id` | `string()`                      | `""` | Workspace ID to select the Workspace for the requests, for example `"wrkspc_..."`. `anthropic_client_messages:create/2` sends it as the `anthropic-workspace-id` header. An empty string sends no header. |
| `cacertfile` | `file:filename()` | `undefined` | Path to a PEM file with the CA certificates the API server is verified against. See [Server certificate verification](#server-certificate-verification). |

`api_key` is checked by `anthropic_client:new/1`. The other options are used as given.

### API key resolution

The first match wins:

1. `api_key` in `Opts`. It must be a non-empty string, otherwise
   `{error, _}` is returned and the environment is not consulted.
2. The `ANTHROPIC_API_KEY` environment variable.

### Server certificate verification

`cacertfile` sets the trusted store for `https` requests. It is `undefined` by
default, and then no `ssl` option is passed to `httpc`, which leaves the
defaults of the OTP release in place:

| OTP | Default behaviour without `cacertfile` |
|-----|----------------------------------------|
| 26 and later | The server certificate is verified against the trust store of the operating system, and the hostname is checked. This is the default of `httpc`, which is `httpc:ssl_verify_host_options(true)`. |
| 25 and earlier | `{verify, verify_none}`. The connection is encrypted, but **any** certificate is accepted, so the API key can be read by anyone able to intercept the connection. Pass `cacertfile` on these releases. |

With `cacertfile` set, every request is made with:

```erlang
{ssl, [{verify, verify_peer},
       {cacertfile, CaCertFile},
       {customize_hostname_check,
        [{match_fun, public_key:pkix_verify_hostname_match_fun(https)}]}]}
```

Use it for a private CA, a corporate TLS proxy, or to verify the server on
OTP 25 and earlier. Only the certificates in that file are trusted, the store
of the operating system is then not consulted.

No client certificate is ever sent: the SDK sets neither `certfile` nor `cert`,
so it does not support mTLS.

The file is PEM. You can generate a self-signed one with a single `openssl`
command, or create a certificate signing request (CSR) and have it signed by a
certificate authority; both are described in
[Creating an RSA Public/Private Key Pair and Certificate](https://techdocs.broadcom.com/us/en/vmware-cis/vsphere/vsphere-sdks-tools/9-1/ovf-tool-user-s-guide/ovf-package-signing/creating-an-rsa-public-private-key-pair-and-certificate.html).
A certificate obtained from a CA may need to be converted to PEM first.

```erlang
{ok, Client} = anthropic_client:new(#{
    api_key => "sk-ant-...",
    cacertfile => "/etc/ssl/certs/corporate-ca.pem"
}).
```

### Return values

| Result | When |
|--------|------|
| `{ok, Client}` | A key was found. `Client` is a map with atom keys. |
| `{error, <<"api_key must be a non-empty string">>}` | `api_key` is in `Opts` but is not a non-empty string, for example `"sk-ant-..."`. |
| `{error, <<"ANTHROPIC_API_KEY is not set in config, app env, or environment">>}` | `Opts` has no `api_key` and the `ANTHROPIC_API_KEY` environment variable is not set. |

`anthropic_client:new/1` does not raise for a missing or invalid key. It returns
`{error, Reason}`, where `Reason` is a binary.

### Examples

Read the key from the environment:

```erlang
ok = os:putenv("ANTHROPIC_API_KEY", "sk-ant-..."),
{ok, Client} = anthropic_client:new(#{}).
```

Override defaults:

```erlang
{ok, Client} = anthropic_client:new(#{
    api_key => "sk-ant-...",
    recv_timeout => 600000,
    max_retries => 5
}).
```

Select a workspace and a user profile for every request made with the client:

```erlang
{ok, Client} = anthropic_client:new(#{
    api_key => "sk-ant-...",
    anthropic_workspace_id => "wrkspc_...",
    anthropic_user_profile_id => "<user profile id>"
}).
```

## `anthropic_client_messages:create/2`

```erlang
-spec create(Client :: anthropic_client:client(), Params ::message_params()) ->
    {ok, #{binary() => json:decode_value()}} | {error, term()}.
```

Creates a message. It sends `POST /v1/messages` with `Params` as the JSON body
and returns the generated message. The model receives a list of input messages
and generates the next message in the conversation, so the call works for a
single question and for a stateless multi-turn conversation.

The Python SDK equivalent is `client.messages.create`, see its
[usage example](https://platform.claude.com/docs/en/cli-sdks-libraries/sdks/python#usage).

`Client` is the map returned by `anthropic_client:new/1`. The client supplies the API key,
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

`message/2` sends:

| Part | Value |
|------|-------|
| URL | `base_url` of the client + `/v1/messages` |
| `content-type` | `application/json` |
| `x-api-key` | `api_key` of the client |
| `anthropic-version` | `version` of the client |
| `anthropic-user-profile-id` | `anthropic_user_profile_id` of the client, only when it is not `""` |
| `anthropic-workspace-id` | `anthropic_workspace_id` of the client, only when it is not `""` |
| body | `Params` encoded as JSON |

`connect_timeout` and `recv_timeout` of the client are the connect timeout and
the response timeout of the request. `cacertfile` of the client, when it is not
`undefined`, adds the `ssl` option that verifies the server, see
[Server certificate verification](#server-certificate-verification).

### Return values

| Result | When |
|--------|------|
| `{ok, Message}` | The API answered with a 2xx status. `Message` is the JSON body decoded into a map with binary keys, see [Response](#response). |
| `{error, {http_error, Error}}` | The API answered with any other status. See [HTTP errors](#http-errors). |
| `{error, Reason}` | The request did not get an answer, for example a refused connection or a timeout. `Reason` is the error from `httpc`. |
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

### HTTP errors

`Error` is a map:

| Key | Type | Description |
|-----|------|-------------|
| `status` | `integer()` | HTTP status code, for example `400`, `401`, `429`, `529`. |
| `request_id` | `string()` \| `undefined` | Value of the `request-id` response header. Quote it when you report a problem to Anthropic. |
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

`anthropic_client_messages:create/2` with `stream => true` makes the API answer with a stream of server-sent events, 
so that the first words arrive long before the message is finished.

There are two ways to read it, as in the
[Python SDK](https://platform.claude.com/docs/en/cli-sdks-libraries/sdks/python#streaming-responses):

| Erlang | Python | Gives |
|--------|--------|-------|
| `create(Client, Params#{stream => true})` | `client.messages.create(stream=True)` | `{ok, anthropic_stream:stream()}`: the raw events, nothing accumulated. |
| `stream(Client, Params)` | `client.messages.stream()` | `{ok, anthropic_message_stream:stream()}`: the raw events, the events derived from them and the message accumulated along the way. |

Either way the stream is read one event at a time with `next/1`, which returns
`{ok, Event, Stream}` with the stream to pass to the next call, then `eos`
once the answer is complete:

```erlang
{ok, Stream} = anthropic_client_messages:create(Client, #{
    model => <<"claude-haiku-4-5-20251001">>,
    max_tokens => 1024,
    messages => [#{role => <<"user">>, content => <<"What is 2+2?">>}],
    stream => true
}),
print(Stream).

print(Stream) ->
    case anthropic_stream:next(Stream) of
        {ok, #{<<"delta">> := #{<<"type">> := <<"text_delta">>, <<"text">> := Text}}, Next} ->
            io:format("~ts", [Text]),
            print(Next);
        {ok, _Event, Next} ->
            print(Next);
        eos ->
            ok;
        {error, _} = Error ->
            Error
    end.
```

The request is sent and its answer started by `create/2` or `stream/2`, so a
refused request fails there, before any event is read. The events are taken
from the mailbox of the process that opened the stream, so `next/1` must be
called from that process. `close/1` ends a stream before it is complete, for
example when the user has seen enough; the rest of the answer is never
received.

`recv_timeout` of the client is the time allowed between two parts of the
answer, not for the answer as a whole, so it does not limit how long a message
may take.

### Events

Each event is the JSON of the event decoded into a map with binary keys, and
its `type` says what it carries. An answer is a `message_start`, then a
`content_block_start`, any number of `content_block_delta` and a
`content_block_stop` per content block, then a `message_delta` and a
`message_stop`. Keep-alive events are not passed on. The events and their
fields are described in the
[streaming reference](https://platform.claude.com/docs/en/api/messages-streaming).

The text of the answer arrives in the `text_delta` of a `content_block_delta`:

```erlang
#{<<"type">> => <<"content_block_delta">>,
  <<"index">> => 0,
  <<"delta">> => #{<<"type">> => <<"text_delta">>, <<"text">> => <<"2 + 2 = ">>}}
```

### The message while it is written

`anthropic_client_messages:stream/2` accumulates the answer while it is read,
so it ends with the same message a request without `stream` returns. This is
the equivalent of `client.messages.stream` in the Python SDK. `Params` is the
same as for `create/2`; `stream` needs not be given.

`anthropic_message_stream:next/1` hands out each raw event first, then the
events derived from it, which carry what the message holds so far. A derived
event has atom keys and a raw one binary keys, so a clause can only match the
kind it means.

```erlang
{ok, Stream} = anthropic_client_messages:stream(Client, Params),
{ok, Message} = anthropic_message_stream:get_final_message(Stream).
```

The functions of `anthropic_message_stream` are named after the
[streaming helpers](https://platform.claude.com/docs/en/cli-sdks-libraries/sdks/python#streaming-helpers)
of the Python SDK:

| Erlang | Python | Does |
|--------|--------|------|
| `next/1` | `for event in stream` | Returns the next raw or derived event. |
| `text_stream/3` | [`stream.text_stream`](https://platform.claude.com/docs/en/cli-sdks-libraries/sdks/python#streaming-helpers) | Reads the rest of the stream and folds a function over the fragments of text. |
| `get_final_message/1` | [`stream.get_final_message()`](https://platform.claude.com/docs/en/cli-sdks-libraries/sdks/python#streaming-helpers) | Reads the rest of the stream and returns the message. |
| `current_message_snapshot/1` | `stream.current_message_snapshot` | Returns the message as it stands after the items read so far, `undefined` before the first one. |
| `close/1` | `stream.close()` | Closes the stream before it has ended. |
| `anthropic_message_accumulator:text/1` | `stream.get_final_text()` | Joins the text blocks of a complete message. |

| Derived event | Carries |
|---------------|---------|
| `#{type => text, index, text, snapshot}` | The fragment of text, and the text of the block so far. |
| `#{type => thinking, index, thinking, snapshot}` | The fragment of thinking, and the thinking of the block so far. |
| `#{type => input_json, index, partial_json, snapshot}` | The JSON fragment of a tool call, and the JSON collected so far. It is text: the arguments only parse once the call is complete. |
| `#{type => citation, index, citation, snapshot}` | The citation, and every citation of the block so far. |
| `#{type => signature, index, signature}` | The signature of a thinking block, which arrives whole. |
| `#{type => content_block_stop, index, content_block}` | The content block, complete. For a tool call its `input` is decoded by now. |
| `#{type => message_stop, message}` | The message, complete. |

A stream closed early with `anthropic_message_stream:close/1` keeps its
snapshot, `current_message_snapshot/1`, the message as far as it got.
`get_final_message/1` gives `{error, empty_stream}` when the answer carried no
event.

### Text only

`anthropic_message_stream:text_stream/3` reads the rest of the stream and
calls `Fun` with each fragment of text and nothing else, the equivalent of
[`text_stream`](https://platform.claude.com/docs/en/cli-sdks-libraries/sdks/python#streaming-helpers)
in the Python SDK. It returns `{ok, Acc}` or an error of `next/1`.

```erlang
{ok, Stream} = anthropic_client_messages:stream(Client, Params),
Print = fun(Text, ok) -> io:format("~ts", [Text]), ok end,
{ok, ok} = anthropic_message_stream:text_stream(Print, ok, Stream).
```

The text of a message that is already complete, however it was received, comes
from `anthropic_message_accumulator:text/1`, the equivalent of
`get_final_text()`. It joins every text block of the message, and a message
that carries none, because the turn was a tool call or a thinking block only,
gives `{error, no_text_content}`.

```erlang
{ok, Message} = anthropic_message_stream:get_final_message(Stream),
{ok, <<"2 + 2 = 4">>} = anthropic_message_accumulator:text(Message).
```

### Return values

Opening a stream with `create/2` or `stream/2`:

| Result | When |
|--------|------|
| `{ok, Stream}` | The answer has started. |
| `{error, {http_error, Error}}` | The API refused the request. See [HTTP errors](#http-errors). |
| `{error, timeout}` | The answer did not start within `recv_timeout`. |
| `{error, Reason}` | The request did not get an answer, for example a refused connection. `Reason` is the error from `httpc`. |
| `{error, <<"Missed required fields for message API. Please provide model, max_tokens, messages.">>}` | `Params` has no `model`, `max_tokens` or `messages` key. No request is sent. |

Reading it with `next/1`:

| Result | When |
|--------|------|
| `{ok, Event, Stream}` | The next event. Pass `Stream` to the next call. |
| `eos` | The answer is complete. |
| `{error, {api_error, Body}}` | The API reported an error in the middle of the answer, for example an overloaded server. `Body` is the decoded error. The events that arrived before it are handed out first. |
| `{error, timeout}` | No part of the answer arrived within `recv_timeout`. |
| `{error, Reason}` | The connection failed. `Reason` is the error from `httpc`. |

`anthropic_message_stream:next/1` can also give
`{error, {unexpected_event, Type}}` or `{error, {invalid_tool_input, Json}}`
when the answer itself is not well formed. After `eos` or an error the stream
is over; do not call `next/1` on it again.
