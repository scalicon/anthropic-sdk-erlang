# Managed Agents

The direct Client exposes beta Agents, Sessions, Environments, Skills and supporting resources through native Erlang modules. Start with credentials permitted to use the relevant workspace. Use the [resource directory](../reference/resources.md#beta-managed-resources) for API families, [Sessions](sessions.md) for events and tools, and [workers](workers.md) for environment work. Resource names that mention a cloud provider do not add a provider transport.

## Start a managed session

Use a workspace authorized for Managed Agents. Keep the returned IDs, then read the Session events. After the session finishes, archive only the objects created for the example.

Add `src/managed_agent_guide.erl` to your application. Its caller owns the Client.

```erlang
-module(managed_agent_guide).
-export([run/1, archive/2]).

run(Client) ->
    {ok, #{<<"id">> := Env}} = anthropic_client_beta_environments:create(
        Client, #{name => <<"Erlang demo environment">>}
    ),
    {ok, #{<<"id">> := Agent, <<"version">> := Version}} =
        anthropic_client_beta_agents:create(Client, #{
            name => <<"Erlang demo agent">>, model => <<"claude-sonnet-5-5">>
        }),
    {ok, #{<<"id">> := Session}} = anthropic_client_beta_sessions:create(Client, #{
        environment_id => Env, agent => #{type => <<"agent">>, id => Agent, version => Version}
    }),
    {ok, _} = anthropic_client_beta_sessions_events:send(Client, #{
        session_id => Session,
        events => [#{type => <<"user.message">>,
                     content => [#{type => <<"text">>, text => <<"Hello Claude!">>}]}]
    }),
    {Env, Agent, Session}.

archive(Client, {Env, Agent, Session}) ->
    #{session => anthropic_client_beta_sessions:archive(Client, #{session_id => Session}),
      agent => anthropic_client_beta_agents:archive(Client, #{agent_id => Agent}),
      environment => anthropic_client_beta_environments:archive(Client, #{environment_id => Env})}.
```

## Related documentation

- [Claude Managed Agents overview](https://platform.claude.com/docs/en/managed-agents/overview)
- [Erlang documentation index](../README.md)
- [Beta managed resources](../reference/resources.md#beta-managed-resources)
