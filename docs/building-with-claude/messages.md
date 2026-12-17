# Messages

## `anthropic_client_messages:create/2`

Erlang specification.

```erlang
-spec create(Client :: anthropic_client:client(), Params :: message_params()) ->
    {ok, #{binary() => json:decode_value()} | anthropic_stream:stream()} | {error, term()}.
```

Creates a message. It sends `POST /v1/messages` with `Params` as the JSON body and returns the generated message. The model receives a list of input messages and generates the next message in the conversation, so the call works for a single question and for a stateless multi-turn conversation.

The Python SDK equivalent is `client.messages.create`, see its [pinned definitions](../PYTHON-ERLANG-API-MAPPING.md#messages).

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
| `messages` | `[message_param()]` | yes | Input messages, see [Messages](#messages-1). |
| `system` | `binary()` \| `[map()]` | no | System prompt: context and instructions for the model, such as a goal or a role. A list holds text blocks. This top-level prompt applies to the whole conversation. For supported model-specific placement inside a conversation, see [Mid-conversation messages](../context-management/mid-conversation-messages.md). |
| `stop_sequences` | `[binary()]` | no | Custom strings that make the model stop. When one is generated, `stop_reason` is `<<"stop_sequence">>` and `stop_sequence` holds the match. |
| `stream` | `boolean()` | no | Receive the answer as a stream of server-sent events, see [Streaming](../model-capabilities/streaming.md#streaming). With `true` the result is a stream to read the events from. Default `false`. |
| `tools` | `[map()]` | no | Definitions of tools the model may use. Each client tool has `name`, `description` and `input_schema` (a JSON schema). The model answers with `tool_use` blocks. |
| `tool_choice` | `map()` | no | How the model uses the tools: a specific tool, any tool, decide by itself, or no tools. |
| `thinking` | `map()` | no | Extended thinking configuration. When enabled, the response has `thinking` blocks before the answer. See [Extended thinking](../model-capabilities/thinking.md#extended-thinking) for adaptive and manual settings. |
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

- Send ordinary conversation turns as `<<"user">>` or `<<"assistant">>`. The service can merge consecutive turns with the same role. The pinned schema also describes `<<"system">>` with separate model and placement constraints.
- `content` is a binary or a list of content blocks, each with a `type`. A binary is shorthand for one block `#{type => <<"text">>, text => Binary}`, so these two message expressions are equivalent:

```text
#{role => <<"user">>, content => <<"Hello, Claude">>}
#{role => <<"user">>, content => [#{type => <<"text">>, text => <<"Hello, Claude">>}]}
```

- When the last message has the `assistant` role, the response continues directly from its content. This constrains the start of the answer.

Params fragment for a conversation with several turns:

Erlang map fragment.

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

`connect_timeout` and `recv_timeout` control the connection and response budgets. For an HTTPS origin, `cacertfile` replaces the system trust store, see [Server certificate verification](../reference/client.md#server-certificate-verification).

<a name="return-values-1"></a>

### Return values

| Result | When |
|--------|------|
| `{ok, Message}` | The API answered with a 2xx status. `Message` is the JSON body decoded into a map with binary keys, see [Response](#response). |
| `{ok, Stream}` | Only with `stream => true`: the answer has started. Read it with `anthropic_stream:next/1`, see [Streaming](../model-capabilities/streaming.md#streaming). |
| `{error, {invalid_response, Body}}` | The API answered with a 2xx status but the body is empty, is not JSON or is not a JSON object, for example the HTML page of a proxy. `Body` is the raw binary. |
| `{error, {http_error, Error}}` | The API answered with any other status. See [HTTP errors](../reference/errors.md#http-errors). |
| `{error, Reason}` | The request did not get an answer, for example a refused connection or a timeout. `Reason` is the transport error. |
| `{error, <<"Missed required fields for message API. Please provide model, max_tokens, messages.">>}` | `Params` has no `model`, `max_tokens` or `messages` key. No request is sent. |

`anthropic_client_messages:create/2` returns these results and does not raise for them.

### Response

`Message` is a map with binary keys.

Example of a decoded response:

Illustrative Erlang result.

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

## Send a request and continue the conversation

Preserve the assistant content when building the second turn. A top-level system prompt applies to both calls.

Add `src/messages_guide.erl` to your application. Its caller owns the Client.

```erlang
-module(messages_guide).
-export([run/1]).

run(Client) ->
    First = #{role => <<"user">>, content => <<"What is a renewable energy source?">>},
    Params = #{model => <<"claude-sonnet-5-5">>, max_tokens => 512,
               system => <<"Answer in one short paragraph.">>, messages => [First]},
    {ok, #{<<"content">> := Content}} = anthropic_client_messages:create(Client, Params),
    History = [First, #{role => <<"assistant">>, content => Content},
               #{role => <<"user">>, content => <<"Give a concrete example.">>}],
    {ok, #{<<"content">> := Reply}} =
        anthropic_client_messages:create(Client, Params#{messages => History}),
    [Text || #{<<"type">> := <<"text">>, <<"text">> := Text} <- Reply].
```

## Related documentation

- [Using the Messages API (Claude documentation)](https://platform.claude.com/docs/en/build-with-claude/working-with-messages)
- [Erlang documentation index](../README.md)
- [Messages request options](../reference/request-options.md)
