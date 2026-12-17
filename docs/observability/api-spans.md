# Claude API spans

The beta organization telemetry destinations resource manages service export destinations. For an authorized Client and bound destination ID, call `anthropic_client_beta_organization_telemetry_destinations:retrieve(Client, #{destination_id => Id})`. The resource includes its required beta automatically. The default result is a decoded service resource or a tagged error. Administrative privileges and any receiving collector remain application configuration.

## Configure and verify delivery

Prepare a compatible collector and authorize the organization operation. Create a destination, associate appropriate workspaces, and use the destination test operation to check delivery. Verify spans at the receiver. Successful creation of a destination record alone is insufficient. Delete temporary destinations only when your application owns them. Tracing correlation between the application and service is an explicit integration concern.

## Create and test a destination

Pass an authorized collector URL and workspace filter for your organization. Inspect the receiver for the test trace before deleting the destination created for the test.

Add `src/destination_guide.erl` to your application. Its caller owns the Client.

```erlang
-module(destination_guide).
-export([run/3, remove/2]).

run(Client, Endpoint, WorkspaceFilter) ->
    {ok, #{<<"id">> := Id}} =
        anthropic_client_beta_organization_telemetry_destinations:create(Client, #{
            endpoint_url => Endpoint, workspaces => WorkspaceFilter,
            traces => #{enabled => true, content_mode => <<"metadata_only">>}
        }),
    Test = anthropic_client_beta_organization_telemetry_destinations:test(
        Client, #{destination_id => Id}
    ),
    {Id, Test}.

remove(Client, Id) ->
    anthropic_client_beta_organization_telemetry_destinations:delete(
        Client, #{destination_id => Id}
    ).
```

## Related documentation

- [Get Claude API spans (Claude documentation)](https://platform.claude.com/docs/en/manage-claude/opentelemetry/api)
- [Erlang documentation index](../README.md)
- [Client lifecycle and extensions](../reference/client.md#client-lifetime-and-extensions)
