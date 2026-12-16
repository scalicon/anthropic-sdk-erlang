%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_organization_analytics_apps_chat_projects).

-moduledoc "Read organization analytics for projects; dates use ISO 8601 binaries.".

-export([list/2, list/3]).
-export([list_resource/4]).
-export_type([list_params/0]).

-type optional_string() :: binary() | null | omit.
-type list_params() :: #{
    date => optional_string(),
    starting_date => optional_string(),
    ending_date => optional_string(),
    filter => [binary()] | null | omit,
    group_by => [binary()] | null | omit,
    order => optional_string(),
    order_by => optional_string(),
    limit => 1..1000 | null | omit,
    page => optional_string()
}.
-type result() :: anthropic_http:dispatch_result() | {ok, anthropic_page:page()}.

-doc "Read the report with default client options.".
-spec list(anthropic_client:client(), list_params()) -> result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "Read the report and expose the decoded map, opaque cursor Page, Raw Response or Body.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) ->
    result().
list(Client, Params, Options) ->
    list_resource(Client, Params, Options, <<"Organization.Analytics.ProjectActivity.Page">>).

-doc "Fetch analytics using the response page model of the calling namespace.".
-spec list_resource(
    anthropic_client:client(),
    list_params(),
    anthropic_resource_request:batch_list_options(),
    anthropic_schema:descriptor_id()
) -> result().
list_resource(Client, Params, Options, Descriptor) ->
    Target = #{
        response_descriptor => Descriptor,
        path => <<"/v1/organizations/analytics/apps/chat/projects">>,
        query_descriptor => <<"Organization.Analytics.Apps.Chat.ProjectListParams">>,
        page => page_cursor
    },
    anthropic_resource_request:list_endpoint(Client, Target, Params, Options).
