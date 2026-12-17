# Remote MCP servers

## Remote MCP servers

Claude connects to the remote server from the service. Pass named server definitions in beta Messages Params with a URL and any necessary server-specific authorization. Keep authorization values out of logs. An application-owned local session instead uses the [local MCP adapter](local-adapters.md).

## MCP connector

Configure `mcp_servers` and the associated MCP toolset definition as required by the service version. Verify the connector beta flag, access and supported tool configuration before sending it. The SDK serializes the request and returns the observed response. It does not manage the connector server or close its connections.

## Server definitions

Use `mcp_servers => [#{type => url, name => Name, url => Url}]` to configure a remote MCP server for the Anthropic service to use. The SDK serializes this configuration and sends it to Anthropic. Authorization tokens are optional and belong to the particular server definition.

## Send a connector request

Supply an authorized HTTPS MCP endpoint reachable by Anthropic. Use null when the server needs no token. Inspect mcp_tool_use and mcp_tool_result separately from the final text.

Add `src/remote_mcp_guide.erl` to your project. Pass an open Client. Its caller closes the Client when finished.

```erlang
-module(remote_mcp_guide).
-export([run/3]).

run(Client, Url, ServerToken) ->
    Name = <<"example-mcp">>,
    Server = #{type => url, name => Name, url => Url, authorization_token => ServerToken},
    {ok, #{<<"content">> := Blocks, <<"stop_reason">> := Stop}} =
        anthropic_client_beta_messages:create(Client, #{
            model => <<"claude-sonnet-5-5">>, max_tokens => 1024,
            betas => [<<"mcp-client-2025-11-20">>],
            mcp_servers => [Server],
            tools => [#{type => <<"mcp_toolset">>, mcp_server_name => Name}],
            messages => [#{role => <<"user">>, content => <<"Use the tools to tell me what this server can do.">>}]
        }),
    {Stop, Blocks}.
```

## Related documentation

- [Remote MCP servers (Claude documentation)](https://platform.claude.com/docs/en/agents-and-tools/remote-mcp-servers)
- [MCP connector (Claude documentation)](https://platform.claude.com/docs/en/agents-and-tools/mcp-connector)
- [Erlang documentation index](../README.md)
- [Beta headers and request options](../reference/request-options.md#beta-messages-and-message-batches)
