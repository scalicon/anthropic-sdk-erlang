%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_organization_analytics_usage).

-moduledoc "Read the organization report using ISO 8601 timestamps and optional filters.".

-export([list/2, list/3]).
-export_type([list_params/0]).

-type list_params() :: #{
    starting_at := binary(),
    ending_at => binary() | null | omit,
    page => binary() | null | omit,
    limit => 1..1000 | omit,
    actor_ids => [binary()] | null | omit,
    actor_types => [binary()] | null | omit,
    agent_ids => [binary()] | null | omit,
    api_key_ids => [binary()] | null | omit,
    claude_tag_categories => [binary()] | null | omit,
    claude_tag_user_ids => [binary()] | null | omit,
    context_windows => [binary()] | null | omit,
    deployment_ids => [binary()] | null | omit,
    environment_ids => [binary()] | null | omit,
    group_by => [binary()] | null | omit,
    inference_geos => [binary()] | null | omit,
    models => [binary()] | null | omit,
    organization_ids => [binary()] | null | omit,
    products => [binary()] | null | omit,
    rbac_group_ids => [binary()] | null | omit,
    service_tiers => [binary()] | null | omit,
    session_ids => [binary()] | null | omit,
    slack_channel_ids => [binary()] | null | omit,
    speeds => [binary()] | null | omit,
    user_profile_ids => [binary()] | null | omit,
    workspace_ids => [binary()] | null | omit,
    time_bucket_width => binary() | null | omit,
    exclude_deleted_users => boolean() | omit,
    order => binary() | omit,
    order_by => binary() | omit,
    betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "Read the data and available continuation for this analytics report with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "Read the data and available continuation for this analytics report and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, #{starting_at := _} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"Beta.Organization.Analytics.UsageItem.Page">>,
        template => <<"/v1/organizations/analytics/usage">>,
        method => get,
        query_descriptor => <<"UsageListParams">>,
        required_beta => <<"analytics-usage-cost-2026-08-24">>,
        page => report
    },
    Input = #{
        query_params => maps:with(
            [
                actor_ids,
                actor_types,
                agent_ids,
                api_key_ids,
                claude_tag_categories,
                claude_tag_user_ids,
                context_windows,
                deployment_ids,
                environment_ids,
                group_by,
                inference_geos,
                models,
                organization_ids,
                products,
                rbac_group_ids,
                service_tiers,
                session_ids,
                slack_channel_ids,
                speeds,
                user_profile_ids,
                workspace_ids,
                time_bucket_width,
                exclude_deleted_users,
                order,
                order_by,
                starting_at,
                ending_at,
                page,
                limit
            ],
            Params
        ),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list(_, _, _) ->
    {error, {invalid_option, params}}.
