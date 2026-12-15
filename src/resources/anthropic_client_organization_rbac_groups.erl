%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT

-module(anthropic_client_organization_rbac_groups).

-moduledoc "Manage organization RBAC groups.".

-export([
    create/2, create/3,
    delete/2, delete/3,
    list/2, list/3,
    retrieve/2, retrieve/3,
    update/2, update/3
]).
-export_type([create_params/0, id_params/0, list_params/0, update_params/0]).

-type id_params() :: #{rbac_group_id := binary()}.
-type create_params() :: #{name := binary()}.
-type update_params() :: #{rbac_group_id := binary(), name => binary() | null | omit}.
-type list_params() :: #{limit => 1..100 | omit, page => binary() | null | omit}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "Create an organization RBAC group with default client options.".
-spec create(anthropic_client:client(), create_params()) -> result().
create(Client, Params) ->
    create(Client, Params, #{}).

-doc "Create an organization RBAC group and return the requested response representation.".
-spec create(
    anthropic_client:client(), create_params(), anthropic_resource_request:batch_id_options()
) -> result().
create(Client, #{name := _} = Params, Options) when is_map(Params) ->
    Target = #{
        template => <<"/v1/organizations/rbac_groups">>,
        method => post,
        body_descriptor => <<"Organization.RBACGroupCreateParams">>
    },
    Input = #{body => maps:without([betas], Params)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
create(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Delete an organization RBAC group with default client options.".
-spec delete(anthropic_client:client(), id_params()) -> result().
delete(Client, Params) ->
    delete(Client, Params, #{}).

-doc "Delete an organization RBAC group and return the requested response representation.".
-spec delete(anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()) ->
    result().
delete(Client, #{rbac_group_id := RbacGroupId} = Params, Options) when is_map(Params) ->
    Target = #{template => <<"/v1/organizations/rbac_groups/{rbac_group_id}">>, method => delete},
    Input = #{bindings => #{rbac_group_id => RbacGroupId}},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
delete(_, _, _) ->
    {error, {invalid_option, rbac_group_id}}.

-doc "List the organization's RBAC groups with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List the organization's RBAC groups and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, Params, Options) when is_map(Params) ->
    Target = #{
        template => <<"/v1/organizations/rbac_groups">>,
        method => get,
        query_descriptor => <<"Organization.RBACGroupListParams">>,
        page => page_cursor
    },
    Input = #{query_params => maps:with([limit, page], Params)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Retrieve one organization RBAC group with default client options.".
-spec retrieve(anthropic_client:client(), id_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve one organization RBAC group and return the requested response representation.".
-spec retrieve(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
retrieve(Client, #{rbac_group_id := RbacGroupId} = Params, Options) when is_map(Params) ->
    Target = #{template => <<"/v1/organizations/rbac_groups/{rbac_group_id}">>, method => get},
    Input = #{bindings => #{rbac_group_id => RbacGroupId}},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
retrieve(_, _, _) ->
    {error, {invalid_option, rbac_group_id}}.

-doc "Update the display name of an RBAC group with default client options.".
-spec update(anthropic_client:client(), update_params()) -> result().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Update the display name of an RBAC group and return the requested response representation.".
-spec update(
    anthropic_client:client(), update_params(), anthropic_resource_request:batch_id_options()
) -> result().
update(Client, #{rbac_group_id := RbacGroupId} = Params, Options) when is_map(Params) ->
    Target = #{
        template => <<"/v1/organizations/rbac_groups/{rbac_group_id}">>,
        method => post,
        body_descriptor => <<"Organization.RBACGroupUpdateParams">>
    },
    Input = #{
        bindings => #{rbac_group_id => RbacGroupId},
        body => maps:without([rbac_group_id, betas], Params)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
update(_, _, _) ->
    {error, {invalid_option, rbac_group_id}}.
