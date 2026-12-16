%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_bedrock_sessions_threads_events).

-moduledoc "Read the events of a thread in a Bedrock session.".

-export([list/2, list/3]).
-export_type([list_params/0]).

-export([stream/2, stream/3]).
-export_type([stream_params/0]).

-type stream_params() :: #{
    session_id := binary(),
    thread_id := binary(),
    event_deltas => [binary()] | omit,
    betas => [binary()] | omit
}.
-type stream_result() :: anthropic_http:dispatch_result() | {ok, anthropic_stream:stream()}.

-type list_params() :: #{
    session_id := binary(),
    thread_id := binary(),
    limit => -2147483648..2147483647 | omit,
    page => binary() | omit,
    betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "List the events of a Bedrock session thread with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List the events of a Bedrock session thread and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, #{session_id := SessionId, thread_id := ThreadId} = Params, Options) when
    is_map(Params)
->
    Target = #{
        response_descriptor => <<"Beta.Bedrock.Sessions.Events.Page">>,
        template => <<"/v1/sessions/{session_id}/threads/{thread_id}/events">>,
        method => get,
        query_descriptor => <<"Beta.Bedrock.Sessions.Threads.BedrockEventListParams">>,
        required_beta => <<"managed-agents-2026-04-01">>,
        page => page_cursor
    },
    Input = #{
        bindings => #{session_id => SessionId, thread_id => ThreadId},
        query_params => maps:with([limit, page], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list(_, _, _) ->
    {error, {invalid_option, thread_id}}.

-doc "Open the event stream with default client options.".
-spec stream(anthropic_client:client(), stream_params()) -> stream_result().
stream(Client, Params) ->
    stream(Client, Params, #{}).

-doc """
Open an owned SSE stream. Raw and lazy modes expose the same HTTP entity.
The caller closes the Stream or Body after use.
""".
-spec stream(
    anthropic_client:client(), stream_params(), anthropic_resource_request:batch_id_options()
) ->
    stream_result().
stream(Client, #{session_id := SessionId, thread_id := ThreadId} = Params, Options) ->
    Target = #{
        template => <<"/v1/sessions/{session_id}/threads/{thread_id}/stream">>,
        method => get,
        required_beta => <<"managed-agents-2026-04-01">>,
        query_descriptor => <<"Beta.Bedrock.Sessions.Threads.BedrockEventStreamParams">>
    },
    Input = #{
        bindings => #{session_id => SessionId, thread_id => ThreadId},
        query_params => maps:with([event_deltas], Params),
        betas => maps:get(betas, Params, omit)
    },
    View = anthropic_client:without_profile_header(Client),
    anthropic_resource_request:sse_endpoint(View, Target, Input, Options);
stream(_, _, _) ->
    {error, {invalid_option, thread_id}}.
