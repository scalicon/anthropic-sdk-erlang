%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_organization_analytics_apps_chat_projects).

-moduledoc "Read organization analytics for projects; dates use ISO 8601 binaries. Beta flags are optional.".

-export([list/2, list/3]).
-export_type([list_params/0]).

-type list_params() :: #{
    date => optional_string(),
    starting_date => optional_string(),
    ending_date => optional_string(),
    filter => [binary()] | null | omit,
    group_by => [binary()] | null | omit,
    order => optional_string(),
    order_by => optional_string(),
    limit => 1..1000 | null | omit,
    page => optional_string(),
    betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result() | {ok, anthropic_page:page()}.
-type optional_string() :: binary() | null | omit.

-doc "List records with default client options.".
-spec list(anthropic_client:client(), list_params()) -> result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List records with the given representation and optional beta flags.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> result().
list(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_organization_analytics_apps_chat_projects:list_resource(
                Client,
                maps:remove(betas, Params),
                Resolved,
                <<"Beta.Organization.Analytics.ProjectActivity.Page">>
            );
        {error, _} = Error ->
            Error
    end;
list(_, _, _) ->
    {error, {invalid_option, params}}.
