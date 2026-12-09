# anthropic-sdk-erlang

See the [Python to Erlang API mapping](docs/PYTHON-ERLANG-API-MAPPING.md) for the corresponding pinned Python definitions.

A pure Erlang/OTP SDK for the Anthropic API, featuring streaming, tool use, and zero external runtime dependencies.

Requires Erlang/OTP 27 or later.

## Quick start

Add the SDK to the `deps` of your `rebar.config`:

```erlang
{deps, [
    {anthropic, {git, "https://github.com/scalicon/anthropic-sdk-erlang.git", {branch, "main"}}}
]}.
```

Start the `anthropic` application (it starts `inets` and `ssl`), then send a request:

```erlang
{ok, _} = application:ensure_all_started(anthropic),
{ok, Client} = anthropic_client:new(#{api_key => "sk-ant-..."}),
{ok, Message} = anthropic_client_messages:create(Client, #{
    model => <<"claude-haiku-4-5-20251001">>,
    max_tokens => 1024,
    messages => [#{role => <<"user">>, content => <<"What is 2+2?">>}]
}),
io:format("~p~n", [maps:get(<<"content">>, Message)]).
```

Without `api_key`, the key is read from the `ANTHROPIC_API_KEY` environment variable.

## What is implemented

- `anthropic_client_messages:create/2`: the Messages API, with `stream => true` for raw server-sent events.
- `anthropic_client_messages:stream/2`: a message stream with text, tool-input and final-message helpers.
- Retries of transient errors (`max_retries`).
- Redirects are never followed; TLS verification can use your own CA file.

Not implemented: beta features and the other APIs of the Python SDK. This SDK is not a full
port of it.

## Documentation

- [Overview](docs/README.md) and [API reference](docs/API.md)
- [Examples](examples)
- [Contributing, build and test instructions](CONTRIBUTING.md): `rebar3 compile`, `rebar3 ct`, `rebar3 check`
