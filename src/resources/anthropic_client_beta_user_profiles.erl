%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_user_profiles).

-moduledoc "Manage beta User Profiles, including policy attestations and enrollment URLs.".

-export([create/2, create/3, update/2, update/3, list/2, list/3]).
-export([
    retrieve/2, retrieve/3, delete/2, delete/3, create_enrollment_url/2, create_enrollment_url/3
]).
-export_type([create_params/0, update_params/0, list_params/0, id_params/0]).

-type external_details() :: #{
    account_status => binary() | null | omit,
    country => binary() | null | omit,
    email_hash => binary() | null | omit,
    entity_type => binary() | null | omit,
    name_hash => binary() | null | omit,
    onboarded_at => binary() | omit,
    reference_id => binary() | null | omit
}.
-type attestation() :: #{type := binary(), eligibility_list_id => binary()}.
-type attestations() :: #{binary() => attestation() | null}.
-type create_params() :: #{
    access_type => binary() | omit,
    external_user_details => external_details() | omit,
    metadata => #{binary() => binary()} | omit,
    name => binary() | null | omit,
    policy_attestations => attestations() | omit,
    betas => [binary()] | omit
}.
-type update_params() :: #{
    user_profile_id := binary(),
    access_type => binary() | null | omit,
    external_user_details => external_details() | omit,
    metadata => #{binary() => binary()} | omit,
    name => binary() | null | omit,
    policy_attestations => attestations() | omit,
    betas => [binary()] | omit
}.
-type id_params() :: #{user_profile_id := binary(), betas => [binary()] | omit}.
-type list_params() :: #{
    enforcement_status => [binary()] | omit,
    limit => 1..1000 | omit,
    order => binary() | omit,
    order_by => binary() | omit,
    page => binary() | omit,
    betas => [binary()] | omit
}.
-type options() :: anthropic_resource_request:batch_id_options().
-type list_options() :: anthropic_resource_request:batch_list_options().
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-define(COLLECTION, <<"/v1/user_profiles">>).
-define(MEMBER, <<"/v1/user_profiles/{user_profile_id}">>).

-doc "Create a beta profile with optional policy attestations using default request options.".
-spec create(anthropic_client:client(), create_params()) -> result().
create(Client, Params) ->
    create(Client, Params, #{}).

-doc "Create a beta profile with optional policy attestations; explicit headers take precedence over named beta flags.".
-spec create(anthropic_client:client(), create_params(), options()) -> result().
create(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            Target = #{
                response_descriptor => <<"BetaUserProfile">>,
                method => post,
                path => ?COLLECTION,
                mode => parsed,
                descriptor => <<"Beta.UserProfileCreateParams">>
            },
            anthropic_resource_request:dispatch(
                Client, Target, maps:remove(betas, Params), Resolved, none
            );
        {error, _} = Error ->
            Error
    end;
create(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Update beta profile fields while preserving explicit nulls using default request options.".
-spec update(anthropic_client:client(), update_params()) -> result().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Update beta profile fields while preserving explicit nulls; explicit headers take precedence over named beta flags.".
-spec update(anthropic_client:client(), update_params(), options()) -> result().
update(Client, #{user_profile_id := Id} = Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            Target = #{
                response_descriptor => <<"BetaUserProfile">>,
                method => post,
                template => ?MEMBER,
                descriptor => <<"Beta.UserProfileUpdateParams">>
            },
            Body = maps:without([user_profile_id, betas], Params),
            anthropic_resource_request:member(
                Client, Target, #{user_profile_id => Id}, Body, Resolved
            );
        {error, _} = Error ->
            Error
    end;
update(_, _, _) ->
    {error, {invalid_option, user_profile_id}}.

-doc "List beta profiles by filter or opaque cursor using default request options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List beta profiles by filter or opaque cursor; explicit headers take precedence over named beta flags.".
-spec list(anthropic_client:client(), list_params(), list_options()) -> list_result().
list(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            Target = #{
                response_descriptor => <<"Beta.UserProfiles.Page">>,
                path => ?COLLECTION,
                query_descriptor => <<"Beta.UserProfileListParams">>,
                page => page_cursor
            },
            anthropic_resource_request:list_endpoint(
                Client, Target, maps:remove(betas, Params), Resolved
            );
        {error, _} = Error ->
            Error
    end;
list(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Retrieve one beta profile by identifier using default request options.".
-spec retrieve(anthropic_client:client(), id_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve one beta profile by identifier; explicit headers take precedence over named beta flags.".
-spec retrieve(anthropic_client:client(), id_params(), options()) -> result().
retrieve(Client, #{user_profile_id := Id} = Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            Target = #{
                response_descriptor => <<"BetaUserProfile">>, method => get, template => ?MEMBER
            },
            anthropic_resource_request:member(
                Client, Target, #{user_profile_id => Id}, none, Resolved
            );
        {error, _} = Error ->
            Error
    end;
retrieve(_, _, _) ->
    {error, {invalid_option, user_profile_id}}.

-doc "Delete one beta profile by identifier using default request options.".
-spec delete(anthropic_client:client(), id_params()) -> result().
delete(Client, Params) ->
    delete(Client, Params, #{}).

-doc "Delete one beta profile by identifier; explicit headers take precedence over named beta flags.".
-spec delete(anthropic_client:client(), id_params(), options()) -> result().
delete(Client, #{user_profile_id := Id} = Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            Target = #{
                response_descriptor => <<"BetaDeletedUserProfile">>,
                method => delete,
                template => ?MEMBER
            },
            anthropic_resource_request:member(
                Client, Target, #{user_profile_id => Id}, none, Resolved
            );
        {error, _} = Error ->
            Error
    end;
delete(_, _, _) ->
    {error, {invalid_option, user_profile_id}}.

-doc "Create an enrollment URL for one beta profile using default request options.".
-spec create_enrollment_url(anthropic_client:client(), id_params()) -> result().
create_enrollment_url(Client, Params) ->
    create_enrollment_url(Client, Params, #{}).

-doc "Create an enrollment URL for one beta profile; explicit headers take precedence over named beta flags.".
-spec create_enrollment_url(anthropic_client:client(), id_params(), options()) -> result().
create_enrollment_url(Client, #{user_profile_id := Id} = Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            Target = #{
                response_descriptor => <<"BetaUserProfileEnrollmentURL">>,
                method => post,
                template => <<"/v1/user_profiles/{user_profile_id}/enrollment_url">>
            },
            anthropic_resource_request:member(
                Client, Target, #{user_profile_id => Id}, none, Resolved
            );
        {error, _} = Error ->
            Error
    end;
create_enrollment_url(_, _, _) ->
    {error, {invalid_option, user_profile_id}}.
