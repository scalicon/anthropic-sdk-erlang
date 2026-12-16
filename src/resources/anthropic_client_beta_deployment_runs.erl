%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_deployment_runs).

-moduledoc "Retrieve and list beta deployment runs.".

-export([list/2, list/3, retrieve/2, retrieve/3]).
-export_type([list_params/0, retrieve_params/0]).

-type list_params() :: #{
    created_at_gt => binary() | omit,
    created_at_gte => binary() | omit,
    created_at_lt => binary() | omit,
    created_at_lte => binary() | omit,
    deployment_id => binary() | omit,
    has_error => boolean() | omit,
    limit => -2147483648..2147483647 | omit,
    page => binary() | omit,
    trigger_type => binary() | omit,
    betas => [binary()] | omit
}.
-type retrieve_params() :: #{deployment_run_id := binary(), betas => [binary()] | omit}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "List deployment runs using default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "Filter runs by deployment, trigger, error outcome or ISO timestamp range.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) ->
    list_result().
list(Client, Params, Options) when is_map(Params) ->
    Endpoint = #{
        required_beta => <<"managed-agents-2026-04-01">>,
        template => <<"/v1/deployment_runs">>,
        betas => maps:get(betas, Params, omit)
    },
    Fields = maps:remove(betas, Params),
    Request = fun(View, Path, Resolved) ->
        Target = #{
            path => Path,
            query_descriptor => <<"DeploymentRunListParams">>,
            page => page_cursor,
            response_descriptor => <<"Beta.DeploymentRuns.Page">>
        },
        anthropic_resource_request:list_endpoint(View, Target, Fields, Resolved)
    end,
    anthropic_resource_request:with_endpoint(Client, Endpoint, Options, Request);
list(_, _, _) ->
    {error, {invalid_option, query}}.

-doc "Retrieve a deployment run using default client options.".
-spec retrieve(anthropic_client:client(), retrieve_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Read one deployment run, preserving the selected response representation.".
-spec retrieve(
    anthropic_client:client(), retrieve_params(), anthropic_resource_request:batch_id_options()
) -> result().
retrieve(Client, #{deployment_run_id := Id} = Params, Options) ->
    Target = #{
        method => get,
        template => <<"/v1/deployment_runs/{deployment_run_id}">>,
        response_descriptor => <<"BetaManagedAgentsDeploymentRun">>
    },
    case
        anthropic_resource_request:with_betas(
            maps:get(betas, Params, omit), <<"managed-agents-2026-04-01">>, Options
        )
    of
        {ok, Resolved} ->
            anthropic_resource_request:member(
                Client, Target, #{deployment_run_id => Id}, none, Resolved
            );
        {error, _} = Error ->
            Error
    end;
retrieve(_, _, _) ->
    {error, {invalid_option, deployment_run_id}}.
