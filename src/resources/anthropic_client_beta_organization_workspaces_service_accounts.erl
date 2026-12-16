%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_organization_workspaces_service_accounts).

-moduledoc "Manage workspace membership for organization service accounts. Beta flags are optional.".

-export([
    add/2, add/3, list/2, list/3, remove/2, remove/3, retrieve/2, retrieve/3, update/2, update/3
]).
-export_type([role_params/0, list_params/0, id_params/0]).

-type role_params() :: #{
    workspace_id := binary(),
    service_account_id := binary(),
    workspace_role := binary(),
    betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_params() :: #{
    workspace_id := binary(),
    limit => 1..100 | omit,
    page => binary() | null | omit,
    betas => [binary()] | omit
}.
-type list_result() :: result() | {ok, anthropic_page:page()}.
-type id_params() :: #{
    workspace_id := binary(),
    service_account_id := binary(),
    betas => [binary()] | omit
}.

-doc "Add the resource with default client options.".
-spec add(anthropic_client:client(), role_params()) -> result().
add(Client, Params) ->
    add(Client, Params, #{}).

-doc "Add the resource with the given representation and optional beta flags.".
-spec add(anthropic_client:client(), role_params(), anthropic_resource_request:batch_id_options()) ->
    result().
add(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_organization_workspaces_service_accounts:add_resource(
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
            anthropic_client_organization_workspaces_service_accounts:list_resource(
                Client,
                maps:remove(betas, Params),
                Resolved,
                <<"Beta.Organization.Workspaces.ServiceAccounts.Page">>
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
            anthropic_client_organization_workspaces_service_accounts:remove_resource(
                Client,
                maps:remove(betas, Params),
                Resolved,
                <<"Beta.Organization.Workspaces.ServiceAccountRemoveResponse">>
            );
        {error, _} = Error ->
            Error
    end;
remove(_, _, _) ->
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
            anthropic_client_organization_workspaces_service_accounts:retrieve_resource(
                Client,
                maps:remove(betas, Params),
                Resolved,
                <<"BetaServiceAccountWorkspaceMember">>
            );
        {error, _} = Error ->
            Error
    end;
retrieve(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Update the resource with default client options.".
-spec update(anthropic_client:client(), role_params()) -> result().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Update the resource with the given representation and optional beta flags.".
-spec update(
    anthropic_client:client(), role_params(), anthropic_resource_request:batch_id_options()
) -> result().
update(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_organization_workspaces_service_accounts:update_resource(
                Client,
                maps:remove(betas, Params),
                Resolved,
                <<"BetaServiceAccountWorkspaceMember">>
            );
        {error, _} = Error ->
            Error
    end;
update(_, _, _) ->
    {error, {invalid_option, params}}.
