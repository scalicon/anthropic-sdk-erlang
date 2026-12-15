%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT

-module(anthropic_client_organization_rbac_roles).

-moduledoc "Read available organization RBAC roles.".

-export([list/2, list/3, retrieve/2, retrieve/3]).
-export_type([list_params/0, id_params/0]).

-type id_params() :: #{rbac_role_id := binary()}.
-type list_params() :: #{limit => 1..100 | omit, page => binary() | null | omit}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "List available organization RBAC roles with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List available organization RBAC roles and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, Params, Options) when is_map(Params) ->
    Target = #{
        template => <<"/v1/organizations/rbac_roles">>,
        method => get,
        query_descriptor => <<"Organization.RBACRoleListParams">>,
        page => page_cursor
    },
    Input = #{query_params => maps:with([limit, page], Params)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Retrieve an organization RBAC role by ID with default client options.".
-spec retrieve(anthropic_client:client(), id_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve an organization RBAC role by ID and return the requested response representation.".
-spec retrieve(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
retrieve(Client, #{rbac_role_id := RbacRoleId} = Params, Options) when is_map(Params) ->
    Target = #{template => <<"/v1/organizations/rbac_roles/{rbac_role_id}">>, method => get},
    Input = #{bindings => #{rbac_role_id => RbacRoleId}},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
retrieve(_, _, _) ->
    {error, {invalid_option, rbac_role_id}}.
