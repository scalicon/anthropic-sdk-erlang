%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_organization_workspaces_members).

-export([add_resource/4, list_resource/4, remove_resource/4, retrieve_resource/4, update_resource/4]).

-moduledoc "Manage user membership in organization workspaces.".

-export([
    add/2, add/3, list/2, list/3, remove/2, remove/3, retrieve/2, retrieve/3, update/2, update/3
]).
-export_type([role_params/0, list_params/0, id_params/0]).

-type id_params() :: #{workspace_id := binary(), user_id := binary()}.
-type role_params() :: #{workspace_id := binary(), user_id := binary(), workspace_role := binary()}.
-type list_params() :: #{
    workspace_id := binary(),
    after_id => binary() | omit,
    before_id => binary() | omit,
    limit => 1..1000 | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "Assign an organization user to a workspace role with default client options.".
-spec add(anthropic_client:client(), role_params()) -> result().
add(Client, Params) ->
    add(Client, Params, #{}).

-doc "Assign an organization user to a workspace role and return the requested response representation.".
-spec add(anthropic_client:client(), role_params(), anthropic_resource_request:batch_id_options()) ->
    result().
add(Client, Params, Options) ->
    add_resource(Client, Params, Options, <<"WorkspaceMember">>).

-doc "Dispatch workspace add with the caller's response model.".
-spec add_resource(
    anthropic_client:client(),
    role_params(),
    anthropic_resource_request:batch_id_options(),
    anthropic_schema:descriptor_id()
) ->
    result().
add_resource(
    Client,
    #{workspace_id := WorkspaceId, user_id := _, workspace_role := _} = Params,
    Options,
    Descriptor
) when is_map(Params) ->
    Target = #{
        response_descriptor => Descriptor,
        template => <<"/v1/organizations/workspaces/{workspace_id}/members">>,
        method => post,
        body_descriptor => <<"Organization.Workspaces.MemberAddParams">>
    },
    Input = #{
        bindings => #{workspace_id => WorkspaceId},
        body => maps:without([workspace_id, betas], Params)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
add_resource(_, _, _, _) ->
    {error, {invalid_option, workspace_id}}.

-doc "List workspace users with forward or backward continuation with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List workspace users with forward or backward continuation and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, Params, Options) ->
    list_resource(Client, Params, Options, <<"Organization.Workspaces.Members.Page">>).

-doc "Dispatch workspace list with the caller's response model.".
-spec list_resource(
    anthropic_client:client(),
    list_params(),
    anthropic_resource_request:batch_list_options(),
    anthropic_schema:descriptor_id()
) -> list_result().
list_resource(Client, #{workspace_id := WorkspaceId} = Params, Options, Descriptor) when
    is_map(Params)
->
    Target = #{
        response_descriptor => Descriptor,
        template => <<"/v1/organizations/workspaces/{workspace_id}/members">>,
        method => get,
        query_descriptor => <<"Organization.Workspaces.MemberListParams">>,
        page => cursor
    },
    Input = #{
        bindings => #{workspace_id => WorkspaceId},
        query_params => maps:with([after_id, before_id, limit], Params)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list_resource(_, _, _, _) ->
    {error, {invalid_option, workspace_id}}.

-doc "Remove a user's workspace membership with default client options.".
-spec remove(anthropic_client:client(), id_params()) -> result().
remove(Client, Params) ->
    remove(Client, Params, #{}).

-doc "Remove a user's workspace membership and return the requested response representation.".
-spec remove(anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()) ->
    result().
remove(Client, Params, Options) ->
    remove_resource(Client, Params, Options, <<"Organization.Workspaces.MemberRemoveResponse">>).

-doc "Dispatch workspace remove with the caller's response model.".
-spec remove_resource(
    anthropic_client:client(),
    id_params(),
    anthropic_resource_request:batch_id_options(),
    anthropic_schema:descriptor_id()
) ->
    result().
remove_resource(
    Client, #{workspace_id := WorkspaceId, user_id := UserId} = Params, Options, Descriptor
) when
    is_map(Params)
->
    Target = #{
        response_descriptor => Descriptor,
        template => <<"/v1/organizations/workspaces/{workspace_id}/members/{user_id}">>,
        method => delete
    },
    Input = #{bindings => #{workspace_id => WorkspaceId, user_id => UserId}},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
remove_resource(_, _, _, _) ->
    {error, {invalid_option, user_id}}.

-doc "Retrieve the workspace role of one member with default client options.".
-spec retrieve(anthropic_client:client(), id_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve the workspace role of one member and return the requested response representation.".
-spec retrieve(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
retrieve(Client, Params, Options) ->
    retrieve_resource(Client, Params, Options, <<"WorkspaceMember">>).

-doc "Dispatch workspace retrieve with the caller's response model.".
-spec retrieve_resource(
    anthropic_client:client(),
    id_params(),
    anthropic_resource_request:batch_id_options(),
    anthropic_schema:descriptor_id()
) -> result().
retrieve_resource(
    Client, #{workspace_id := WorkspaceId, user_id := UserId} = Params, Options, Descriptor
) when
    is_map(Params)
->
    Target = #{
        response_descriptor => Descriptor,
        template => <<"/v1/organizations/workspaces/{workspace_id}/members/{user_id}">>,
        method => get
    },
    Input = #{bindings => #{workspace_id => WorkspaceId, user_id => UserId}},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
retrieve_resource(_, _, _, _) ->
    {error, {invalid_option, user_id}}.

-doc "Update the workspace role of one member with default client options.".
-spec update(anthropic_client:client(), role_params()) -> result().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Update the workspace role of one member and return the requested response representation.".
-spec update(
    anthropic_client:client(), role_params(), anthropic_resource_request:batch_id_options()
) -> result().
update(Client, Params, Options) ->
    update_resource(Client, Params, Options, <<"WorkspaceMember">>).

-doc "Dispatch workspace update with the caller's response model.".
-spec update_resource(
    anthropic_client:client(),
    role_params(),
    anthropic_resource_request:batch_id_options(),
    anthropic_schema:descriptor_id()
) -> result().
update_resource(
    Client,
    #{workspace_id := WorkspaceId, user_id := UserId, workspace_role := _} = Params,
    Options,
    Descriptor
) when is_map(Params) ->
    Target = #{
        response_descriptor => Descriptor,
        template => <<"/v1/organizations/workspaces/{workspace_id}/members/{user_id}">>,
        method => post,
        body_descriptor => <<"Organization.Workspaces.MemberUpdateParams">>
    },
    Input = #{
        bindings => #{workspace_id => WorkspaceId, user_id => UserId},
        body => maps:without([workspace_id, user_id, betas], Params)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
update_resource(_, _, _, _) ->
    {error, {invalid_option, user_id}}.
