# Connect to the API

Export `ANTHROPIC_API_KEY` before starting Erlang. Omit credentials in `anthropic_client:new/1` to use environment lookup. Explicit keys and static auth tokens are Erlang strings. Server credentials, base URL and TLS trust are separate settings.

For application-supplied, expiring tokens, configure the [credential callback](../reference/client.md#credential-providers). Review the [precedence rules](../reference/client.md#api-key-resolution) before mixing environment variables and Client options. Automatic CLI sign-in discovery and built-in workload identity exchange are unavailable.

## Configure the Client

```sh
export ANTHROPIC_API_KEY="your-api-key"
```

In application code, construct the Client explicitly. Omit the key to use environment resolution or use `auth_token` with an application-supplied string token.

```erlang
-module(auth_guide).
-export([open/0, open_with_token/1]).

open() ->
    anthropic_client:new(#{
        api_key => os:getenv("ANTHROPIC_API_KEY") % Default; this option can be omitted.
    }).

open_with_token(Token) ->
    anthropic_client:new(#{auth_token => Token}).
```

Use the returned Client in your request code and close it when finished.

## Related documentation

- [Connect to the API (Claude documentation)](https://platform.claude.com/docs/en/manage-claude/authentication)
- [Erlang documentation index](../README.md)
- [Client configuration and lifecycle](../reference/client.md)
