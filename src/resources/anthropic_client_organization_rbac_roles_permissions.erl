%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT

-module(anthropic_client_organization_rbac_roles_permissions).

-moduledoc "List permissions for one organization RBAC role.".

-export([list/2, list/3]).
-export_type([list_params/0]).

-type list_params() :: #{
    rbac_role_id := binary(), limit => 1..100 | omit, page => binary() | null | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "List the permissions of an organization RBAC role with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List the permissions of an organization RBAC role and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, #{rbac_role_id := RbacRoleId} = Params, Options) when is_map(Params) ->
    Target = #{
        template => <<"/v1/organizations/rbac_roles/{rbac_role_id}/permissions">>,
        method => get,
        query_descriptor => <<"Organization.RbacRoles.PermissionListParams">>,
        page => page_cursor
    },
    Input = #{
        bindings => #{rbac_role_id => RbacRoleId}, query_params => maps:with([limit, page], Params)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list(_, _, _) ->
    {error, {invalid_option, rbac_role_id}}.
