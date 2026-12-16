%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_organization_rbac_groups_members).

-export([add_resource/4, list_resource/4, remove_resource/4]).

-moduledoc "Manage membership of organization RBAC groups.".

-export([add/2, add/3, list/2, list/3, remove/2, remove/3]).
-export_type([member_params/0, list_params/0]).

-type member_params() :: #{rbac_group_id := binary(), user_id := binary()}.
-type list_params() :: #{
    rbac_group_id := binary(), limit => 1..100 | omit, page => binary() | null | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "Add an organization user to a group with default client options.".
-spec add(anthropic_client:client(), member_params()) -> result().
add(Client, Params) ->
    add(Client, Params, #{}).

-doc "Add an organization user to a group and return the requested response representation.".
-spec add(
    anthropic_client:client(), member_params(), anthropic_resource_request:batch_id_options()
) -> result().
add(Client, Params, Options) ->
    add_resource(Client, Params, Options, <<"RBACGroupMember">>).

-doc "Dispatch RBAC add using the calling namespace's response model.".
-spec add_resource(
    anthropic_client:client(),
    member_params(),
    anthropic_resource_request:batch_id_options(),
    anthropic_schema:descriptor_id()
) -> result().
add_resource(
    Client, #{rbac_group_id := RbacGroupId, user_id := _} = Params, Options, Descriptor
) when is_map(Params) ->
    Target = #{
        response_descriptor => Descriptor,
        template => <<"/v1/organizations/rbac_groups/{rbac_group_id}/members">>,
        method => post,
        body_descriptor => <<"Organization.RbacGroups.MemberAddParams">>
    },
    Input = #{
        bindings => #{rbac_group_id => RbacGroupId},
        body => maps:without([rbac_group_id, betas], Params)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
add_resource(_, _, _, _) ->
    {error, {invalid_option, rbac_group_id}}.

-doc "List the users assigned to a group with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List the users assigned to a group and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, Params, Options) ->
    list_resource(Client, Params, Options, <<"Organization.RBAC.Groups.Members.Page">>).

-doc "Dispatch RBAC list using the calling namespace's response model.".
-spec list_resource(
    anthropic_client:client(),
    list_params(),
    anthropic_resource_request:batch_list_options(),
    anthropic_schema:descriptor_id()
) -> list_result().
list_resource(Client, #{rbac_group_id := RbacGroupId} = Params, Options, Descriptor) when
    is_map(Params)
->
    Target = #{
        response_descriptor => Descriptor,
        template => <<"/v1/organizations/rbac_groups/{rbac_group_id}/members">>,
        method => get,
        query_descriptor => <<"Organization.RbacGroups.MemberListParams">>,
        page => page_cursor
    },
    Input = #{
        bindings => #{rbac_group_id => RbacGroupId},
        query_params => maps:with([limit, page], Params)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list_resource(_, _, _, _) ->
    {error, {invalid_option, rbac_group_id}}.

-doc "Remove a user from the selected group with default client options.".
-spec remove(anthropic_client:client(), member_params()) -> result().
remove(Client, Params) ->
    remove(Client, Params, #{}).

-doc "Remove a user from the selected group and return the requested response representation.".
-spec remove(
    anthropic_client:client(), member_params(), anthropic_resource_request:batch_id_options()
) -> result().
remove(Client, Params, Options) ->
    remove_resource(Client, Params, Options, <<"DeletedRBACGroupMember">>).

-doc "Dispatch RBAC remove using the calling namespace's response model.".
-spec remove_resource(
    anthropic_client:client(),
    member_params(),
    anthropic_resource_request:batch_id_options(),
    anthropic_schema:descriptor_id()
) -> result().
remove_resource(
    Client, #{rbac_group_id := RbacGroupId, user_id := UserId} = Params, Options, Descriptor
) when
    is_map(Params)
->
    Target = #{
        response_descriptor => Descriptor,
        template => <<"/v1/organizations/rbac_groups/{rbac_group_id}/members/{user_id}">>,
        method => delete
    },
    Input = #{bindings => #{rbac_group_id => RbacGroupId, user_id => UserId}},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
remove_resource(_, _, _, _) ->
    {error, {invalid_option, user_id}}.
