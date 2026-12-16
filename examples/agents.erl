%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(agents).

-moduledoc """
Create a Managed Agent Session, send a message and read its events until idle.

Requires Managed Agents permission to create and archive a Session, Agent and Environment. The example archives only the resources it creates.

From the project root:

```text
$ export ANTHROPIC_API_KEY='your-api-key'
$ rebar3 shell
1> {ok, _} = application:ensure_all_started(anthropic).
2> c("examples/agents.erl").
3> agents:run().
```

Copy the Erlang commands into the shell:

```erlang
{ok, _} = application:ensure_all_started(anthropic).
c("examples/agents.erl").
agents:run().
```

Output excerpt from one run

```erlang
Created environment env_01EeekvNfgqmmEhaQ1eoYHRv
Created agent agent_01MsEcqRHUg4cF6JmNqCoBWF
Session sesn_012oouGBYFyaHV9eFbuCZWH1, agent agent_01MsEcqRHUg4cF6JmNqCoBWF, environment env_01EeekvNfgqmmEhaQ1eoYHRv
#{<<"id">> => <<"sevt_01ShiGY6TYg4n3zwuubcytSA">>,
  <<"processed_at">> => <<"2026-12-16T22:22:12.867837Z">>,
  <<"type">> => <<"session.status_running">>}
% ...
#{<<"id">> => <<"sevt_018dZa9TBVjvcVs7B9bjUxAz">>,
  <<"processed_at">> => <<"2026-12-16T22:22:13.297580Z">>,
  <<"stop_details">> => null,
  <<"stop_reason">> => #{<<"type">> => <<"end_turn">>},
  <<"type">> => <<"session.status_idle">>}
ok
```
""".

-export([run/0]).

-doc "Create a Managed Agent Session, send a message and read its events until idle.".
-spec run() -> ok | {error, term()}.
run() ->
    {ok, Client} = anthropic_client:new(#{
        api_key => os:getenv("ANTHROPIC_API_KEY") % Default; this option can be omitted.
    }),
    % Create a fresh environment for this Session.
    {ok, #{<<"id">> := Environment}} = anthropic_client_beta_environments:create(Client, #{
        name => <<"erlang-basic-agent">>
    }),
    io:format("Created environment ~s~n", [Environment]),
    {ok, #{<<"id">> := Agent, <<"version">> := Version}} = anthropic_client_beta_agents:create(
        Client, #{name => <<"erlang-basic-agent">>, model => <<"claude-sonnet-5-5">>}
    ),
    io:format("Created agent ~s~n", [Agent]),
    {ok, #{<<"id">> := Session}} = anthropic_client_beta_sessions:create(Client, #{
        environment_id => Environment,
        agent => #{type => <<"agent">>, id => Agent, version => Version}
    }),
    io:format("Session ~s, agent ~s, environment ~s~n", [Session, Agent, Environment]),
    % Send the user message and watch the Session events.
    {ok, _} = anthropic_client_beta_sessions_events:send(Client, #{
        session_id => Session,
        events => [
            #{
                type => <<"user.message">>,
                content => [#{type => <<"text">>, text => <<"Hello Claude!">>}]
            }
        ]
    }),
    {ok, Stream} = anthropic_client_beta_sessions_events:stream(Client, #{session_id => Session}),
    Outcome = print_events(Stream),
    ok = anthropic_stream:close(Stream),
    {ok, _} = anthropic_client_beta_sessions:archive(Client, #{session_id => Session}),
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
