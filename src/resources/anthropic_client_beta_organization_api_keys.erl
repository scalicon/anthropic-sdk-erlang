%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_organization_api_keys).

-moduledoc "List, retrieve and update API key records using the authenticated organization client. Beta flags are optional.".

-export([list/2, list/3, retrieve/2, retrieve/3, update/2, update/3]).
-export_type([list_params/0, retrieve_params/0, update_params/0]).

-type list_params() :: #{
    after_id => binary() | omit,
    before_id => binary() | omit,
    created_by_user_id => binary() | null | omit,
    limit => 1..1000 | omit,
    status => binary() | null | omit,
    workspace_id => binary() | null | omit,
    betas => [binary()] | omit
}.
-type list_options() :: anthropic_resource_request:batch_list_options().
-type result() :: anthropic_http:dispatch_result().
-type retrieve_params() :: #{
    api_key_id := binary(),
    betas => [binary()] | omit
}.
-type options() :: anthropic_resource_request:batch_id_options().
-type update_params() :: #{
    api_key_id := binary(),
    name => binary() | null | omit,
    status => binary() | null | omit,
    betas => [binary()] | omit
}.

-doc "List records with default client options.".
-spec list(anthropic_client:client(), list_params()) -> result() | {ok, anthropic_page:page()}.
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List records with the given representation and optional beta flags.".
-spec list(anthropic_client:client(), list_params(), list_options()) ->
    result() | {ok, anthropic_page:page()}.
list(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_organization_api_keys:list_resource(
                Client, maps:remove(betas, Params), Resolved, <<"Beta.Organization.APIKeys.Page">>
            );
        {error, _} = Error ->
            Error
    end;
list(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Retrieve the resource with default client options.".
-spec retrieve(anthropic_client:client(), retrieve_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve the resource with the given representation and optional beta flags.".
-spec retrieve(anthropic_client:client(), retrieve_params(), options()) -> result().
retrieve(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_organization_api_keys:retrieve_resource(
                Client, maps:remove(betas, Params), Resolved, <<"BetaAPIKey">>
            );
        {error, _} = Error ->
            Error
    end;
retrieve(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Update the resource with default client options.".
-spec update(anthropic_client:client(), update_params()) -> result().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Update the resource with the given representation and optional beta flags.".
-spec update(anthropic_client:client(), update_params(), options()) -> result().
update(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_organization_api_keys:update_resource(
                Client, maps:remove(betas, Params), Resolved, <<"BetaAPIKey">>
            );
        {error, _} = Error ->
            Error
    end;
update(_, _, _) ->
    {error, {invalid_option, params}}.
