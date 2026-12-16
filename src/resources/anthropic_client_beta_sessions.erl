%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_sessions).

-moduledoc "Create, inspect and update beta managed agent sessions.".

-export([
    archive/2, archive/3,
    create/2, create/3,
    delete/2, delete/3,
    list/2, list/3,
    retrieve/2, retrieve/3,
    update/2, update/3
]).
-export_type([id_params/0, create_params/0, list_params/0, update_params/0]).

-type int32() :: -2147483648..2147483647.
-type json_object() :: #{atom() | binary() => json:encode_value() | omit}.
-type id_params() :: #{session_id := binary(), betas => [binary()] | omit}.
-type create_params() :: #{
    agent := json_object(),
    environment_id := binary(),
    budget => json_object() | omit,
    initial_events => [json_object()] | omit,
    metadata => #{binary() => binary()} | omit,
    resources => [json_object()] | omit,
    title => binary() | null | omit,
    vault_ids => [binary()] | omit,
    betas => [binary()] | omit
}.
-type update_params() :: #{
    session_id := binary(),
    agent => json_object() | omit,
    budget => json_object() | null | omit,
    metadata => #{binary() => binary() | null} | null | omit,
    title => binary() | null | omit,
    vault_ids => [binary()] | omit,
    betas => [binary()] | omit
}.
-type list_params() :: #{
    agent_id => binary() | omit,
    agent_version => int32() | omit,
    created_at_gt => binary() | omit,
    created_at_gte => binary() | omit,
    created_at_lt => binary() | omit,
    created_at_lte => binary() | omit,
    deployment_id => binary() | omit,
    include_archived => boolean() | omit,
    limit => int32() | omit,
    memory_store_id => binary() | omit,
    order => binary() | omit,
    page => binary() | omit,
    statuses => [binary()] | omit,
    betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "Archive a managed agent session with default client options.".
-spec archive(anthropic_client:client(), id_params()) -> result().
archive(Client, Params) ->
    archive(Client, Params, #{}).

-doc "Archive a managed agent session and return the requested response representation.".
-spec archive(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
archive(Client, #{session_id := SessionId} = Params, Options) when is_map(Params) ->
    Target = #{
        required_beta => <<"managed-agents-2026-04-01">>,
        template => <<"/v1/sessions/{session_id}/archive">>,
        method => post,
        response_descriptor => <<"BetaManagedAgentsSession">>
    },
    Input = #{bindings => #{session_id => SessionId}, betas => maps:get(betas, Params, omit)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
archive(_, _, _) ->
    {error, {invalid_option, session_id}}.

-doc "Create a session for a configured agent and environment with default client options.".
-spec create(anthropic_client:client(), create_params()) -> result().
create(Client, Params) ->
    create(Client, Params, #{}).

-doc "Create a session for a configured agent and environment and return the requested response representation.".
-spec create(
    anthropic_client:client(), create_params(), anthropic_resource_request:batch_id_options()
) -> result().
create(Client, #{agent := _, environment_id := _} = Params, Options) when is_map(Params) ->
    Target = #{
        required_beta => <<"managed-agents-2026-04-01">>,
        template => <<"/v1/sessions">>,
        method => post,
        body_descriptor => <<"SessionCreateParams">>,
        response_descriptor => <<"BetaManagedAgentsSession">>
    },
    Input = #{body => maps:without([betas], Params), betas => maps:get(betas, Params, omit)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
create(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Delete a managed agent session with default client options.".
-spec delete(anthropic_client:client(), id_params()) -> result().
delete(Client, Params) ->
    delete(Client, Params, #{}).

-doc "Delete a managed agent session and return the requested response representation.".
-spec delete(anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()) ->
    result().
delete(Client, #{session_id := SessionId} = Params, Options) when is_map(Params) ->
    Target = #{
        required_beta => <<"managed-agents-2026-04-01">>,
        template => <<"/v1/sessions/{session_id}">>,
        method => delete,
        response_descriptor => <<"BetaManagedAgentsDeletedSession">>
    },
    Input = #{bindings => #{session_id => SessionId}, betas => maps:get(betas, Params, omit)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
delete(_, _, _) ->
    {error, {invalid_option, session_id}}.

-doc "List sessions using filters and the ordered service cursor with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List sessions using filters and the ordered service cursor and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, Params, Options) when is_map(Params) ->
    Target = #{
        required_beta => <<"managed-agents-2026-04-01">>,
        template => <<"/v1/sessions">>,
        method => get,
        query_descriptor => <<"SessionListParams">>,
        response_descriptor => <<"Wire.BetaManagedAgentsListSessions">>,
        page => bidirectional
    },
    Input = #{
        query_params => maps:with(
            [
                agent_id,
                agent_version,
                created_at_gt,
                created_at_gte,
                created_at_lt,
                created_at_lte,
                deployment_id,
                include_archived,
                limit,
                memory_store_id,
                order,
                page,
                statuses
            ],
            Params
        ),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Read current state of a managed agent session with default client options.".
-spec retrieve(anthropic_client:client(), id_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Read current state of a managed agent session and return the requested response representation.".
-spec retrieve(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
retrieve(Client, #{session_id := SessionId} = Params, Options) when is_map(Params) ->
    Target = #{
        required_beta => <<"managed-agents-2026-04-01">>,
        template => <<"/v1/sessions/{session_id}">>,
        method => get,
        response_descriptor => <<"BetaManagedAgentsSession">>
    },
    Input = #{bindings => #{session_id => SessionId}, betas => maps:get(betas, Params, omit)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
retrieve(_, _, _) ->
    {error, {invalid_option, session_id}}.

-doc "Update session metadata, agent or other supplied fields with default client options.".
-spec update(anthropic_client:client(), update_params()) -> result().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Update session metadata, agent or other supplied fields and return the requested response representation.".
-spec update(
    anthropic_client:client(), update_params(), anthropic_resource_request:batch_id_options()
) -> result().
update(Client, #{session_id := SessionId} = Params, Options) when is_map(Params) ->
    Target = #{
        required_beta => <<"managed-agents-2026-04-01">>,
        template => <<"/v1/sessions/{session_id}">>,
        method => post,
        body_descriptor => <<"SessionUpdateParams">>,
        response_descriptor => <<"BetaManagedAgentsSession">>
    },
    Input = #{
        bindings => #{session_id => SessionId},
        body => maps:without([session_id, betas], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
update(_, _, _) ->
    {error, {invalid_option, session_id}}.
