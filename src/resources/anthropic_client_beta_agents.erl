%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_agents).

-moduledoc "Manage beta agent configurations and retrieve named or numbered versions.".

-export([archive/2, archive/3, create/2, create/3, list/2, list/3]).
-export([retrieve/2, retrieve/3, update/2, update/3]).
-export_type([id_params/0, create_params/0, list_params/0, retrieve_params/0, update_params/0]).

-type int32() :: -2147483648..2147483647.
-type json_object() :: #{atom() | binary() => json:encode_value() | omit}.
-type model() :: binary() | json_object().
-type mcp_server() :: #{type := binary(), name := binary(), url := binary()}.
-type skill() :: #{type := binary(), skill_id := binary(), version => binary() | null | omit}.
-type id_params() :: #{agent_id := binary(), betas => [binary()] | omit}.
-type create_params() :: #{
    model := model(),
    name := binary(),
    description => binary() | null | omit,
    execution_identity => json_object() | null | omit,
    mcp_servers => [mcp_server()] | omit,
    metadata => #{binary() => binary()} | omit,
    multiagent => json_object() | null | omit,
    skills => [skill()] | omit,
    system => binary() | null | omit,
    tools => [json_object()] | omit,
    betas => [binary()] | omit
}.
-type update_params() :: #{
    agent_id := binary(),
    model => model() | omit,
    name => binary() | omit,
    description => binary() | null | omit,
    execution_identity => json_object() | null | omit,
    mcp_servers => [mcp_server()] | null | omit,
    metadata => #{binary() => binary() | null} | null | omit,
    multiagent => json_object() | null | omit,
    skills => [skill()] | null | omit,
    system => binary() | null | omit,
    tools => [json_object()] | null | omit,
    version => int32() | omit,
    betas => [binary()] | omit
}.
-type retrieve_params() :: #{
    agent_id := binary(), version => int32() | omit, betas => [binary()] | omit
}.
-type list_params() :: #{
    created_at_gte => binary() | omit,
    created_at_lte => binary() | omit,
    include_archived => boolean() | omit,
    limit => int32() | omit,
    page => binary() | omit,
    betas => [binary()] | omit
}.
-type options() :: anthropic_resource_request:batch_id_options().
-type list_options() :: anthropic_resource_request:batch_list_options().
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-define(COLLECTION, <<"/v1/agents">>).
-define(MEMBER, <<"/v1/agents/{agent_id}">>).

-doc "Archive an agent configuration with default request options.".
-spec archive(anthropic_client:client(), id_params()) -> result().
archive(Client, Params) ->
    archive(Client, Params, #{}).

-doc "Archive an agent configuration and return the selected response representation.".
-spec archive(anthropic_client:client(), id_params(), options()) -> result().
archive(Client, #{agent_id := Id} = Params, Options) when is_map(Params) ->
    Endpoint = #{
        required_beta => <<"managed-agents-2026-04-01">>,
        template => <<"/v1/agents/{agent_id}/archive">>,
        bindings => #{agent_id => Id},
        betas => maps:get(betas, Params, omit)
    },
    Request = fun(View, Path, Resolved) ->
        Target = #{
            method => post,
            path => Path,
            mode => parsed,
            response_descriptor => <<"BetaManagedAgentsAgent">>
        },
        anthropic_resource_request:dispatch(View, Target, none, Resolved, none)
    end,
    anthropic_resource_request:with_endpoint(Client, Endpoint, Options, Request);
archive(_, _, _) ->
    {error, {invalid_option, agent_id}}.

-doc "Create an agent configuration with its model and tools with default request options.".
-spec create(anthropic_client:client(), create_params()) -> result().
create(Client, Params) ->
    create(Client, Params, #{}).

-doc "Create an agent configuration with its model and tools and return the selected response representation.".
-spec create(anthropic_client:client(), create_params(), options()) -> result().
create(Client, #{model := _, name := _} = Params, Options) when is_map(Params) ->
    Endpoint = #{
        required_beta => <<"managed-agents-2026-04-01">>,
        template => ?COLLECTION,
        betas => maps:get(betas, Params, omit)
    },
    Body = maps:remove(betas, Params),
    Request = fun(View, Path, Resolved) ->
        Target = #{
            method => post,
            path => Path,
            mode => parsed,
            descriptor => <<"AgentCreateParams">>,
            response_descriptor => <<"BetaManagedAgentsAgent">>
        },
        anthropic_resource_request:dispatch(View, Target, Body, Resolved, none)
    end,
    anthropic_resource_request:with_endpoint(Client, Endpoint, Options, Request);
create(_, _, _) ->
    {error, {invalid_option, agent_params}}.

-doc "List agent configurations with ISO date filters with default request options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List agent configurations with ISO date filters and return the selected response representation.".
-spec list(anthropic_client:client(), list_params(), list_options()) -> list_result().
list(Client, Params, Options) when is_map(Params) ->
    Endpoint = #{
        required_beta => <<"managed-agents-2026-04-01">>,
        template => ?COLLECTION,
        betas => maps:get(betas, Params, omit)
    },
    Fields = maps:remove(betas, Params),
    Request = fun(View, Path, Resolved) ->
        Target = #{
            path => Path,
            query_descriptor => <<"AgentListParams">>,
            page => page_cursor,
            response_descriptor => <<"Beta.Agents.Page">>
        },
        anthropic_resource_request:list_endpoint(View, Target, Fields, Resolved)
    end,
    anthropic_resource_request:with_endpoint(Client, Endpoint, Options, Request);
list(_, _, _) ->
    {error, {invalid_option, query}}.

-doc "Retrieve an agent and optionally select a specific version with default request options.".
-spec retrieve(anthropic_client:client(), retrieve_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve an agent and optionally select a specific version and return the selected response representation.".
-spec retrieve(anthropic_client:client(), retrieve_params(), options()) -> result().
retrieve(Client, #{agent_id := Id} = Params, Options) when is_map(Params) ->
    Endpoint = #{
        required_beta => <<"managed-agents-2026-04-01">>,
        template => ?MEMBER,
        bindings => #{agent_id => Id},
        betas => maps:get(betas, Params, omit)
    },
    Fields = maps:with([version], Params),
    Request = fun(View, Path, Resolved) ->
        case anthropic_resource_request:query_fields(<<"AgentRetrieveParams">>, Fields) of
            {ok, Query} ->
                Target = #{
                    method => get,
                    path => Path,
                    mode => parsed,
                    query => Query,
                    response_descriptor => <<"BetaManagedAgentsAgent">>
                },
                anthropic_resource_request:dispatch(View, Target, none, Resolved, none);
            {error, _} = Error ->
                Error
        end
    end,
    anthropic_resource_request:with_endpoint(Client, Endpoint, Options, Request);
retrieve(_, _, _) ->
    {error, {invalid_option, agent_id}}.

-doc "Update the supplied fields of an agent configuration with default request options.".
-spec update(anthropic_client:client(), update_params()) -> result().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Update the supplied fields of an agent configuration and return the selected response representation.".
-spec update(anthropic_client:client(), update_params(), options()) -> result().
update(Client, #{agent_id := Id} = Params, Options) when is_map(Params) ->
    Endpoint = #{
        required_beta => <<"managed-agents-2026-04-01">>,
        template => ?MEMBER,
        bindings => #{agent_id => Id},
        betas => maps:get(betas, Params, omit)
    },
    Body = maps:without([agent_id, betas], Params),
    Request = fun(View, Path, Resolved) ->
        Target = #{
            method => post,
            path => Path,
            mode => parsed,
            descriptor => <<"AgentUpdateParams">>,
            response_descriptor => <<"BetaManagedAgentsAgent">>
        },
        anthropic_resource_request:dispatch(View, Target, Body, Resolved, none)
    end,
    anthropic_resource_request:with_endpoint(Client, Endpoint, Options, Request);
update(_, _, _) ->
    {error, {invalid_option, agent_id}}.
