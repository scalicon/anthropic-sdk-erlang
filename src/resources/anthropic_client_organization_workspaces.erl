%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_organization_workspaces).

-moduledoc "Manage workspaces through the organization API with the supplied client credentials.".

-export([archive/2, archive/3, create/2, create/3, list/2, list/3]).
-export([retrieve/2, retrieve/3, update/2, update/3]).
-export([list_resource/4, lookup_resource/4]).
-export_type([id_params/0, create_params/0, list_params/0, update_params/0]).

-type optional_string() :: binary() | null | omit.
-type id_params() :: #{workspace_id := binary()}.
-type create_residency() :: #{
    allowed_inference_geos => [binary()] | binary() | null | omit,
    default_inference_geo => optional_string(),
    workspace_geo => optional_string()
}.
-type update_residency() :: #{
    allowed_inference_geos => [binary()] | binary() | null | omit,
    default_inference_geo => optional_string()
}.
-type create_params() :: #{
    name := binary(),
    data_residency => create_residency() | null | omit,
    display_color => optional_string(),
    external_key_id => optional_string(),
    tags => #{binary() => binary()} | null | omit,
    user_profile_id => optional_string()
}.
-type update_params() :: #{
    workspace_id := binary(),
    data_residency => update_residency() | null | omit,
    display_color => binary() | omit,
    external_key_id => binary() | omit,
    name => binary() | omit,
    tags => #{binary() => binary() | null} | null | omit,
    user_profile_id => binary() | omit
}.
-type list_params() :: #{
    after_id => binary() | omit,
    before_id => binary() | omit,
    ids => [binary()] | omit,
    include_archived => boolean() | omit,
    include_default => boolean() | omit,
    limit => 1..1000 | omit,
    user_profile_ids => [binary()] | omit
}.
-type options() :: anthropic_resource_request:batch_id_options().
-type list_options() :: anthropic_resource_request:batch_list_options().
-type response() :: anthropic_http:dispatch_result().
-type list_result() :: response() | {ok, anthropic_page:page()}.

-define(COLLECTION, <<"/v1/organizations/workspaces">>).
-define(MEMBER, <<"/v1/organizations/workspaces/{workspace_id}">>).

-doc "Archive a workspace with default request options.".
-spec archive(anthropic_client:client(), id_params()) -> response().
archive(Client, Params) ->
    archive(Client, Params, #{}).

-doc "Archive a workspace and return the selected representation of its response.".
-spec archive(anthropic_client:client(), id_params(), options()) -> response().
archive(Client, Params, Options) ->
    lookup_resource(Client, Params, Options, #{
        method => post,
        template => <<"/v1/organizations/workspaces/{workspace_id}/archive">>,
        response_descriptor => <<"Workspace">>
    }).

-doc "Create a workspace with default request options.".
-spec create(anthropic_client:client(), create_params()) -> response().
create(Client, Params) ->
    create(Client, Params, #{}).

-doc "Create a named workspace with optional tags, data residency and user profile settings.".
-spec create(anthropic_client:client(), create_params(), options()) -> response().
create(Client, #{name := Name} = Params, Options) when is_binary(Name) ->
    Target = #{
        method => post,
        path => ?COLLECTION,
        mode => parsed,
        descriptor => <<"Organization.WorkspaceCreateParams">>,
        response_descriptor => <<"Workspace">>
    },
    anthropic_resource_request:dispatch(Client, Target, Params, Options, none);
create(_, _, _) ->
    {error, {invalid_option, name}}.

-doc "List organization workspaces with default request options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List workspaces with optional filters and forward or backward continuation.".
-spec list(anthropic_client:client(), list_params(), list_options()) -> list_result().
list(Client, Params, Options) ->
    list_resource(Client, Params, Options, <<"Organization.Workspaces.Page">>).

-doc "Fetch a workspace list using the response model of the calling namespace.".
-spec list_resource(
    anthropic_client:client(),
    list_params(),
    list_options(),
    anthropic_schema:descriptor_id()
) -> list_result().
list_resource(Client, Params, Options, Descriptor) ->
    Target = #{
        path => ?COLLECTION,
        query_descriptor => <<"Organization.WorkspaceListParams">>,
        page => cursor,
        response_descriptor => Descriptor
    },
    anthropic_resource_request:list_endpoint(Client, Target, Params, Options).

-doc "Retrieve workspace metadata with default request options.".
-spec retrieve(anthropic_client:client(), id_params()) -> response().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve the identified workspace, encoding the ID as one path segment.".
-spec retrieve(anthropic_client:client(), id_params(), options()) -> response().
retrieve(Client, Params, Options) ->
    lookup_resource(Client, Params, Options, #{
        method => get, template => ?MEMBER, response_descriptor => <<"Workspace">>
    }).

-doc "Resolve the workspace ID and validate the selected lookup or archive response.".
-spec lookup_resource(
    anthropic_client:client(),
    id_params(),
    options(),
    #{
        method := get | post,
        template := binary(),
        response_descriptor := anthropic_schema:descriptor_id()
    }
) -> response().
lookup_resource(Client, #{workspace_id := Id}, Options, Target) ->
    anthropic_resource_request:member(Client, Target, #{workspace_id => Id}, none, Options);
lookup_resource(_, _, _, _) ->
    {error, {invalid_option, workspace_id}}.

-doc "Update selected workspace settings using default request options.".
-spec update(anthropic_client:client(), update_params()) -> response().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Update workspace settings, preserving explicit nulls in fields that allow them.".
-spec update(anthropic_client:client(), update_params(), options()) -> response().
update(Client, #{workspace_id := Id} = Params, Options) ->
    Target = #{
        method => post,
        template => ?MEMBER,
        descriptor => <<"Organization.WorkspaceUpdateParams">>,
        response_descriptor => <<"Workspace">>
    },
    anthropic_resource_request:member(
        Client, Target, #{workspace_id => Id}, maps:remove(workspace_id, Params), Options
    );
update(_, _, _) ->
    {error, {invalid_option, workspace_id}}.
