%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_sessions_events).

-moduledoc "Send and list events within a managed agent session.".

-export([list/2, list/3, send/2, send/3]).
-export([stream/2, stream/3, tool_runner/2, tool_runner/3]).
-export_type([list_params/0, send_params/0, stream_params/0]).

-type stream_params() :: #{
    session_id := binary(),
    event_deltas => [binary()] | omit,
    betas => [binary()] | omit
}.
-type stream_result() :: anthropic_http:dispatch_result() | {ok, anthropic_stream:stream()}.

-type event() :: #{type := binary(), atom() | binary() => json:encode_value() | omit}.
-type send_params() :: #{session_id := binary(), events := [event()], betas => [binary()] | omit}.
-type list_params() :: #{
    session_id := binary(),
    created_at_gt => binary() | omit,
    created_at_gte => binary() | omit,
    created_at_lt => binary() | omit,
    created_at_lte => binary() | omit,
    limit => -2147483648..2147483647 | omit,
    order => binary() | omit,
    page => binary() | omit,
    types => [binary()] | omit,
    betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result().

-doc "Construct a local tool runner for the managed session with default options.".
-spec tool_runner(anthropic_client:client(), anthropic_session_tool_runner:params()) ->
    {ok, anthropic_session_tool_runner:runner()}
    | {error, anthropic_session_tool_runner:error_reason()}.
tool_runner(Client, Params) ->
    tool_runner(Client, Params, #{}).

-doc "Create a borrowed session runner. History and event requests begin when the cursor is advanced.".
-spec tool_runner(
    anthropic_client:client(),
    anthropic_session_tool_runner:params(),
    anthropic_session_tool_runner:options()
) ->
    {ok, anthropic_session_tool_runner:runner()}
    | {error, anthropic_session_tool_runner:error_reason()}.
tool_runner(Client, Params, Options) ->
    anthropic_session_tool_runner:new(Client, Params, Options).
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "List session events using an optional time and type filter with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List session events using an optional time and type filter and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, #{session_id := SessionId} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"Beta.Sessions.Events.Page">>,
        required_beta => <<"managed-agents-2026-04-01">>,
        template => <<"/v1/sessions/{session_id}/events">>,
        method => get,
        query_descriptor => <<"Beta.Sessions.EventListParams">>,
        page => page_cursor
    },
    Input = #{
        bindings => #{session_id => SessionId},
        query_params => maps:with(
            [
                created_at_gt,
                created_at_gte,
                created_at_lt,
                created_at_lte,
                limit,
                order,
                page,
                types
            ],
            Params
        ),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list(_, _, _) ->
    {error, {invalid_option, session_id}}.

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
stream(Client, #{session_id := SessionId} = Params, Options) ->
    Target = #{
        template => <<"/v1/sessions/{session_id}/events/stream">>,
        method => get,
        required_beta => <<"managed-agents-2026-04-01">>,
        query_descriptor => <<"Beta.Sessions.EventStreamParams">>
    },
    Input = #{
        bindings => #{session_id => SessionId},
        query_params => maps:with([event_deltas], Params),
        betas => maps:get(betas, Params, omit)
    },
    View = anthropic_client:without_profile_header(Client),
    anthropic_resource_request:sse_endpoint(View, Target, Input, Options);
stream(_, _, _) ->
    {error, {invalid_option, session_id}}.

-doc "Send the supplied events to a managed session with default client options.".
-spec send(anthropic_client:client(), send_params()) -> result().
send(Client, Params) ->
    send(Client, Params, #{}).

-doc "Send the supplied events to a managed session and return the requested response representation.".
-spec send(anthropic_client:client(), send_params(), anthropic_resource_request:batch_id_options()) ->
    result().
send(Client, #{session_id := SessionId, events := _} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaManagedAgentsSendSessionEvents">>,
        required_beta => <<"managed-agents-2026-04-01">>,
        template => <<"/v1/sessions/{session_id}/events">>,
        method => post,
        body_descriptor => <<"EventSendParams">>
    },
    Input = #{
        bindings => #{session_id => SessionId},
        body => maps:without([session_id, betas], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
send(_, _, _) ->
    {error, {invalid_option, session_id}}.
