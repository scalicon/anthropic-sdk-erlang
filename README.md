# Anthropic SDK for Erlang

[![CI](https://github.com/scalicon/anthropic-sdk-erlang/actions/workflows/ci.yml/badge.svg)](https://github.com/scalicon/anthropic-sdk-erlang/actions/workflows/ci.yml)
[![Hex Docs](https://img.shields.io/badge/Hex-Docs-green)](https://hexdocs.pm/anthropic_sdk_erlang/)
[![Guides](https://img.shields.io/badge/Guides-blue)](https://scalicon.github.io/anthropic-erlang/sdk/latest/)
[![Hex.pm](https://img.shields.io/badge/Hex.pm-anthropic__sdk__erlang-purple)](https://hex.pm/packages/anthropic_sdk_erlang)

The Anthropic SDK for Erlang provides access to the [Claude API](https://docs.anthropic.com/en/api/) from Erlang applications.

## Documentation

- Full SDK documentation with built-in search at [https://scalicon.github.io/anthropic-erlang/sdk/latest/](https://scalicon.github.io/anthropic-erlang/sdk/latest/)
- [HexDocs](https://hexdocs.pm/anthropic_sdk_erlang/) — generated module, function and type reference.
- [Documentation](docs/README.md), [API reference](docs/API.md) and [Release notes](docs/RELEASE_NOTES.md)
- [Runnable examples](examples/README.md)
- [Python to Erlang API mapping](docs/PYTHON-ERLANG-API-MAPPING.md)

The SDK does not follow [HTTP redirects](docs/reference/errors.md#redirects). [Session Skills setup](docs/skills/api.md#session-skill-installation) supports ZIP, TAR, and TAR.GZ archives.

## Installation

These instructions are for the upcoming `0.1.0` release. The Hex package `anthropic_sdk_erlang` has yet to be published. The OTP application is `anthropic`.

For rebar3, add the dependency to `rebar.config`:

```erlang
{deps, [
    {anthropic, {pkg, anthropic_sdk_erlang}}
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

In a consuming Erlang application, add `anthropic` to the existing `applications` list in its `.app.src` file.

## Getting started

```sh
export ANTHROPIC_API_KEY="your-api-key"
```

For interactive use, start the application in your Erlang project:

```erlang
{ok, _} = application:ensure_all_started(anthropic).
```

Once `anthropic` and its dependencies are running, create a client and send a request to Claude.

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

Example output

```erlang
[#{<<"text">> => <<"2 + 2 = 4.">>, <<"type">> => <<"text">>}]
ok
```

In production, handle errors and ensure the Client closes even when a request fails. See [Client options and lifecycle](docs/reference/client.md#client-lifetime-and-extensions).

## Requirements

Erlang/OTP 27+

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md).

## Security

See [SECURITY.md](SECURITY.md).

## License

This project is licensed under the Apache License, Version 2.0. See the [LICENSE](LICENSE) file for details.
