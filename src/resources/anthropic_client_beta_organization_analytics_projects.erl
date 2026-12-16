%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_organization_analytics_projects).

-moduledoc "Read beta session project analytics.".

-export([list/2, list/3]).
-export_type([list_params/0]).

-type list_params() :: #{
    date => binary() | null | omit,
    ending_date => binary() | null | omit,
    filter => [binary()] | null | omit,
    group_by => [binary()] | null | omit,
    limit => 1..1000 | null | omit,
    order => binary() | null | omit,
    order_by => binary() | null | omit,
    page => binary() | null | omit,
    starting_date => binary() | null | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "List the session activity summarized by project with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List the session activity summarized by project and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"Beta.Organization.Analytics.SessionProjectActivity.Page">>,
        template => <<"/v1/organizations/analytics/projects">>,
        method => get,
        query_descriptor => <<"Beta.Organization.Analytics.ProjectListParams">>,
        page => page_cursor
    },
    Input = #{
        query_params => maps:with(
            [date, ending_date, filter, group_by, limit, order, order_by, page, starting_date],
            Params
        )
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list(_, _, _) ->
    {error, {invalid_option, params}}.
