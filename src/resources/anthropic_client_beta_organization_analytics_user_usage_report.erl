%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_organization_analytics_user_usage_report).

-moduledoc "Read the organization report using ISO 8601 timestamps and optional filters.".

-export([list/2, list/3]).
-export_type([list_params/0]).

-type list_params() :: #{
    starting_at := binary(),
    ending_at => binary() | null | omit,
    page => binary() | null | omit,
    limit => 1..1000 | omit,
    claude_tag_categories => [binary()] | null | omit,
    claude_tag_user_ids => [binary()] | null | omit,
    context_windows => [binary()] | null | omit,
    group_by => [binary()] | null | omit,
    inference_geos => [binary()] | null | omit,
    models => [binary()] | null | omit,
    products => [binary()] | null | omit,
    rbac_group_ids => [binary()] | null | omit,
    slack_channel_ids => [binary()] | null | omit,
    speeds => [binary()] | null | omit,
    user_ids => [binary()] | null | omit,
    bucket_width => binary() | null | omit,
    exclude_deleted_users => boolean() | omit,
    order => binary() | omit,
    order_by => binary() | omit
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
        response_descriptor => <<"Beta.Organization.Analytics.UsageUsersItem.Page">>,
        template => <<"/v1/organizations/analytics/user_usage_report">>,
        method => get,
        query_descriptor => <<"UserUsageReportListParams">>,
        page => report
    },
    Input = #{
        query_params => maps:with(
            [
                claude_tag_categories,
                claude_tag_user_ids,
                context_windows,
                group_by,
                inference_geos,
                models,
                products,
                rbac_group_ids,
                slack_channel_ids,
                speeds,
                user_ids,
                bucket_width,
                exclude_deleted_users,
                order,
                order_by,
                starting_at,
                ending_at,
                page,
                limit
            ],
            Params
        )
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list(_, _, _) ->
    {error, {invalid_option, params}}.
