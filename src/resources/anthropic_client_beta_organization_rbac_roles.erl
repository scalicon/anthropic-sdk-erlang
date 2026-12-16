%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_organization_rbac_roles).

-moduledoc "Read available organization RBAC roles. Beta flags are optional.".

-export([list/2, list/3, retrieve/2, retrieve/3]).
-export_type([list_params/0, id_params/0]).

-type list_params() :: #{
    limit => 1..100 | omit,
    page => binary() | null | omit,
    betas => [binary()] | omit
}.
-type list_result() :: result() | {ok, anthropic_page:page()}.
-type id_params() :: #{
    rbac_role_id := binary(),
    betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result().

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
            anthropic_client_organization_rbac_roles:list_resource(
                Client,
                maps:remove(betas, Params),
                Resolved,
                <<"Beta.Organization.RBAC.Roles.Page">>
            );
        {error, _} = Error ->
            Error
    end;
list(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Retrieve the resource with default client options.".
-spec retrieve(anthropic_client:client(), id_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve the resource with the given representation and optional beta flags.".
-spec retrieve(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
retrieve(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_organization_rbac_roles:retrieve_resource(
                Client, maps:remove(betas, Params), Resolved, <<"BetaRBACRole">>
            );
        {error, _} = Error ->
            Error
    end;
retrieve(_, _, _) ->
    {error, {invalid_option, params}}.
