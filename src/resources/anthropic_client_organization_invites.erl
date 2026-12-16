%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_organization_invites).

-moduledoc "Manage invitations to an organization.".

-export([create/2, create/3, delete/2, delete/3, list/2, list/3, retrieve/2, retrieve/3]).
-export([create_resource/4, list_resource/4, member/4]).
-export_type([create_params/0, id_params/0, list_params/0]).

-type create_params() :: #{
    email := binary(), role := binary(), rbac_group_ids => [binary()] | omit
}.
-type id_params() :: #{invite_id := binary()}.
-type list_params() :: #{
    after_id => binary() | omit,
    before_id => binary() | omit,
    email => binary() | omit,
    limit => 1..1000 | omit,
    roles => [binary()] | omit,
    statuses => [binary()] | omit
}.
-type response() :: anthropic_http:dispatch_result().
-type list_result() :: response() | {ok, anthropic_page:page()}.

-doc "Create an invitation for the given email and role using default client options.".
-spec create(anthropic_client:client(), create_params()) -> response().
create(Client, Params) ->
    create(Client, Params, #{}).

-doc "Create an invitation for the given email and role and return the selected representation.".
-spec create(
    anthropic_client:client(), create_params(), anthropic_resource_request:batch_id_options()
) -> response().
create(Client, Params, Options) ->
    create_resource(Client, Params, Options, <<"OrganizationInvite">>).

-doc "Create an invitation using the selected response model.".
-spec create_resource(
    anthropic_client:client(),
    create_params(),
    anthropic_resource_request:batch_id_options(),
    anthropic_schema:descriptor_id()
) -> response().
create_resource(Client, #{email := _, role := _} = Params, Options, Descriptor) ->
    Target = #{
        method => post,
        path => <<"/v1/organizations/invites">>,
        mode => parsed,
        descriptor => <<"Organization.InviteCreateParams">>,
        response_descriptor => Descriptor
    },
    anthropic_resource_request:dispatch(Client, Target, Params, Options, none);
create_resource(_, _, _, _) ->
    {error, {invalid_option, invite_params}}.

-doc "Delete an invitation by identifier using default client options.".
-spec delete(anthropic_client:client(), id_params()) -> response().
delete(Client, Params) ->
    delete(Client, Params, #{}).

-doc "Delete an invitation by identifier and return the selected representation.".
-spec delete(anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()) ->
    response().
delete(Client, Params, Options) ->
    member(Client, Params, Options, #{
        method => delete, response_descriptor => <<"Organization.InviteDeleteResponse">>
    }).

-doc "List invitations with role, status and cursor filters using default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List invitations with role, status and cursor filters and return the selected representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, Params, Options) ->
    list_resource(Client, Params, Options, <<"Organization.Invites.Page">>).

-doc "Fetch invitations with the page model of the calling namespace.".
-spec list_resource(
    anthropic_client:client(),
    list_params(),
    anthropic_resource_request:batch_list_options(),
    anthropic_schema:descriptor_id()
) -> list_result().
list_resource(Client, Params, Options, Descriptor) ->
    Target = #{
        path => <<"/v1/organizations/invites">>,
        query_descriptor => <<"Organization.InviteListParams">>,
        page => cursor,
        response_descriptor => Descriptor
    },
    anthropic_resource_request:list_endpoint(Client, Target, Params, Options).

-doc "Read an invitation by identifier using default client options.".
-spec retrieve(anthropic_client:client(), id_params()) -> response().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Read an invitation by identifier and return the selected representation.".
-spec retrieve(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> response().
retrieve(Client, Params, Options) ->
    member(Client, Params, Options, #{
        method => get, response_descriptor => <<"OrganizationInvite">>
    }).

-doc "Bind an invitation ID and use the supplied read or deletion model.".
-spec member(
    anthropic_client:client(),
    id_params(),
    anthropic_resource_request:batch_id_options(),
    #{method := get | delete, response_descriptor := anthropic_schema:descriptor_id()}
) -> response().
member(Client, #{invite_id := Id}, Options, Binding) ->
    Target = Binding#{template => <<"/v1/organizations/invites/{invite_id}">>},
    anthropic_resource_request:member(Client, Target, #{invite_id => Id}, none, Options);
member(_, _, _, _) ->
    {error, {invalid_option, invite_id}}.
