%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_organization_workspaces_rate_limits).

-moduledoc "Read or update the rate limits of a workspace. Beta flags are optional.".

-export([list/2, list/3, update/2, update/3]).
-export_type([list_params/0, update_params/0]).

-type list_params() :: #{
    workspace_id := binary(),
    group_type => binary() | null | omit,
    include_inherited => boolean() | omit,
    limit => 1..1000 | null | omit,
    page => binary() | null | omit,
    betas => [binary()] | omit
}.
-type list_result() :: result() | {ok, anthropic_page:page()}.
-type update_params() :: #{
    workspace_id := binary(),
    rate_limit_id := binary(),
    limits := [update_value(), ...],
    betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type update_value() :: #{type := binary(), value := 0..9007199254740991 | null}.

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
            anthropic_client_organization_workspaces_rate_limits:list_resource(
                Client,
                maps:remove(betas, Params),
                Resolved,
                <<"Beta.Organization.Workspaces.RateLimits.Page">>
            );
        {error, _} = Error ->
            Error
    end;
list(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Update the resource with default client options.".
-spec update(anthropic_client:client(), update_params()) -> result().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Update the resource with the given representation and optional beta flags.".
-spec update(
    anthropic_client:client(), update_params(), anthropic_resource_request:batch_id_options()
) -> result().
update(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_organization_workspaces_rate_limits:update_resource(
                Client, maps:remove(betas, Params), Resolved, <<"BetaWorkspaceRateLimit">>
            );
        {error, _} = Error ->
            Error
    end;
update(_, _, _) ->
    {error, {invalid_option, params}}.
