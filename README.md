# Anthropic SDK for Erlang

The Anthropic SDK for Erlang provides access to the [Claude API](https://docs.anthropic.com/en/api/) from Erlang applications.

## Documentation

- [API reference](https://github.com/scalicon/anthropic-sdk-erlang/blob/main/docs/API.md) for supported operations, options, and limitations
- [Runnable examples](https://github.com/scalicon/anthropic-sdk-erlang/blob/main/examples/README.md)
- [Python to Erlang API mapping](https://github.com/scalicon/anthropic-sdk-erlang/blob/main/docs/PYTHON-ERLANG-API-MAPPING.md)

The SDK does not follow [HTTP redirects](https://github.com/scalicon/anthropic-sdk-erlang/blob/main/docs/API.md#redirects).
[Session Skills setup](https://github.com/scalicon/anthropic-sdk-erlang/blob/main/docs/API.md#local-workspace-file-tools) supports ZIP,
TAR, and TAR.GZ archives.

## Installation

These instructions are for the upcoming `0.1.0` release. The Hex package
`anthropic_sdk_erlang` has yet to be published. The OTP application is
`anthropic`.

For rebar3, add the dependency to `rebar.config`:

```erlang
{deps, [
    {anthropic, "0.1.0", {pkg, anthropic_sdk_erlang}}
]}.
```

For Erlang.mk, add these lines before `include erlang.mk`:

```makefile
DEPS += anthropic
dep_anthropic = hex 0.1.0 anthropic_sdk_erlang
```

For Mix, add this entry to `deps/0` in `mix.exs`:

```elixir
{:anthropic, "0.1.0", hex: :anthropic_sdk_erlang}
```

In a consuming Erlang application, add `anthropic` to the existing
`applications` list in its `.app.src` file.

## Getting started

```sh
export ANTHROPIC_API_KEY="your-api-key"
```

For interactive use, start the application in your Erlang shell:

```erlang
{ok, _} = application:ensure_all_started(anthropic).
```

```erlang
{ok, Client} = anthropic_client:new(#{
    api_key => os:getenv("ANTHROPIC_API_KEY") % Default; this option can be omitted.
}),
{ok, Message} = anthropic_client_messages:create(Client, #{
    model => <<"claude-haiku-4-5-20251001">>,
    max_tokens => 32,
    messages => [#{role => <<"user">>, content => <<"What is 2+2?">>}]
}),
io:format("~p~n", [maps:get(<<"content">>, Message)]),
ok = anthropic_client:close(Client).
```

In production, handle errors and ensure the Client closes even when a request
fails. See [Client options and lifecycle](https://github.com/scalicon/anthropic-sdk-erlang/blob/main/docs/API.md#anthropic_clientnew1).

## Requirements

Erlang/OTP 27+

## Contributing

See [CONTRIBUTING.md](https://github.com/scalicon/anthropic-sdk-erlang/blob/main/CONTRIBUTING.md).

## Security

See [SECURITY.md](https://github.com/scalicon/anthropic-sdk-erlang/blob/main/SECURITY.md).

## License

This project is licensed under the Apache License, Version 2.0. See the [LICENSE](https://github.com/anthropics/anthropic-sdk-python/blob/main/LICENSE) file for details.
