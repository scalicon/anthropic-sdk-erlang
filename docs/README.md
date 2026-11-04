# Anthropic SDK for Erlang

The Anthropic SDK for Erlang provides access to the
[Claude API](https://platform.claude.com/docs/en/api/overview) from Erlang
applications. Its client configuration follows the official
[Claude SDK for Python](https://platform.claude.com/docs/en/cli-sdks-libraries/sdks/python).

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

See [Server certificate verification](docs/API.md#server-certificate-verification).

## Streaming

`anthropic_client_messages:create/2` with `stream => true` makes the API answer with a stream of server-sent events, 
so that the first words arrive long before the message is finished.

```erlang
{ok, Stream} = anthropic_client_messages:create(Client, #{
    model => <<"claude-haiku-4-5-20251001">>,
    max_tokens => 1024,
    messages => [#{role => <<"user">>, content => <<"What is 2+2?">>}],
    stream => true
}),
{ok, Event, Stream1} = anthropic_stream:next(Stream).
```

This is the equivalent of
[streaming responses](https://platform.claude.com/docs/en/cli-sdks-libraries/sdks/python#streaming-responses)
in the Python SDK: the raw events, one per `next/1`, then `eos`.

Use `anthropic_client_messages:stream/2`, the equivalent of
`client.messages.stream`, to have the message accumulated while it is read:

```erlang
{ok, Stream} = anthropic_client_messages:stream(Client, Params),
{ok, Message} = anthropic_message_stream:get_final_message(Stream).
```

## Documentation

- [API reference](API.md): options, types, defaults, parameters, the response and errors.
- [Python SDK documentation](https://platform.claude.com/docs/en/cli-sdks-libraries/sdks/python)
- [Authentication](https://platform.claude.com/docs/en/manage-claude/authentication)
- [Claude API reference](https://platform.claude.com/docs/en/api/overview)
