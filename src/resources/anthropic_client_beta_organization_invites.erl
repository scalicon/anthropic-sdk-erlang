%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_organization_invites).

-moduledoc "Manage invitations to an organization. Beta flags are optional.".

-export([create/2, create/3, delete/2, delete/3, list/2, list/3, retrieve/2, retrieve/3]).
-export_type([create_params/0, id_params/0, list_params/0]).

-type create_params() :: #{
    email := binary(),
    role := binary(),
    rbac_group_ids => [binary()] | omit,
    betas => [binary()] | omit
}.
-type response() :: anthropic_http:dispatch_result().
-type id_params() :: #{
    invite_id := binary(),
    betas => [binary()] | omit
}.
-type list_params() :: #{
    after_id => binary() | omit,
    before_id => binary() | omit,
    email => binary() | omit,
    limit => 1..1000 | omit,
    roles => [binary()] | omit,
    statuses => [binary()] | omit,
    betas => [binary()] | omit
}.
-type list_result() :: response() | {ok, anthropic_page:page()}.

-doc "Create the resource with default client options.".
-spec create(anthropic_client:client(), create_params()) -> response().
create(Client, Params) ->
    create(Client, Params, #{}).

-doc "Create the resource with the given representation and optional beta flags.".
-spec create(
    anthropic_client:client(), create_params(), anthropic_resource_request:batch_id_options()
) -> response().
create(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_organization_invites:create_resource(
                Client, maps:remove(betas, Params), Resolved, <<"BetaOrganizationInvite">>
            );
        {error, _} = Error ->
            Error
    end;
create(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Delete the resource with default client options.".
-spec delete(anthropic_client:client(), id_params()) -> response().
delete(Client, Params) ->
    delete(Client, Params, #{}).

-doc "Delete the resource with the given representation and optional beta flags.".
-spec delete(anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()) ->
    response().
delete(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_organization_invites:member(
                Client, maps:remove(betas, Params), Resolved, #{
                    method => delete,
                    response_descriptor => <<"Beta.Organization.InviteDeleteResponse">>
                }
            );
        {error, _} = Error ->
            Error
    end;
delete(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "List records with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List records with the given representation and optional beta flags.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_organization_invites:list_resource(
                Client, maps:remove(betas, Params), Resolved, <<"Beta.Organization.Invites.Page">>
            );
        {error, _} = Error ->
            Error
    end;
list(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Retrieve the resource with default client options.".
-spec retrieve(anthropic_client:client(), id_params()) -> response().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve the resource with the given representation and optional beta flags.".
-spec retrieve(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> response().
retrieve(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_organization_invites:member(
                Client, maps:remove(betas, Params), Resolved, #{
                    method => get, response_descriptor => <<"BetaOrganizationInvite">>
                }
            );
        {error, _} = Error ->
            Error
    end;
retrieve(_, _, _) ->
    {error, {invalid_option, params}}.
