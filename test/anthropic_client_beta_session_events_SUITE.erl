%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT

-module(anthropic_client_beta_session_events_SUITE).

-moduledoc "Verify managed session event paths and the ownership of SSE, raw and lazy representations.".

-export([all/0, events_representations/1]).

-doc "List the managed session event tests.".
-spec all() -> [events_representations, ...].
all() ->
    [events_representations].

-doc "Observe a session event, preserve raw bytes and buffer a thread event Body under its owner.".
-spec events_representations(list()) -> ok.
events_representations(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Bytes =
        <<"event: agent.message\ndata: {\"id\":\"event_fixture\",\"type\":\"agent.message\"}\n\n">>,
    Reply = #{
        status => 200,
        headers => #{<<"content-type">> => <<"text/event-stream">>},
        body => Bytes
    },
    Step = #{
        expect => #{
            method => <<"GET">>,
            query => <<"event_deltas%5B%5D=agent.message">>,
            headers => #{
                <<"accept">> => <<"text/event-stream">>,
                <<"anthropic-beta">> => <<"managed-agents-2026-04-01">>
            }
        },
        response => Reply
    },
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        routes => #{
            <<"/v1/sessions/session_fixture/events/stream">> => [Step, Step],
            <<"/v1/sessions/session_fixture/threads/thread_fixture/stream">> => [Step]
        }
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)),
            api_key => "fixture",
            max_retries => 0
        }),
        try
            Params = #{session_id => <<"session_fixture">>, event_deltas => [<<"agent.message">>]},
            {ok, Stream} = anthropic_client_beta_sessions_events:stream(Client, Params),
            try
                Event = #{<<"id">> => <<"event_fixture">>, <<"type">> => <<"agent.message">>},
                {ok, Event, Continuation} = anthropic_stream:next(Stream),
                eos = anthropic_stream:next(Continuation)
            after
                ok = anthropic_stream:close(Stream)
            end,
            {ok, Raw} = anthropic_client_beta_sessions_events:stream(Client, Params, #{mode => raw}),
            Bytes = anthropic_response:body(Raw),
            {ok, Body} = anthropic_client_beta_sessions_threads_events:stream(
                Client, Params#{thread_id => <<"thread_fixture">>}, #{mode => lazy}
            ),
            try
                {ok, Buffered} = anthropic_body:buffer(Body),
                Bytes = anthropic_response:body(Buffered),
                ok
            after
                ok = anthropic_body:close(Body)
            end,
            anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.
