%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module('managed-agents-streaming-deltas-manual').

-moduledoc """
Fold streamed Managed Agent message deltas into per-event previews.

Requires Managed Agents permission to create and archive a Session, Agent and Environment. The example archives only the resources it creates.

From the project root:

```text
$ export ANTHROPIC_API_KEY='your-api-key'
$ rebar3 shell
1> {ok, _} = application:ensure_all_started(anthropic).
2> c("examples/managed-agents-streaming-deltas-manual.erl").
3> 'managed-agents-streaming-deltas-manual':run().
```

Copy the Erlang commands into the shell:

```erlang
{ok, _} = application:ensure_all_started(anthropic).
c("examples/managed-agents-streaming-deltas-manual.erl").
'managed-agents-streaming-deltas-manual':run().
```

Output excerpt from one run

```erlang
% ...
Preview: [#{<<"text">> => <<"Waves f">>,<<"type">> => <<"text">>}]
Preview: [#{<<"text">> => <<"Waves fold into">>,<<"type">> => <<"text">>}]
% ...
Final: [#{<<"text">> =>
              <<"Waves fold into foam,\\nSalt wind whispers to the shore.\\nThe deep keeps its song.">>,
          <<"type">> => <<"text">>}]
ok
```
""".

-export([run/0]).

-doc "Fold streamed Managed Agent message deltas into per-event previews.".
-spec run() -> ok | {error, term()}.
run() ->
    {ok, Client} = anthropic_client:new(#{
        api_key => os:getenv("ANTHROPIC_API_KEY") % Default; this option can be omitted.
    }),
    % Create a fresh environment for this Session.
    {ok, #{<<"id">> := Environment}} = anthropic_client_beta_environments:create(Client, #{
        name => <<"erlang-agent-deltas">>
    }),
    io:format("Created environment ~s~n", [Environment]),
    {ok, #{<<"id">> := Agent, <<"version">> := Version}} = anthropic_client_beta_agents:create(
        Client, #{name => <<"erlang-agent-deltas">>, model => <<"claude-sonnet-5-5">>}
    ),
    io:format("Created agent ~s~n", [Agent]),
    {ok, #{<<"id">> := Session}} = anthropic_client_beta_sessions:create(Client, #{
        environment_id => Environment,
        agent => #{type => <<"agent">>, id => Agent, version => Version}
    }),
    io:format("Session ~s, agent ~s, environment ~s~n", [Session, Agent, Environment]),
    % Subscribe before sending so early preview events are visible.
    {ok, Stream} = anthropic_client_beta_sessions_events:stream(Client, #{
        session_id => Session, event_deltas => [<<"agent.message">>]
    }),
    % Send the user message and watch the Session events.
    {ok, _} = anthropic_client_beta_sessions_events:send(Client, #{
        session_id => Session,
        events => [
            #{
                type => <<"user.message">>,
                content => [
                    #{type => <<"text">>, text => <<"Write a short haiku about the ocean.">>}
                ]
            }
        ]
    }),
    Outcome = read_previews(Stream, #{previews => #{}, final => false, delta => false}),
    ok = anthropic_stream:close(Stream),
    {ok, _} = anthropic_client_beta_sessions:archive(Client, #{session_id => Session}),
    {ok, _} = anthropic_client_beta_agents:archive(Client, #{agent_id => Agent}),
    {ok, _} = anthropic_client_beta_environments:archive(Client, #{environment_id => Environment}),
    ok = anthropic_client:close(Client),
    Outcome.

-type previews() :: #{binary() => anthropic_session_event:snapshot()}.
-type observation() :: #{previews := previews(), final := boolean(), delta := boolean()}.

-doc "Read events and use the SDK accumulator for each in-progress agent message.".
-spec read_previews(anthropic_stream:stream(), observation()) -> ok | {error, term()}.
read_previews(Stream, #{previews := Previews, final := Final, delta := Delta} = State) ->
    case anthropic_stream:next(Stream) of
        {ok, #{<<"type">> := <<"session.status_idle">>}, _} when Final ->
            case Delta of
                true -> ok;
                false -> {error, no_streamed_preview}
            end;
        {ok, #{<<"type">> := <<"agent.message">>} = Event, Next} ->
            read_previews(Next, State#{previews := preview(Event, Previews), final := true});
        {ok, #{<<"type">> := <<"event_delta">>, <<"event_id">> := Id} = Event, Next} when
            is_map_key(Id, Previews)
        ->
            read_previews(Next, State#{previews := preview(Event, Previews), delta := true});
        {ok, #{<<"type">> := <<"session.error">>} = Event, _} ->
            {error, Event};
        {ok, Event, Next} ->
            read_previews(Next, State#{previews := preview(Event, Previews)});
        eos ->
            {error, missing_idle_event};
        {error, _} = Error ->
            Error
    end.

-doc "Track open previews and print incremental and final content as observed.".
-spec preview(anthropic_stream:event(), previews()) -> previews().
preview(
    #{
        <<"type">> := <<"event_start">>,
        <<"event">> := #{
            <<"id">> := Id,
            <<"type">> := <<"agent.message">>
        }
    } = Event,
    Previews
) ->
    {ok, Started} = anthropic_session_event:accumulate_managed_agents_event(undefined, Event),
    Previews#{Id => Started};
preview(#{<<"type">> := <<"event_delta">>, <<"event_id">> := Id} = Event, Previews) when
    is_map_key(Id, Previews)
->
    {ok, Updated} = anthropic_session_event:accumulate_managed_agents_event(
        maps:get(Id, Previews), Event
    ),
    io:format("Preview: ~p~n", [maps:get(<<"content">>, Updated)]),
    Previews#{Id := Updated};
preview(#{<<"type">> := <<"agent.message">>, <<"id">> := Id, <<"content">> := Content}, Previews) ->
    io:format("Final: ~p~n", [Content]),
    maps:remove(Id, Previews);
preview(#{<<"type">> := <<"span.model_request_end">>}, _) ->
    #{};
preview(_, Previews) ->
    Previews.
