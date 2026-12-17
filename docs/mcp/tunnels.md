# MCP tunnels

## Overview

`anthropic_client_beta_tunnels:retrieve/2` takes `#{tunnel_id => Id}`. It returns a resource response or an error. The module also manages tunnel creation, listing, archival, token retrieval and token rotation. Certificate operations have their own resource module. The SDK supplies the required tunnel beta by default. Use the same Client and resource option conventions as other beta operations.

## Claude Platform

Use the platform's tunnel setup and connector instructions. The SDK manages tunnel API records and does not start a tunnel connector. Keep issued credentials under application ownership.

## Claude Enterprise

Enterprise tunnel setup and entitlements are controlled by that platform. The management bindings do not imply an Erlang connector for Enterprise.

For a platform tunnel, provision the tunnel record and credentials first, run the platform connector under application control, then use the tunneled service from appropriate MCP configuration. Verifying the management record does not establish a connected tunnel or a usable remote MCP tool.

## Create a tunnel record

Use authorized credentials. The management operation creates a record but does not connect a tunnel agent. Keep revealed tokens out of logs. Archive the test tunnel when it is no longer needed.

Add `src/tunnel_guide.erl` to your application. Its caller owns the Client.

```erlang
-module(tunnel_guide).
-export([run/2, reveal/2]).

run(Client, Name) ->
    {ok, #{<<"id">> := Id}} = anthropic_client_beta_tunnels:create(
        Client, #{display_name => Name}
    ),
    {Id, anthropic_client_beta_tunnels:retrieve(Client, #{tunnel_id => Id})}.

reveal(Client, Id) ->
    anthropic_client_beta_tunnels:reveal_token(Client, #{tunnel_id => Id}).
```

## Related documentation

- [Overview (Claude documentation)](https://platform.claude.com/docs/en/agents-and-tools/mcp-tunnels/overview)
- [Claude Platform (Claude documentation)](https://platform.claude.com/docs/en/agents-and-tools/mcp-tunnels/claude-platform/overview)
- [Claude Enterprise (Claude documentation)](https://platform.claude.com/docs/en/agents-and-tools/mcp-tunnels/claude-enterprise/overview)
- [Erlang documentation index](../README.md)
- [Beta headers and request options](../reference/request-options.md#beta-messages-and-message-batches)
