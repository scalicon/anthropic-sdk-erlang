%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_organization_rbac_groups).

-export([
    create_resource/4, delete_resource/4, list_resource/4, retrieve_resource/4, update_resource/4
]).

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
create(Client, Params, Options) ->
    create_resource(Client, Params, Options, <<"RBACGroup">>).

-doc "Dispatch RBAC create using the calling namespace's response model.".
-spec create_resource(
    anthropic_client:client(),
    create_params(),
    anthropic_resource_request:batch_id_options(),
    anthropic_schema:descriptor_id()
) -> result().
create_resource(Client, #{name := _} = Params, Options, Descriptor) when is_map(Params) ->
    Target = #{
        response_descriptor => Descriptor,
        template => <<"/v1/organizations/rbac_groups">>,
        method => post,
        body_descriptor => <<"Organization.RBACGroupCreateParams">>
    },
    Input = #{body => maps:without([betas], Params)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
create_resource(_, _, _, _) ->
    {error, {invalid_option, params}}.

-doc "Delete an organization RBAC group with default client options.".
-spec delete(anthropic_client:client(), id_params()) -> result().
delete(Client, Params) ->
    delete(Client, Params, #{}).

-doc "Delete an organization RBAC group and return the requested response representation.".
-spec delete(anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()) ->
    result().
delete(Client, Params, Options) ->
    delete_resource(Client, Params, Options, <<"DeletedRBACGroup">>).

-doc "Dispatch RBAC delete using the calling namespace's response model.".
-spec delete_resource(
    anthropic_client:client(),
    id_params(),
    anthropic_resource_request:batch_id_options(),
    anthropic_schema:descriptor_id()
) ->
    result().
delete_resource(Client, #{rbac_group_id := RbacGroupId} = Params, Options, Descriptor) when
    is_map(Params)
->
    Target = #{
        response_descriptor => Descriptor,
        template => <<"/v1/organizations/rbac_groups/{rbac_group_id}">>,
        method => delete
    },
    Input = #{bindings => #{rbac_group_id => RbacGroupId}},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
delete_resource(_, _, _, _) ->
    {error, {invalid_option, rbac_group_id}}.

-doc "List the organization's RBAC groups with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List the organization's RBAC groups and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, Params, Options) ->
    list_resource(Client, Params, Options, <<"Organization.RBAC.Groups.Page">>).

-doc "Dispatch RBAC list using the calling namespace's response model.".
-spec list_resource(
    anthropic_client:client(),
    list_params(),
    anthropic_resource_request:batch_list_options(),
    anthropic_schema:descriptor_id()
) -> list_result().
list_resource(Client, Params, Options, Descriptor) when is_map(Params) ->
    Target = #{
        response_descriptor => Descriptor,
        template => <<"/v1/organizations/rbac_groups">>,
        method => get,
        query_descriptor => <<"Organization.RBACGroupListParams">>,
        page => page_cursor
    },
    Input = #{query_params => maps:with([limit, page], Params)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list_resource(_, _, _, _) ->
    {error, {invalid_option, params}}.

-doc "Retrieve one organization RBAC group with default client options.".
-spec retrieve(anthropic_client:client(), id_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve one organization RBAC group and return the requested response representation.".
-spec retrieve(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
retrieve(Client, Params, Options) ->
    retrieve_resource(Client, Params, Options, <<"RBACGroup">>).

-doc "Dispatch RBAC retrieve using the calling namespace's response model.".
-spec retrieve_resource(
    anthropic_client:client(),
    id_params(),
    anthropic_resource_request:batch_id_options(),
    anthropic_schema:descriptor_id()
) -> result().
retrieve_resource(Client, #{rbac_group_id := RbacGroupId} = Params, Options, Descriptor) when
    is_map(Params)
->
    Target = #{
        response_descriptor => Descriptor,
        template => <<"/v1/organizations/rbac_groups/{rbac_group_id}">>,
        method => get
    },
    Input = #{bindings => #{rbac_group_id => RbacGroupId}},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
retrieve_resource(_, _, _, _) ->
    {error, {invalid_option, rbac_group_id}}.

-doc "Update the display name of an RBAC group with default client options.".
-spec update(anthropic_client:client(), update_params()) -> result().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Update the display name of an RBAC group and return the requested response representation.".
-spec update(
    anthropic_client:client(), update_params(), anthropic_resource_request:batch_id_options()
) -> result().
update(Client, Params, Options) ->
    update_resource(Client, Params, Options, <<"RBACGroup">>).

-doc "Dispatch RBAC update using the calling namespace's response model.".
-spec update_resource(
    anthropic_client:client(),
    update_params(),
    anthropic_resource_request:batch_id_options(),
    anthropic_schema:descriptor_id()
) -> result().
update_resource(Client, #{rbac_group_id := RbacGroupId} = Params, Options, Descriptor) when
    is_map(Params)
->
    Target = #{
        response_descriptor => Descriptor,
        template => <<"/v1/organizations/rbac_groups/{rbac_group_id}">>,
        method => post,
        body_descriptor => <<"Organization.RBACGroupUpdateParams">>
    },
    Input = #{
        bindings => #{rbac_group_id => RbacGroupId},
        body => maps:without([rbac_group_id, betas], Params)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
update_resource(_, _, _, _) ->
    {error, {invalid_option, rbac_group_id}}.
