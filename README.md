# Anthropic SDK for Erlang

Access the [Anthropic API](https://platform.claude.com/docs/en/api/overview) from
Erlang applications. Requires Erlang/OTP 27 or later.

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

## Usage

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

## License and security

[Apache License 2.0](https://github.com/scalicon/anthropic-sdk-erlang/blob/main/LICENSE) · [Reporting vulnerabilities](https://github.com/scalicon/anthropic-sdk-erlang/blob/main/SECURITY.md)
