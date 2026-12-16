%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_sessions_threads).

-moduledoc "Inspect and archive threads belonging to beta managed sessions.".

-export([archive/2, archive/3, list/2, list/3, retrieve/2, retrieve/3]).
-export_type([id_params/0, list_params/0]).

-type id_params() :: #{session_id := binary(), thread_id := binary(), betas => [binary()] | omit}.
-type list_params() :: #{
    session_id := binary(),
    limit => -2147483648..2147483647 | omit,
    page => binary() | omit,
    statuses => [binary()] | omit,
    betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "Archive a thread in a managed session with default client options.".
-spec archive(anthropic_client:client(), id_params()) -> result().
archive(Client, Params) ->
    archive(Client, Params, #{}).

-doc "Archive a thread in a managed session and return the requested response representation.".
-spec archive(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
archive(Client, #{session_id := SessionId, thread_id := ThreadId} = Params, Options) when
    is_map(Params)
->
    Target = #{
        required_beta => <<"managed-agents-2026-04-01">>,
        template => <<"/v1/sessions/{session_id}/threads/{thread_id}/archive">>,
        method => post,
        response_descriptor => <<"BetaManagedAgentsSessionThread">>
    },
    Input = #{
        bindings => #{session_id => SessionId, thread_id => ThreadId},
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
archive(_, _, _) ->
    {error, {invalid_option, thread_id}}.

-doc "List the threads of a managed session with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List the threads of a managed session and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, #{session_id := SessionId} = Params, Options) when is_map(Params) ->
    Target = #{
        required_beta => <<"managed-agents-2026-04-01">>,
        template => <<"/v1/sessions/{session_id}/threads">>,
        method => get,
        query_descriptor => <<"ThreadListParams">>,
        response_descriptor => <<"Wire.BetaManagedAgentsListSessionThreads">>,
        page => page_cursor
    },
    Input = #{
        bindings => #{session_id => SessionId},
        query_params => maps:with([limit, page, statuses], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list(_, _, _) ->
    {error, {invalid_option, session_id}}.

-doc "Read the current state of a managed thread with default client options.".
-spec retrieve(anthropic_client:client(), id_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Read the current state of a managed thread and return the requested response representation.".
-spec retrieve(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
retrieve(Client, #{session_id := SessionId, thread_id := ThreadId} = Params, Options) when
    is_map(Params)
->
    Target = #{
        required_beta => <<"managed-agents-2026-04-01">>,
        template => <<"/v1/sessions/{session_id}/threads/{thread_id}">>,
        method => get,
        response_descriptor => <<"BetaManagedAgentsSessionThread">>
    },
    Input = #{
        bindings => #{session_id => SessionId, thread_id => ThreadId},
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
retrieve(_, _, _) ->
    {error, {invalid_option, thread_id}}.
