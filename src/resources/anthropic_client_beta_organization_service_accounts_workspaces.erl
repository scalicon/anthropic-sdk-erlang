%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_organization_service_accounts_workspaces).

-moduledoc "Manage the workspaces of an organization service account. Beta flags are optional.".

-export([add/2, add/3, list/2, list/3, remove/2, remove/3]).
-export_type([add_params/0, list_params/0, id_params/0]).

-type add_params() :: #{
    service_account_id := binary(),
    workspace_id := binary(),
    workspace_role := binary(),
    betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_params() :: #{
    service_account_id := binary(),
    limit => 1..100 | omit,
    page => binary() | null | omit,
    betas => [binary()] | omit
}.
-type list_result() :: result() | {ok, anthropic_page:page()}.
-type id_params() :: #{
    service_account_id := binary(),
    workspace_id := binary(),
    betas => [binary()] | omit
}.

-doc "Add the resource with default client options.".
-spec add(anthropic_client:client(), add_params()) -> result().
add(Client, Params) ->
    add(Client, Params, #{}).

-doc "Add the resource with the given representation and optional beta flags.".
-spec add(anthropic_client:client(), add_params(), anthropic_resource_request:batch_id_options()) ->
    result().
add(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_organization_service_accounts_workspaces:add_resource(
                Client,
                maps:remove(betas, Params),
                Resolved,
                <<"BetaServiceAccountWorkspaceMember">>
            );
        {error, _} = Error ->
            Error
    end;
add(_, _, _) ->
    {error, {invalid_option, params}}.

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
            anthropic_client_organization_service_accounts_workspaces:list_resource(
                Client,
                maps:remove(betas, Params),
                Resolved,
                <<"Beta.Organization.ServiceAccounts.Workspaces.Page">>
            );
        {error, _} = Error ->
            Error
    end;
list(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Remove the resource with default client options.".
-spec remove(anthropic_client:client(), id_params()) -> result().
remove(Client, Params) ->
    remove(Client, Params, #{}).

-doc "Remove the resource with the given representation and optional beta flags.".
-spec remove(anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()) ->
    result().
remove(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_organization_service_accounts_workspaces:remove_resource(
                Client,
                maps:remove(betas, Params),
                Resolved,
                <<"Beta.Organization.ServiceAccounts.WorkspaceRemoveResponse">>
            );
        {error, _} = Error ->
            Error
    end;
remove(_, _, _) ->
    {error, {invalid_option, params}}.
