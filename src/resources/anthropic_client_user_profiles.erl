%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_user_profiles).

-moduledoc "Stable User Profiles CRUD and pagination through the shared Anthropic client.".

-export([
    create/2, create/3,
    list/2, list/3,
    retrieve/2, retrieve/3,
    update/2, update/3,
    delete/2, delete/3
]).
-export_type([create_params/0, id_params/0, list_params/0, update_params/0]).

-type external_user_details() :: #{
    account_status => binary() | null | omit,
    country => binary() | null | omit,
    email_hash => binary() | null | omit,
    entity_type => binary() | null | omit,
    name_hash => binary() | null | omit,
    onboarded_at => binary() | omit,
    reference_id => binary() | null | omit
}.
-type create_params() :: #{
    access_type => binary() | omit,
    external_user_details => external_user_details() | omit,
    metadata => #{binary() => binary()} | omit,
    name => binary() | null | omit
}.
-type update_params() :: #{
    user_profile_id := binary(),
    access_type => binary() | null | omit,
    external_user_details => external_user_details() | omit,
    metadata => #{binary() => binary()} | omit,
    name => binary() | null | omit
}.
-type id_params() :: #{user_profile_id := binary()}.
-type list_params() :: #{
    enforcement_status => [binary()] | omit,
    limit => integer() | omit,
    order => binary() | omit,
    order_by => binary() | omit,
    page => binary() | omit
}.
-type options() :: anthropic_resource_request:batch_id_options().
-type list_options() :: anthropic_resource_request:batch_list_options().
-type result() :: anthropic_http:dispatch_result().

-define(USER_PROFILES_PATH, <<"/v1/user_profiles">>).
-define(USER_PROFILE_PATH, <<"/v1/user_profiles/{user_profile_id}">>).

-doc "Create a user profile using client defaults.".
-spec create(anthropic_client:client(), create_params()) -> result().
create(Client, Params) ->
    create(Client, Params, #{}).

-doc "Create a user profile, distinguishing omitted and explicitly null fields.".
-spec create(anthropic_client:client(), create_params(), options()) -> result().
create(Client, Params, Options) ->
    Target = #{
        method => post,
        path => ?USER_PROFILES_PATH,
        mode => parsed,
        descriptor => <<"UserProfileCreateParams">>,
        response_descriptor => <<"UserProfile">>
    },
    anthropic_resource_request:dispatch(Client, Target, Params, Options, none).

-doc "List user profiles with client defaults.".
-spec list(anthropic_client:client(), list_params()) -> result() | {ok, anthropic_page:page()}.
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List profiles using the service's opaque page cursor and optional filters.".
-spec list(anthropic_client:client(), list_params(), list_options()) ->
    result() | {ok, anthropic_page:page()}.
list(Client, Params, Options) ->
    case anthropic_resource_request:query_fields(<<"UserProfileListParams">>, Params) of
        {ok, Query} ->
            Target = #{
                method => get,
                path => ?USER_PROFILES_PATH,
                mode => parsed,
                query => Query,
                response_descriptor => <<"UserProfiles.Page">>
            },
            anthropic_resource_request:dispatch(Client, Target, none, Options, page_cursor);
        {error, _} = Error ->
            Error
    end.

-doc "Retrieve a user profile using client defaults.".
-spec retrieve(anthropic_client:client(), id_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve a profile by ID with the selected response representation.".
-spec retrieve(anthropic_client:client(), id_params(), options()) -> result().
retrieve(Client, Params, Options) ->
    member(
        Client, Params, Options, #{method => get, response_descriptor => <<"UserProfile">>}, none
    ).

-doc "Update a profile using client defaults.".
-spec update(anthropic_client:client(), update_params()) -> result().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Update mutable profile fields without sending the path identifier in the JSON body.".
-spec update(anthropic_client:client(), update_params(), options()) -> result().
update(Client, Params, Options) when is_map(Params) ->
    member(
        Client,
        Params,
        Options,
        #{
            method => post,
            descriptor => <<"UserProfileUpdateParams">>,
            response_descriptor => <<"UserProfile">>
        },
        maps:remove(user_profile_id, Params)
    );
update(_, _, _) ->
    {error, {invalid_option, user_profile_id}}.

-doc "Delete a user profile with client defaults.".
-spec delete(anthropic_client:client(), id_params()) -> result().
delete(Client, Params) ->
    delete(Client, Params, #{}).

-doc "Delete a profile by ID and return the service deletion response.".
-spec delete(anthropic_client:client(), id_params(), options()) -> result().
delete(Client, Params, Options) ->
    member(
        Client,
        Params,
        Options,
        #{method => delete, response_descriptor => <<"DeletedUserProfile">>},
        none
    ).

-doc "Validate the path identifier and apply the resource's selected body policy.".
-spec member(
    anthropic_client:client(),
    id_params(),
    options(),
    #{
        method := get | post | delete,
        descriptor => anthropic_schema:descriptor_id(),
        response_descriptor := anthropic_schema:descriptor_id()
    },
    none | create_params()
) -> result().
member(Client, #{user_profile_id := Id}, Options, Target, Body) ->
    case anthropic_path:path_template(?USER_PROFILE_PATH, #{user_profile_id => Id}) of
        {ok, Path} ->
            anthropic_resource_request:dispatch(
                Client, Target#{path => Path, mode => parsed}, Body, Options, none
            );
        {error, _} = Error ->
            Error
    end;
member(_, _, _, _, _) ->
    {error, {invalid_option, user_profile_id}}.
