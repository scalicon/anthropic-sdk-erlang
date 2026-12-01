# Anthropic SDK for Erlang

The Anthropic SDK for Erlang provides access to the
[Claude API](https://platform.claude.com/docs/en/api/overview) from Erlang
applications. Its client configuration follows the official
[Claude SDK for Python](https://platform.claude.com/docs/en/cli-sdks-libraries/sdks/python).

## Requirements

Erlang/OTP 27 or later. OTP 26 and earlier are not supported. The SDK has no
runtime dependencies besides `kernel`, `stdlib`, `inets` and `ssl`. CI builds
and tests it on OTP 27, 28 and 29.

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

## TLS

Requests to `https://api.anthropic.com` are verified with the trust store of
the operating system, which `httpc` uses by default from OTP 26. Nothing needs
to be configured.

A private CA, a corporate TLS proxy, or an OTP release up to 25, where `httpc`
verifies no certificate at all, needs `cacertfile`:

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

## Documentation

- [API reference](API.md): options, types, defaults, parameters, the response, errors and streaming.
- [Examples](../examples): complete programs to run.
- [Python SDK documentation](https://platform.claude.com/docs/en/cli-sdks-libraries/sdks/python)
- [Authentication](https://platform.claude.com/docs/en/manage-claude/authentication)
- [Claude API reference](https://platform.claude.com/docs/en/api/overview)
