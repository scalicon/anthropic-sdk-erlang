%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_bedrock_agents).

-moduledoc "Manage Bedrock agent control-plane configurations through the supplied Client route.".

-export([
    archive/2, archive/3,
    create/2, create/3,
    list/2, list/3,
    retrieve/2, retrieve/3,
    update/2, update/3
]).
-export_type([id_params/0, create_params/0, list_params/0, retrieve_params/0, update_params/0]).

-type json_object() :: #{atom() | binary() => json:encode_value() | omit}.
-type int32() :: -2147483648..2147483647.
-type identity() :: #{type := binary(), role_arn := binary()}.
-type id_params() :: #{agent_id := binary(), betas => [binary()] | omit}.
-type create_params() :: #{
    execution_identity := identity(),
    model := binary() | json_object(),
    name := binary(),
    description => binary() | null | omit,
    mcp_servers => [json_object()] | null | omit,
    metadata => #{binary() => binary()} | omit,
    multiagent => json_object() | null | omit,
    skills => [json_object()] | null | omit,
    system => binary() | null | omit,
    tools => [json_object()] | null | omit,
    betas => [binary()] | omit
}.
-type update_params() :: #{
    agent_id := binary(),
    model => binary() | json_object() | omit,
    name => binary() | omit,
    description => binary() | null | omit,
    mcp_servers => [json_object()] | null | omit,
    metadata => #{binary() => binary() | null} | null | omit,
    multiagent => json_object() | null | omit,
    skills => [json_object()] | null | omit,
    system => binary() | null | omit,
    tools => [json_object()] | null | omit,
    version => int32() | null | omit,
    betas => [binary()] | omit
}.
-type list_params() :: #{
    created_at_gte => binary() | omit,
    created_at_lte => binary() | omit,
    include_archived => boolean() | omit,
    limit => int32() | omit,
    page => binary() | omit,
    betas => [binary()] | omit
}.
-type retrieve_params() :: #{
    agent_id := binary(), version => int32() | omit, betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "Archive a Bedrock agent configuration with default client options.".
-spec archive(anthropic_client:client(), id_params()) -> result().
archive(Client, Params) ->
    archive(Client, Params, #{}).

-doc "Archive a Bedrock agent configuration and return the requested response representation.".
-spec archive(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
archive(Client, #{agent_id := AgentId} = Params, Options) when is_map(Params) ->
    Target = #{
        template => <<"/v1/agents/{agent_id}/archive">>,
        method => post,
        response_descriptor => <<"BetaManagedAgentsBedrockAgent">>,
        required_beta => <<"managed-agents-2026-04-01">>
    },
    Input = #{bindings => #{agent_id => AgentId}, betas => maps:get(betas, Params, omit)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
archive(_, _, _) ->
    {error, {invalid_option, agent_id}}.

-doc "Create a Bedrock agent configuration with its execution identity with default client options.".
-spec create(anthropic_client:client(), create_params()) -> result().
create(Client, Params) ->
    create(Client, Params, #{}).

-doc "Create a Bedrock agent configuration with its execution identity and return the requested response representation.".
-spec create(
    anthropic_client:client(), create_params(), anthropic_resource_request:batch_id_options()
) -> result().
create(Client, #{execution_identity := _, model := _, name := _} = Params, Options) when
    is_map(Params)
->
    Target = #{
        template => <<"/v1/agents">>,
        method => post,
        body_descriptor => <<"BedrockAgentCreateParams">>,
        response_descriptor => <<"BetaManagedAgentsBedrockAgent">>,
        required_beta => <<"managed-agents-2026-04-01">>
    },
    Input = #{body => maps:without([betas], Params), betas => maps:get(betas, Params, omit)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
create(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "List Bedrock agents with ISO date bounds with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List Bedrock agents with ISO date bounds and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, Params, Options) when is_map(Params) ->
    Target = #{
        template => <<"/v1/agents">>,
        method => get,
        query_descriptor => <<"BedrockAgentListParams">>,
        response_descriptor => <<"Beta.Bedrock.Agents.Page">>,
        required_beta => <<"managed-agents-2026-04-01">>,
        page => page_cursor
    },
    Input = #{
        query_params => maps:with(
            [created_at_gte, created_at_lte, include_archived, limit, page], Params
        ),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Retrieve a Bedrock agent and optional version with default client options.".
-spec retrieve(anthropic_client:client(), retrieve_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve a Bedrock agent and optional version and return the requested response representation.".
-spec retrieve(
    anthropic_client:client(), retrieve_params(), anthropic_resource_request:batch_id_options()
) -> result().
retrieve(Client, #{agent_id := AgentId} = Params, Options) when is_map(Params) ->
    Target = #{
        template => <<"/v1/agents/{agent_id}">>,
        method => get,
        query_descriptor => <<"BedrockAgentRetrieveParams">>,
        response_descriptor => <<"BetaManagedAgentsBedrockAgent">>,
        required_beta => <<"managed-agents-2026-04-01">>
    },
    Input = #{
        bindings => #{agent_id => AgentId},
        query_params => maps:with([version], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
retrieve(_, _, _) ->
    {error, {invalid_option, agent_id}}.

-doc "Update a Bedrock agent configuration with default client options.".
-spec update(anthropic_client:client(), update_params()) -> result().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Update a Bedrock agent configuration and return the requested response representation.".
-spec update(
    anthropic_client:client(), update_params(), anthropic_resource_request:batch_id_options()
) -> result().
update(Client, #{agent_id := AgentId} = Params, Options) when is_map(Params) ->
    Target = #{
        template => <<"/v1/agents/{agent_id}">>,
        method => post,
        body_descriptor => <<"BedrockAgentUpdateParams">>,
        response_descriptor => <<"BetaManagedAgentsBedrockAgent">>,
        required_beta => <<"managed-agents-2026-04-01">>
    },
    Input = #{
        bindings => #{agent_id => AgentId},
        body => maps:without([agent_id, betas], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
update(_, _, _) ->
    {error, {invalid_option, agent_id}}.
