%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_session_events_SUITE).

-moduledoc "Verify managed session event paths and the ownership of SSE, raw and lazy representations.".

-export([all/0, events_representations/1, agent_message_preview/1, strict_session_list/1]).

-doc "List the managed session event tests.".
-spec all() -> [events_representations | agent_message_preview | strict_session_list, ...].
all() ->
    [events_representations, agent_message_preview, strict_session_list].

-doc "Strict session pages, threads and resources apply the response models of their own endpoints.".
-spec strict_session_list(list()) -> ok.
strict_session_list(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Data = [#{<<"id">> => <<"session_fixture">>}],
    Reply = #{
        expect => #{method => <<"GET">>, body => <<>>},
        response => #{
            status => 200,
            headers => #{<<"content-type">> => <<"application/json">>},
            body => iolist_to_binary(json:encode(#{<<"data">> => Data}))
        }
    },
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        routes => #{
            <<"/v1/sessions">> => [Reply, Reply, Reply],
            <<"/v1/sessions/session_fixture/threads/thread_fixture">> => [Reply, Reply],
            <<"/v1/sessions/session_fixture/resources/resource_fixture">> => [Reply],
            <<"/v1/sessions/session_fixture/events">> => [Reply, Reply]
        }
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)),
            api_key => "fixture",
            max_retries => 0
        }),
        try
            {ok, Page} = anthropic_client_beta_sessions:list(Client, #{}, #{mode => page}),
            Data = anthropic_page:items(Page),
            {ok, Strict} = anthropic_client:copy(Client, #{strict_response_validation => true}),
            {error, {page_error, #{reason := {dispatch, {response_validation, _}}}}} =
                anthropic_client_beta_sessions:list(Strict, #{}, #{mode => page}),
            Thread = #{session_id => <<"session_fixture">>, thread_id => <<"thread_fixture">>},
            {error,
                {response_validation,
                    {model_error, #{descriptor := <<"BetaManagedAgentsSessionThread">>}}}} =
                anthropic_client_beta_sessions_threads:retrieve(Strict, Thread),
            Resource = #{
                session_id => <<"session_fixture">>, resource_id => <<"resource_fixture">>
            },
            {error,
                {response_validation,
                    {model_error, #{descriptor := <<"ResourceRetrieveResponse">>}}}} =
                anthropic_client_beta_sessions_resources:retrieve(Strict, Resource),
            ok = assert_strict_provider_session(Strict, Thread),
            anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Check that provider-specific session, thread and event responses use the pinned models.".
-spec assert_strict_provider_session(
    anthropic_client:client(), #{session_id := binary(), thread_id := binary()}
) -> ok.
assert_strict_provider_session(Client, Thread) ->
    Session = maps:with([session_id], Thread),
    {error, {response_validation, {model_error, #{descriptor := <<"Beta.Bedrock.Sessions.Page">>}}}} =
        anthropic_client_beta_bedrock_sessions:list(Client, #{}),
    {error,
        {response_validation,
            {model_error, #{descriptor := <<"BetaManagedAgentsBedrockSessionThread">>}}}} =
        anthropic_client_beta_bedrock_sessions_threads:retrieve(Client, Thread),
    {error, {response_validation, {model_error, #{descriptor := <<"Beta.Sessions.Events.Page">>}}}} =
        anthropic_client_beta_sessions_events:list(Client, Session),
    {error,
        {response_validation,
            {model_error, #{descriptor := <<"Beta.Bedrock.Sessions.Events.Page">>}}}} =
        anthropic_client_beta_bedrock_sessions_events:list(Client, Session),
    ok.

-doc "Accumulate interleaved previews immutably, preserving the buffered agent message as canonical.".
-spec agent_message_preview(list()) -> ok.
agent_message_preview(_) ->
    Accumulate = fun anthropic_session_event:accumulate_managed_agents_event/2,
    Start = #{
        <<"type">> => <<"event_start">>,
        <<"event">> => #{<<"type">> => <<"agent.message">>, <<"id">> => <<"observed">>}
    },
    Thinking = Start#{
        <<"event">> := #{<<"type">> => <<"agent.thinking">>, <<"id">> => <<"other">>}
    },
    {ok, #{<<"content">> := [], <<"processed_at">> := <<"1970-01-01T00:00:00Z">>} = Empty} =
        Accumulate(undefined, Start),
    {ok, Empty} = Accumulate(Empty, Thinking),
    Delta = fun(Index, Text) ->
        #{
            <<"type">> => <<"event_delta">>,
            <<"event_id">> => <<"observed">>,
            <<"delta">> => #{
                <<"index">> => Index,
                <<"content">> => #{<<"type">> => <<"text">>, <<"text">> => Text}
            }
        }
    end,
    {error, #{reason := delta_without_start, event_id := <<"observed">>}} =
        Accumulate(undefined, Delta(0, <<"a">>)),
    {error, #{reason := index_beyond_content, index := 1, length := 0}} =
        Accumulate(Empty, Delta(1, <<"a">>)),
    {ok, #{<<"content">> := [#{<<"text">> := <<"a">>}]} = One} =
        Accumulate(Empty, Delta(null, <<"a">>)),
    {ok, #{<<"content">> := [#{<<"text">> := <<"ab">>}]} = Added} =
        Accumulate(One, Delta(0, <<"b">>)),
    {ok, #{<<"content">> := [#{<<"text">> := <<"ab">>}, #{<<"text">> := <<"c">>}]}} =
        Accumulate(Added, Delta(1, <<"c">>)),
    {ok, Added} = Accumulate(Added, #{<<"type">> => <<"future">>}),
    Final = Added#{<<"processed_at">> := <<"2026-12-15T12:00:00Z">>, <<"content">> := []},
    {ok, Final} = Accumulate(Added, Final),
    #{<<"content">> := [#{<<"text">> := <<"a">>}]} = One,
    ok.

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
