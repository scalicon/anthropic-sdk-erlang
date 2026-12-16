%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(agents_with_files).

-moduledoc """
Upload a CSV, mount it in a Managed Agent Session and ask the agent to read it.

Requires Managed Agents permission to create and archive a Session, Agent and Environment. The example archives only the resources it creates. Requires Files upload and delete permissions. Use only non-sensitive data with the enabled agent toolset.

From the project root:

```text
$ export ANTHROPIC_API_KEY='your-api-key'
$ rebar3 shell
1> {ok, _} = application:ensure_all_started(anthropic).
2> c("examples/agents_with_files.erl").
3> agents_with_files:run(<<"examples/data/data.csv">>).
```

Copy the Erlang commands into the shell:

```erlang
{ok, _} = application:ensure_all_started(anthropic).
c("examples/agents_with_files.erl").
agents_with_files:run(<<"examples/data/data.csv">>).
```

Output excerpt from one run

```erlang
Created environment env_01EWN23RCPNqU7nwXn6GWytz
Created agent agent_019ZZ9v6EtuKBrZXfJ32J64D
File file_017KP7s1Vu8Y4K91NqeTgbYh
Session sesn_012nrigmnkU5YPJfXHFGsXku, agent agent_019ZZ9v6EtuKBrZXfJ32J64D, environment env_01EWN23RCPNqU7nwXn6GWytz
% ...
#{<<"content">> =>
      [#{<<"text">> =>
             <<"The file is at `/mnt/session/uploads/data.csv`, not `/uploads/data.csv`. It has three columns:\\n\\n1. `alpha`\\n2. `bravo`\\n3. `charlie`\\n\\nIt also has two data rows: `1,2,3` and `4,5,6`.">>,
         <<"type">> => <<"text">>}],
  <<"id">> => <<"sevt_01RthRhq1k65Sbcmo5DweK9W">>,
  <<"processed_at">> => <<"2026-12-16T22:28:51.116366Z">>,
  <<"type">> => <<"agent.message">>}
% ...
#{<<"id">> => <<"sevt_01EBvs1tpE1wwkndHiFhpsY4">>,
  <<"processed_at">> => <<"2026-12-16T22:28:51.216422Z">>,
  <<"stop_details">> => null,
  <<"stop_reason">> => #{<<"type">> => <<"end_turn">>},
  <<"type">> => <<"session.status_idle">>}
ok
```
""".

-export([run/1]).

-doc "Upload a CSV, mount it in a Managed Agent Session and ask the agent to read it.".
-spec run(file:filename_all()) -> ok | {error, term()}.
run(Path) ->
    {ok, Client} = anthropic_client:new(#{
        api_key => os:getenv("ANTHROPIC_API_KEY") % Default; this option can be omitted.
    }),
    % Create a fresh environment for this Session.
    {ok, #{<<"id">> := Environment}} = anthropic_client_beta_environments:create(Client, #{
        name => <<"erlang-agent-files">>
    }),
    io:format("Created environment ~s~n", [Environment]),
    {ok, #{<<"id">> := Agent, <<"version">> := Version}} = anthropic_client_beta_agents:create(
        Client, #{
            name => <<"erlang-agent-files">>,
            model => <<"claude-sonnet-5-5">>,
            tools => [
                #{
                    type => <<"agent_toolset_20260401">>,
                    default_config => #{
                        enabled => true, permission_policy => #{type => <<"always_allow">>}
                    }
                }
            ]
        }
    ),
    io:format("Created agent ~s~n", [Agent]),
    {ok, #{<<"id">> := File}} = anthropic_client_files:upload(Client, #{
        file => #{
            source => #{file => Path}, filename => <<"data.csv">>, content_type => <<"text/csv">>
        }
    }),
    io:format("File ~s~n", [File]),
    {ok, #{<<"id">> := Session}} = anthropic_client_beta_sessions:create(Client, #{
        environment_id => Environment,
        agent => #{type => <<"agent">>, id => Agent, version => Version},
        resources => [#{type => <<"file">>, file_id => File, mount_path => <<"data.csv">>}]
    }),
    io:format("Session ~s, agent ~s, environment ~s~n", [Session, Agent, Environment]),
    {ok, Resources} = anthropic_client_beta_sessions_resources:list(Client, #{session_id => Session}),
    io:format("Mounted resources: ~p~n", [Resources]),
    % Send the user message and watch the Session events.
    {ok, _} = anthropic_client_beta_sessions_events:send(Client, #{
        session_id => Session,
        events => [
            #{
                type => <<"user.message">>,
                content => [
                    #{
                        type => <<"text">>,
                        text => <<"Read /uploads/data.csv and tell me the column names.">>
                    }
                ]
            }
        ]
    }),
    {ok, Stream} = anthropic_client_beta_sessions_events:stream(Client, #{session_id => Session}),
    Outcome = print_events(Stream),
    ok = anthropic_stream:close(Stream),
    {ok, _} = anthropic_client_beta_sessions:archive(Client, #{session_id => Session}),
    {ok, _} = anthropic_client_files:delete(Client, #{file_id => File}),
    {ok, _} = anthropic_client_beta_agents:archive(Client, #{agent_id => Agent}),
    {ok, _} = anthropic_client_beta_environments:archive(Client, #{environment_id => Environment}),
    ok = anthropic_client:close(Client),
    Outcome.

-doc "Print Session events until idle; return the first observed service or read failure.".
-spec print_events(anthropic_stream:stream()) -> ok | {error, term()}.
print_events(Stream) ->
    case anthropic_stream:next(Stream) of
        {ok, #{<<"type">> := <<"session.status_idle">>} = Event, _} ->
            io:format("~p~n", [Event]);
        {ok, #{<<"type">> := <<"session.error">>} = Event, _} ->
            {error, Event};
        {ok, Event, Next} ->
            io:format("~p~n", [Event]),
            print_events(Next);
        eos ->
            {error, missing_idle_event};
        {error, _} = Error ->
            Error
    end.
