# anthropic-sdk-erlang

See the [Python to Erlang API mapping](docs/PYTHON-ERLANG-API-MAPPING.md) for the corresponding pinned Python definitions.

An Erlang/OTP SDK for the Anthropic API with buffered Messages, streaming, and
Message Batches. HTTP transport uses Gun and Cowlib.

Requires Erlang/OTP 27 or later.

## Quick start

Add the SDK to the `deps` of your `rebar.config`:

```erlang
{deps, [
    {anthropic, {git, "https://github.com/scalicon/anthropic-sdk-erlang.git", {branch, "main"}}}
]}.
```

Set `ANTHROPIC_API_KEY` through your environment or secret manager. Start
`rebar3 shell` from your project and run:

```erlang
{ok, _} = application:ensure_all_started(anthropic),
case anthropic_client:new(#{}) of
    {ok, Client} ->
        try
            case anthropic_client_messages:create(Client, #{
                model => <<"claude-haiku-4-5-20251001">>,
                max_tokens => 32,
                messages => [#{role => <<"user">>, content => <<"What is 2+2?">>}]
            }) of
                {ok, Message} -> io:format("~p~n", [maps:get(<<"content">>, Message)]);
                {error, Reason} -> io:format("Request failed: ~p~n", [Reason])
            end
        after
            ok = anthropic_client:close(Client)
        end;
    {error, Reason} ->
        io:format("Client setup failed: ~p~n", [Reason])
end.
```

The Client owns a supervised context. Close it when finished, including when a
request or stream fails. Closing a stream releases that request. Closing any
Client view closes the shared context. See [Client options and lifecycle](docs/API.md#anthropic_clientnew1).

## What is implemented

- `anthropic_client_messages:create/2`: the Messages API, with `stream => true` for raw server-sent events.
- `anthropic_client_messages:stream/2`: a message stream with text, tool-input and final-message helpers.
- Generic HTTP methods with explicit metadata mode, and bounded SDK retries.
- Redirects are never followed; TLS verification can use your own CA file.

Beta resource APIs and many other Python SDK APIs are still pending.

## Documentation

- [Overview](docs/README.md) and [API reference](docs/API.md)
- [Examples](examples)
- [Contributing, build and test instructions](CONTRIBUTING.md): `rebar3 compile`, `rebar3 ct`, `rebar3 check`

## License

[Apache License 2.0](LICENSE)
