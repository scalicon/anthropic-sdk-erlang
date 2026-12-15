%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT

-module(anthropic_client_organization_service_accounts_workspaces).

-moduledoc "Manage the workspaces of an organization service account.".

-export([add/2, add/3, list/2, list/3, remove/2, remove/3]).
-export_type([add_params/0, list_params/0, id_params/0]).

-type add_params() :: #{
    service_account_id := binary(), workspace_id := binary(), workspace_role := binary()
}.
-type id_params() :: #{service_account_id := binary(), workspace_id := binary()}.
-type list_params() :: #{
    service_account_id := binary(), limit => 1..100 | omit, page => binary() | null | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "Assign a service account to a workspace role with default client options.".
-spec add(anthropic_client:client(), add_params()) -> result().
add(Client, Params) ->
    add(Client, Params, #{}).

-doc "Assign a service account to a workspace role and return the requested response representation.".
-spec add(anthropic_client:client(), add_params(), anthropic_resource_request:batch_id_options()) ->
    result().
add(
    Client,
    #{service_account_id := ServiceAccountId, workspace_id := _, workspace_role := _} = Params,
    Options
) when is_map(Params) ->
    Target = #{
        template => <<"/v1/organizations/service_accounts/{service_account_id}/workspaces">>,
        method => post,
        body_descriptor => <<"Organization.ServiceAccounts.WorkspaceAddParams">>
    },
    Input = #{
        bindings => #{service_account_id => ServiceAccountId},
        body => maps:without([service_account_id, betas], Params)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
add(_, _, _) ->
    {error, {invalid_option, service_account_id}}.

-doc "List the workspaces assigned to a service account with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List the workspaces assigned to a service account and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, #{service_account_id := ServiceAccountId} = Params, Options) when is_map(Params) ->
    Target = #{
        template => <<"/v1/organizations/service_accounts/{service_account_id}/workspaces">>,
        method => get,
        query_descriptor => <<"Organization.ServiceAccounts.WorkspaceListParams">>,
        page => page_cursor
    },
    Input = #{
        bindings => #{service_account_id => ServiceAccountId},
        query_params => maps:with([limit, page], Params)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list(_, _, _) ->
    {error, {invalid_option, service_account_id}}.

-doc "Remove a service account from a workspace with default client options.".
-spec remove(anthropic_client:client(), id_params()) -> result().
remove(Client, Params) ->
    remove(Client, Params, #{}).

-doc "Remove a service account from a workspace and return the requested response representation.".
-spec remove(anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()) ->
    result().
remove(
    Client, #{service_account_id := ServiceAccountId, workspace_id := WorkspaceId} = Params, Options
) when is_map(Params) ->
    Target = #{
        template =>
            <<"/v1/organizations/service_accounts/{service_account_id}/workspaces/{workspace_id}">>,
        method => delete
    },
    Input = #{bindings => #{service_account_id => ServiceAccountId, workspace_id => WorkspaceId}},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
remove(_, _, _) ->
    {error, {invalid_option, workspace_id}}.
