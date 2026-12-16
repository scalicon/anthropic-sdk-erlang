%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_organization_service_accounts_workspaces).

-export([add_resource/4, list_resource/4, remove_resource/4]).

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
add(Client, Params, Options) ->
    add_resource(Client, Params, Options, <<"ServiceAccountWorkspaceMember">>).

-doc "Dispatch add with the response model of the caller's namespace.".
-spec add_resource(
    anthropic_client:client(),
    add_params(),
    anthropic_resource_request:batch_id_options(),
    anthropic_schema:descriptor_id()
) ->
    result().
add_resource(
    Client,
    #{service_account_id := ServiceAccountId, workspace_id := _, workspace_role := _} = Params,
    Options,
    Descriptor
) when is_map(Params) ->
    Target = #{
        response_descriptor => Descriptor,
        template => <<"/v1/organizations/service_accounts/{service_account_id}/workspaces">>,
        method => post,
        body_descriptor => <<"Organization.ServiceAccounts.WorkspaceAddParams">>
    },
    Input = #{
        bindings => #{service_account_id => ServiceAccountId},
        body => maps:without([service_account_id, betas], Params)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
add_resource(_, _, _, _) ->
    {error, {invalid_option, service_account_id}}.

-doc "List the workspaces assigned to a service account with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List the workspaces assigned to a service account and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, Params, Options) ->
    list_resource(Client, Params, Options, <<"Organization.ServiceAccounts.Workspaces.Page">>).

-doc "Dispatch list with the response model of the caller's namespace.".
-spec list_resource(
    anthropic_client:client(),
    list_params(),
    anthropic_resource_request:batch_list_options(),
    anthropic_schema:descriptor_id()
) -> list_result().
list_resource(Client, #{service_account_id := ServiceAccountId} = Params, Options, Descriptor) when
    is_map(Params)
->
    Target = #{
        response_descriptor => Descriptor,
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
list_resource(_, _, _, _) ->
    {error, {invalid_option, service_account_id}}.

-doc "Remove a service account from a workspace with default client options.".
-spec remove(anthropic_client:client(), id_params()) -> result().
remove(Client, Params) ->
    remove(Client, Params, #{}).

-doc "Remove a service account from a workspace and return the requested response representation.".
-spec remove(anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()) ->
    result().
remove(Client, Params, Options) ->
    remove_resource(
        Client, Params, Options, <<"Organization.ServiceAccounts.WorkspaceRemoveResponse">>
    ).

-doc "Dispatch remove with the response model of the caller's namespace.".
-spec remove_resource(
    anthropic_client:client(),
    id_params(),
    anthropic_resource_request:batch_id_options(),
    anthropic_schema:descriptor_id()
) ->
    result().
remove_resource(
    Client,
    #{service_account_id := ServiceAccountId, workspace_id := WorkspaceId} = Params,
    Options,
    Descriptor
) when is_map(Params) ->
    Target = #{
        response_descriptor => Descriptor,
        template =>
            <<"/v1/organizations/service_accounts/{service_account_id}/workspaces/{workspace_id}">>,
        method => delete
    },
    Input = #{bindings => #{service_account_id => ServiceAccountId, workspace_id => WorkspaceId}},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
remove_resource(_, _, _, _) ->
    {error, {invalid_option, workspace_id}}.
