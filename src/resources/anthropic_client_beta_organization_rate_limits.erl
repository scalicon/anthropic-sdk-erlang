%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_organization_rate_limits).

-moduledoc "Read the rate limit groups visible to the organization. Beta flags are optional.".

-export([list/2, list/3]).
-export_type([list_params/0]).

-type list_params() :: #{
    group_type => binary() | null | omit,
    limit => 1..1000 | null | omit,
    model => binary() | null | omit,
    page => binary() | null | omit,
    betas => [binary()] | omit
}.
-type list_result() :: response() | {ok, anthropic_page:page()}.
-type response() :: anthropic_http:dispatch_result().

-doc "List records with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List records with the given representation and optional beta flags.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_organization_rate_limits:list_resource(
                Client,
                maps:remove(betas, Params),
                Resolved,
                <<"Beta.Organization.RateLimits.Page">>
            );
        {error, _} = Error ->
            Error
    end;
list(_, _, _) ->
    {error, {invalid_option, params}}.
