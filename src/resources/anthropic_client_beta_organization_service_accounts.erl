%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_organization_service_accounts).

-moduledoc "Manage service accounts in an organization. Beta flags are optional.".

-export([
    archive/2, archive/3,
    create/2, create/3,
    list/2, list/3,
    retrieve/2, retrieve/3,
    update/2, update/3
]).
-export_type([id_params/0, create_params/0, list_params/0, update_params/0]).

-type id_params() :: #{
    service_account_id := binary(),
    betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type create_params() :: #{
    name := binary(),
    description => binary() | null | omit,
    organization_role => binary() | omit,
    betas => [binary()] | omit
}.
-type list_params() :: #{
    include_archived => boolean() | omit,
    limit => 1..100 | omit,
    page => binary() | null | omit,
    betas => [binary()] | omit
}.
-type list_result() :: result() | {ok, anthropic_page:page()}.
-type update_params() :: #{
    service_account_id := binary(),
    description => binary() | null | omit,
    organization_role => binary() | null | omit,
    betas => [binary()] | omit
}.

-doc "Archive the resource with default client options.".
-spec archive(anthropic_client:client(), id_params()) -> result().
archive(Client, Params) ->
    archive(Client, Params, #{}).

-doc "Archive the resource with the given representation and optional beta flags.".
-spec archive(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
archive(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_organization_service_accounts:archive_resource(
                Client, maps:remove(betas, Params), Resolved, <<"BetaServiceAccount">>
            );
        {error, _} = Error ->
            Error
    end;
archive(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Create the resource with default client options.".
-spec create(anthropic_client:client(), create_params()) -> result().
create(Client, Params) ->
    create(Client, Params, #{}).

-doc "Create the resource with the given representation and optional beta flags.".
-spec create(
    anthropic_client:client(), create_params(), anthropic_resource_request:batch_id_options()
) -> result().
create(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_organization_service_accounts:create_resource(
                Client, maps:remove(betas, Params), Resolved, <<"BetaServiceAccount">>
            );
        {error, _} = Error ->
            Error
    end;
create(_, _, _) ->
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
            anthropic_client_organization_service_accounts:list_resource(
                Client,
                maps:remove(betas, Params),
                Resolved,
                <<"Beta.Organization.ServiceAccounts.Page">>
            );
        {error, _} = Error ->
            Error
    end;
list(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Retrieve the resource with default client options.".
-spec retrieve(anthropic_client:client(), id_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve the resource with the given representation and optional beta flags.".
-spec retrieve(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
retrieve(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_organization_service_accounts:retrieve_resource(
                Client, maps:remove(betas, Params), Resolved, <<"BetaServiceAccount">>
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
-spec update(
    anthropic_client:client(), update_params(), anthropic_resource_request:batch_id_options()
) -> result().
update(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_organization_service_accounts:update_resource(
                Client, maps:remove(betas, Params), Resolved, <<"BetaServiceAccount">>
            );
        {error, _} = Error ->
            Error
    end;
update(_, _, _) ->
    {error, {invalid_option, params}}.
