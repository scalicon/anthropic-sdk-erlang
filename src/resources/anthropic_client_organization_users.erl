%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_organization_users).

-moduledoc "List, retrieve, update and remove users in the authenticated organization.".

-export([list/2, list/3, retrieve/2, retrieve/3, update/2, update/3, remove/2, remove/3]).
-export([list_resource/4, update_resource/4, member/5]).
-export_type([list_params/0, id_params/0, update_params/0]).

-type list_params() :: #{
    after_id => binary() | omit,
    before_id => binary() | omit,
    email => binary() | omit,
    limit => 1..1000 | omit,
    roles => [binary()] | omit
}.
-type id_params() :: #{user_id := binary()}.
-type update_params() :: #{user_id := binary(), role := binary()}.
-type options() :: anthropic_resource_request:batch_id_options().
-type list_options() :: anthropic_resource_request:batch_list_options().
-type response() :: anthropic_http:dispatch_result().

-doc "List organization users with client defaults.".
-spec list(anthropic_client:client(), list_params()) -> response() | {ok, anthropic_page:page()}.
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List organization users by email, role and cursor using the selected representation.".
-spec list(anthropic_client:client(), list_params(), list_options()) ->
    response() | {ok, anthropic_page:page()}.
list(Client, Params, Options) ->
    list_resource(Client, Params, Options, <<"Organization.Users.Page">>).

-doc "List users with the response page model selected by the caller.".
-spec list_resource(
    anthropic_client:client(),
    list_params(),
    list_options(),
    anthropic_schema:descriptor_id()
) -> response() | {ok, anthropic_page:page()}.
list_resource(Client, Params, Options, Descriptor) ->
    case anthropic_resource_request:query_fields(<<"Organization.UserListParams">>, Params) of
        {ok, Query} ->
            Target = #{
                method => get,
                path => <<"/v1/organizations/users">>,
                mode => parsed,
                query => Query,
                response_descriptor => Descriptor
            },
            anthropic_resource_request:dispatch(Client, Target, none, Options, cursor);
        {error, _} = Error ->
            Error
    end.

-doc "Retrieve an organization user with default client options.".
-spec retrieve(anthropic_client:client(), id_params()) -> response().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve a user by ID in the selected response representation.".
-spec retrieve(anthropic_client:client(), id_params(), options()) -> response().
retrieve(Client, Params, Options) ->
    member(
        Client,
        Params,
        Options,
        #{method => get, response_descriptor => <<"OrganizationUser">>},
        none
    ).

-doc "Update a user's organization role with default client options.".
-spec update(anthropic_client:client(), update_params()) -> response().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Set a user's organization role; authorization is evaluated by the service.".
-spec update(anthropic_client:client(), update_params(), options()) -> response().
update(Client, Params, Options) ->
    update_resource(Client, Params, Options, <<"OrganizationUser">>).

-doc "Update a role and validate the response against the calling namespace's model.".
-spec update_resource(
    anthropic_client:client(),
    update_params(),
    options(),
    anthropic_schema:descriptor_id()
) -> response().
update_resource(Client, #{user_id := Id, role := Role}, Options, Descriptor) when is_binary(Role) ->
    Target = #{
        method => post,
        descriptor => <<"Organization.UserUpdateParams">>,
        response_descriptor => Descriptor
    },
    member(Client, #{user_id => Id}, Options, Target, #{role => Role});
update_resource(_, _, _, _) ->
    {error, {invalid_option, role}}.

-doc "Remove an organization member using default client options.".
-spec remove(anthropic_client:client(), id_params()) -> response().
remove(Client, Params) ->
    remove(Client, Params, #{}).

-doc "Remove the identified user and return the service's removal response.".
-spec remove(anthropic_client:client(), id_params(), options()) -> response().
remove(Client, Params, Options) ->
    Target = #{method => delete, response_descriptor => <<"Organization.UserRemoveResponse">>},
    member(Client, Params, Options, Target, none).

-doc "Resolve the user ID and delegate to the shared resource dispatcher.".
-spec member(
    anthropic_client:client(),
    id_params(),
    options(),
    #{
        method := get | post | delete,
        descriptor => anthropic_schema:descriptor_id(),
        response_descriptor := anthropic_schema:descriptor_id()
    },
    none | #{role := binary()}
) -> response().
member(Client, #{user_id := Id}, Options, Target, Body) ->
    Template = <<"/v1/organizations/users/{user_id}">>,
    anthropic_resource_request:member(
        Client, Target#{template => Template}, #{user_id => Id}, Body, Options
    );
member(_, _, _, _, _) ->
    {error, {invalid_option, user_id}}.
