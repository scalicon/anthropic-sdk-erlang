# Anthropic SDK for Erlang

The Anthropic SDK for Erlang provides access to the
[Claude API](https://platform.claude.com/docs/en/api/overview) from Erlang
applications. Its client configuration follows the official
[Claude SDK for Python](https://platform.claude.com/docs/en/cli-sdks-libraries/sdks/python).

## Requirements

Erlang/OTP 27 or later. OTP 26 and earlier are not supported. The SDK has no
runtime dependencies besides `kernel`, `stdlib`, `inets` and `ssl`; start the
`anthropic` application before sending requests:

```erlang
{ok, _} = application:ensure_all_started(anthropic).
```

## Usage

`anthropic_client_messages:create/2` is the equivalent of `client.messages.create`
in the [Python SDK](https://platform.claude.com/docs/en/cli-sdks-libraries/sdks/python#usage).

```erlang
%% The key is read from the ANTHROPIC_API_KEY environment variable
%% when `api_key` is not given.
{ok, Client} = anthropic_client:new(#{api_key => "sk-ant-..."}),

{ok, Message} = anthropic_client_messages:create(Client, #{
    model => <<"claude-haiku-4-5-20251001">>,
    max_tokens => 1024,
    messages => [#{role => <<"user">>, content => <<"What is 2+2?">>}]
}),

io:format("~p~n", [maps:get(<<"content">>, Message)]).
%% [#{<<"type">> => <<"text">>, <<"text">> => <<"2 + 2 = 4">>}]
```

Both functions return `{error, Reason}` instead of raising. See the
[API reference](API.md) for the options, the parameters and the errors.

## Message batches

`anthropic_client_messages_batches` is the equivalent of `client.messages.batches`
in the [Python SDK](https://platform.claude.com/docs/en/cli-sdks-libraries/sdks/python#message-batches).
A batch takes many Messages requests, each with a `custom_id` and the same
`params` as `anthropic_client_messages:create/2`:

```erlang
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
}).
```

Once the batch has been processed, which `retrieve/2` shows with
`processing_status` `<<"ended">>`, read the results with `results/2`:

```erlang
{ok, #{<<"processing_status">> := <<"ended">>}} =
    anthropic_client_messages_batches:retrieve(Client, BatchId),
{ok, Results} = anthropic_client_messages_batches:results(Client, BatchId),
[io:format("~s: ~p~n", [Id, maps:get(<<"content">>, Message)])
 || #{<<"custom_id">> := Id,
      <<"result">> := #{<<"type">> := <<"succeeded">>, <<"message">> := Message}} <- Results].
```

`list/1,2`, `cancel/2` and `delete/2` complete the API. See
[Message batches](API.md#message-batches) in the API reference.

## TLS

Requests to `https://api.anthropic.com` are verified with the trust store of
the operating system, which `httpc` uses by default. Nothing needs to be
configured.

A private CA or a corporate TLS proxy needs `cacertfile`:

```erlang
{ok, Client} = anthropic_client:new(#{
    api_key => "sk-ant-...",
    cacertfile => "/etc/ssl/certs/corporate-ca.pem"
}).
```

See [Server certificate verification](API.md#server-certificate-verification).

## Streaming

With streaming, the answer arrives in small parts while it is being written,
so you can show the first words long before the message is finished.
`anthropic_client_messages:stream/2` is the equivalent of
`client.messages.stream` in the
[Python SDK](https://platform.claude.com/docs/en/cli-sdks-libraries/sdks/python#streaming-helpers):

```erlang
{ok, Stream} = anthropic_client_messages:stream(Client, #{
    model => <<"claude-haiku-4-5-20251001">>,
    max_tokens => 1024,
    messages => [#{role => <<"user">>, content => <<"Write a haiku about Erlang.">>}]
}),

%% Print each piece of text as it arrives.
Print = fun(Text, ok) -> io:format("~ts", [Text]), ok end,
{ok, ok} = anthropic_message_stream:text_stream(Print, ok, Stream).
```

To get the raw events of the API instead, pass `stream => true` to
`anthropic_client_messages:create/2`, the equivalent of
`client.messages.create(stream=True)`, and read them with
`anthropic_stream:next/1`. A complete program is in
[`examples/stream_example.erl`](../examples/stream_example.erl).

See [Streaming](API.md#streaming) for a step-by-step guide, the events, tool
calls, extended thinking, errors and timeouts.

## Python SDK equivalents

If you know the [Python SDK](https://platform.claude.com/docs/en/cli-sdks-libraries/sdks/python),
this table shows where each call lives in Erlang.

| Python | Erlang | Notes |
|--------|--------|-------|
| `anthropic.Anthropic(api_key=..., base_url=..., max_retries=...)` | [`anthropic_client:new/1`](API.md#anthropic_clientnew1) | Options are a map: `api_key`, `base_url`, `connect_timeout`, `recv_timeout`, `max_retries`. |
| `client.messages.create(...)` | [`anthropic_client_messages:create/2`](API.md#anthropic_client_messagescreate2) | Parameters are a map with atom keys. The message is a map with binary keys. |
| `client.messages.create(..., stream=True)` | `anthropic_client_messages:create(Client, Params#{stream => true})` | Returns an `anthropic_stream:stream()` of raw events. |
| `client.messages.stream(...)` | [`anthropic_client_messages:stream/2`](API.md#anthropic_client_messagesstream2) | Returns an `anthropic_message_stream:stream()`. |
| `for event in stream` (raw stream) | [`anthropic_stream:next/1`](API.md#anthropic_streamnext1) | Returns `{ok, Event, Stream}`, then `eos`. |
| `for event in stream` (message stream) | [`anthropic_message_stream:next/1`](API.md#anthropic_message_streamnext1) | Raw and derived events. |
| `stream.text_stream` | [`anthropic_message_stream:text_stream/3`](API.md#anthropic_message_streamtext_stream3) | Takes a fold function and an accumulator. |
| `stream.get_final_message()` | [`anthropic_message_stream:get_final_message/1`](API.md#anthropic_message_streamget_final_message1) | |
| `stream.get_final_text()` | [`anthropic_message_stream:get_final_text/1`](API.md#anthropic_message_streamget_final_text1) | |
| `stream.current_message_snapshot` | [`anthropic_message_stream:current_message_snapshot/1`](API.md#anthropic_message_streamcurrent_message_snapshot1) | |
| `stream.close()` | [`anthropic_stream:close/1`](API.md#anthropic_streamclose1), [`anthropic_message_stream:close/1`](API.md#anthropic_message_streamclose1) | |
| `except anthropic.APIError` | `{error, Reason}` | Nothing is raised. HTTP errors are `{error, {http_error, #{status, request_id, body}}}`. |

The streaming differences are listed in
[Differences from the Python SDK](API.md#differences-from-the-python-sdk).

## Documentation

- [API reference](API.md): options, types, defaults, parameters, the response, errors and streaming.
- [Examples](../examples): complete programs to run.
- [Batch processing guide](https://platform.claude.com/docs/en/build-with-claude/batch-processing)
- [Python SDK documentation](https://platform.claude.com/docs/en/cli-sdks-libraries/sdks/python)
- [Authentication](https://platform.claude.com/docs/en/manage-claude/authentication)
- [Claude API reference](https://platform.claude.com/docs/en/api/overview)
