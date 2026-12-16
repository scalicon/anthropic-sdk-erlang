%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_organization_users).

-moduledoc "List, retrieve, update and remove users in the authenticated organization. Beta flags are optional.".

-export([list/2, list/3, remove/2, remove/3, retrieve/2, retrieve/3, update/2, update/3]).
-export_type([list_params/0, id_params/0, update_params/0]).
-export([sign_out/2, sign_out/3]).

-type list_params() :: #{
    after_id => binary() | omit,
    before_id => binary() | omit,
    email => binary() | omit,
    limit => 1..1000 | omit,
    roles => [binary()] | omit,
    betas => [binary()] | omit
}.
-type list_options() :: anthropic_resource_request:batch_list_options().
-type response() :: anthropic_http:dispatch_result().
-type id_params() :: #{
    user_id := binary(),
    betas => [binary()] | omit
}.
-type options() :: anthropic_resource_request:batch_id_options().

-doc "Request sign-out for an organization user with default request options.".
-spec sign_out(anthropic_client:client(), id_params()) -> response().
sign_out(Client, Params) ->
    sign_out(Client, Params, #{}).

-doc "Request sign-out for the identified user and return the updated user response.".
-spec sign_out(anthropic_client:client(), id_params(), options()) -> response().
sign_out(Client, #{user_id := Id} = Params, Options) ->
    Target = #{
        template => <<"/v1/organizations/users/{user_id}/sign_out">>,
        method => post,
        response_descriptor => <<"BetaOrganizationUser">>,
        required_beta => <<"admin-user-sign-out-2026-10-08">>
    },
    Input = #{bindings => #{user_id => Id}, betas => maps:get(betas, Params, omit)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
sign_out(_, _, _) ->
    {error, {invalid_option, user_id}}.
-type update_params() :: #{
    user_id := binary(),
    role := binary(),
    betas => [binary()] | omit
}.

-doc "List records with default client options.".
-spec list(anthropic_client:client(), list_params()) -> response() | {ok, anthropic_page:page()}.
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List records with the given representation and optional beta flags.".
-spec list(anthropic_client:client(), list_params(), list_options()) ->
    response() | {ok, anthropic_page:page()}.
list(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_organization_users:list_resource(
                Client, maps:remove(betas, Params), Resolved, <<"Beta.Organization.Users.Page">>
            );
        {error, _} = Error ->
            Error
    end;
list(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Remove the resource with default client options.".
-spec remove(anthropic_client:client(), id_params()) -> response().
remove(Client, Params) ->
    remove(Client, Params, #{}).

-doc "Remove the resource with the given representation and optional beta flags.".
-spec remove(anthropic_client:client(), id_params(), options()) -> response().
remove(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_organization_users:member(
                Client,
                maps:remove(betas, Params),
                Resolved,
                #{
                    method => delete,
                    response_descriptor => <<"Beta.Organization.UserRemoveResponse">>
                },
                none
            );
        {error, _} = Error ->
            Error
    end;
remove(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Retrieve the resource with default client options.".
-spec retrieve(anthropic_client:client(), id_params()) -> response().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve the resource with the given representation and optional beta flags.".
-spec retrieve(anthropic_client:client(), id_params(), options()) -> response().
retrieve(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_organization_users:member(
                Client,
                maps:remove(betas, Params),
                Resolved,
                #{method => get, response_descriptor => <<"BetaOrganizationUser">>},
                none
            );
        {error, _} = Error ->
            Error
    end;
retrieve(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Update the resource with default client options.".
-spec update(anthropic_client:client(), update_params()) -> response().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Update the resource with the given representation and optional beta flags.".
-spec update(anthropic_client:client(), update_params(), options()) -> response().
update(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_organization_users:update_resource(
                Client, maps:remove(betas, Params), Resolved, <<"BetaOrganizationUser">>
            );
        {error, _} = Error ->
            Error
    end;
update(_, _, _) ->
    {error, {invalid_option, params}}.
