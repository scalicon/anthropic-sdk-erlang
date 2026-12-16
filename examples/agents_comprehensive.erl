%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(agents_comprehensive).

-moduledoc """
Use versioned agents, a Vault credential, remote MCP, Skills and a custom tool in one Session.

Requires Managed Agents, Skills and Vault permissions and a restricted GitHub token. Export GITHUB_TOKEN before starting the shell. Remote MCP calls use this credential. The callback temperature is demonstration data. Archive or delete only the IDs printed by this run if it is interrupted.

From the project root:

```text
$ export ANTHROPIC_API_KEY='your-api-key'
$ export GITHUB_TOKEN='your-restricted-github-token'
$ rebar3 shell
1> {ok, _} = application:ensure_all_started(anthropic).
2> c("examples/agents_comprehensive.erl").
3> agents_comprehensive:run(<<"examples/data/greeting-SKILL.md">>).
```

Copy the Erlang commands into the shell:

```erlang
{ok, _} = application:ensure_all_started(anthropic).
c("examples/agents_comprehensive.erl").
agents_comprehensive:run(<<"examples/data/greeting-SKILL.md">>).
```

Example output (expected shape, live NOT RUN)

```erlang
% Version metadata and Session events shortened.
Versions: #{<<"data">> => [#{<<"version">> => 2}]}
Created session sesn_..., agent agent_..., environment env_..., skill skill_..., vault vlt_..., credential cred_...
#{<<"type">> => <<"session.status_idle">>}
ok
```
""".

-export([run/1]).

-define(MCP_SERVER_NAME, <<"github">>).
-define(MCP_SERVER_URL, <<"https://api.githubcopilot.com/mcp/">>).
-define(PROMPT, <<
    "Hi! List every tool and skill you have access to, grouped by where they "
    "came from (built-in toolset, custom tool, MCP server, skills)."
>>).

-doc "Use versioned agents, a Vault credential, remote MCP, Skills and a custom tool in one Session.".
-spec run(file:filename_all()) -> ok | {error, term()}.
run(SkillPath) ->
    {ok, Client} = anthropic_client:new(#{
        api_key => os:getenv("ANTHROPIC_API_KEY") % Default; this option can be omitted.
    }),
    Token = os:getenv("GITHUB_TOKEN"),
    true = is_list(Token) andalso Token =/= [],
    % Create an environment and store the remote MCP credential in a Vault.
    {ok, #{<<"id">> := Environment}} = anthropic_client_beta_environments:create(Client, #{
        name => <<"erlang-comprehensive-example">>
    }),
    {ok, #{<<"id">> := Vault}} = anthropic_client_beta_vaults:create(Client, #{
        display_name => <<"erlang-comprehensive-example">>
    }),
    {ok, #{<<"id">> := Credential}} = anthropic_client_beta_vaults_credentials:create(Client, #{
        vault_id => Vault,
        display_name => <<"github-mcp">>,
        auth => #{
            type => <<"static_bearer">>,
            mcp_server_url => ?MCP_SERVER_URL,
            token => unicode:characters_to_binary(Token)
        }
    }),
    % Upload a custom skill.
    {ok, #{<<"id">> := Skill}} = anthropic_client_skills:create(Client, #{
        display_name => <<"erlang-example-greeting">>,
        files => [
            #{
                path => <<"greeting/SKILL.md">>,
                source => #{file => SkillPath},
                content_type => <<"text/markdown">>
            }
        ]
    }),
    % Create version one with built-in, remote MCP and custom tools.
    {ok, #{<<"id">> := Agent, <<"version">> := Version}} = anthropic_client_beta_agents:create(
        Client, #{
            name => <<"erlang-comprehensive-agent">>,
            model => <<"claude-sonnet-5-5">>,
            system => <<"You are a helpful assistant.">>,
            mcp_servers => [#{type => <<"url">>, name => ?MCP_SERVER_NAME, url => ?MCP_SERVER_URL}],
            tools => [
                #{type => <<"agent_toolset_20260401">>},
                #{type => <<"mcp_toolset">>, mcp_server_name => ?MCP_SERVER_NAME},
                #{
                    type => <<"custom">>,
                    name => <<"get_weather">>,
                    description => <<"Look up the current weather for a city.">>,
                    input_schema => #{
                        type => <<"object">>,
                        properties => #{city => #{type => <<"string">>}},
                        required => [<<"city">>]
                    }
                }
            ]
        }
    ),
    % Update the agent and pin the Session to the resulting version.
    {ok, #{<<"version">> := NextVersion}} = anthropic_client_beta_agents:update(Client, #{
        agent_id => Agent,
        version => Version,
        skills => [
            #{type => <<"custom">>, skill_id => Skill},
            #{type => <<"anthropic">>, skill_id => <<"xlsx">>}
        ]
    }),
    {ok, Versions} = anthropic_client_beta_agents_versions:list(Client, #{agent_id => Agent}),
    io:format("Versions: ~p~n", [Versions]),
    {ok, #{<<"id">> := Session}} = anthropic_client_beta_sessions:create(Client, #{
        environment_id => Environment,
        agent => #{type => <<"agent">>, id => Agent, version => NextVersion},
        vault_ids => [Vault]
    }),
    io:format(
        "Created session ~s, agent ~s, environment ~s, skill ~s, vault ~s, credential ~s~n",
        [Session, Agent, Environment, Skill, Vault, Credential]
    ),
    {ok, _} = anthropic_client_beta_sessions_events:send(Client, #{
        session_id => Session,
        events => [
            #{
                type => <<"user.message">>,
                content => [
                    #{
                        type => <<"text">>,
                        text => ?PROMPT
                    }
                ]
            }
        ]
    }),
    {ok, Stream} = anthropic_client_beta_sessions_events:stream(Client, #{session_id => Session}),
    Outcome = handle_events(Stream, Client, Session),
    ok = anthropic_stream:close(Stream),
    {ok, _} = anthropic_client_beta_sessions:archive(Client, #{session_id => Session}),
    {ok, _} = anthropic_client_beta_agents:archive(Client, #{agent_id => Agent}),
    {ok, _} = anthropic_client_skills:delete(Client, #{skill_id => Skill}),
    {ok, _} = anthropic_client_beta_vaults_credentials:delete(Client, #{
        vault_id => Vault, credential_id => Credential
    }),
    {ok, _} = anthropic_client_beta_vaults:archive(Client, #{vault_id => Vault}),
    {ok, _} = anthropic_client_beta_environments:archive(Client, #{environment_id => Environment}),
    ok = anthropic_client:close(Client),
    Outcome.

-doc "Answer custom tool calls and stop at terminal idle, service error or EOF.".
-spec handle_events(anthropic_stream:stream(), anthropic_client:client(), binary()) ->
    ok | {error, term()}.
handle_events(Stream, Client, Session) ->
    case anthropic_stream:next(Stream) of
        {ok,
            #{
                <<"type">> := <<"agent.custom_tool_use">>,
                <<"name">> := <<"get_weather">>,
                <<"id">> := Id
            },
            Next} ->
            {ok, _} = anthropic_client_beta_sessions_events:send(Client, #{
                session_id => Session,
                events => [
                    #{
                        type => <<"user.custom_tool_result">>,
                        custom_tool_use_id => Id,
                        content => [#{type => <<"text">>, text => <<"{\"temperature_c\": 14}">>}]
                    }
                ]
            }),
            handle_events(Next, Client, Session);
        {ok,
            #{
                <<"type">> := <<"session.status_idle">>,
                <<"stop_reason">> := #{<<"type">> := <<"requires_action">>}
            },
            Next} ->
            handle_events(Next, Client, Session);
        {ok, #{<<"type">> := <<"session.status_idle">>} = Event, _} ->
            io:format("~p~n", [Event]);
        {ok, #{<<"type">> := <<"session.error">>} = Event, _} ->
            {error, Event};
        {ok, Event, Next} ->
            io:format("~p~n", [Event]),
            handle_events(Next, Client, Session);
        eos ->
            {error, missing_idle_event};
        {error, _} = Error ->
            Error
    end.
