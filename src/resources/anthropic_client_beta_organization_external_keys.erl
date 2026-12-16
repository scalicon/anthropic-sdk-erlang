%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_organization_external_keys).

-moduledoc "Manage external key configurations registered with the organization. Beta flags are optional.".

-export([delete/2, delete/3, list/2, list/3, retrieve/2, retrieve/3, validate/2, validate/3]).
-export_type([id_params/0, list_params/0]).
-export([create/2, create/3, update/2, update/3]).
-export_type([create_params/0, update_params/0]).

-type optional_string() :: binary() | null | omit.
-type provider_config() ::
    #{
        type := binary(),
        kms_arn := binary(),
        region => optional_string(),
        role_arn => optional_string()
    }
    | #{type := binary(), key_name := binary()}
    | #{
        type := binary(),
        key_name := binary(),
        tenant_id := binary(),
        vault_uri := binary(),
        client_id => optional_string()
    }.
-type create_params() :: #{
    provider_config := provider_config(),
    display_name => optional_string(),
    geo => binary() | omit,
    user_profile_id => optional_string(),
    betas => [binary()] | omit
}.
-type update_params() :: #{
    external_key_id := binary(),
    display_name => optional_string(),
    geo => optional_string(),
    provider_config => provider_config() | null | omit,
    betas => [binary()] | omit
}.

-type id_params() :: #{
    external_key_id := binary(),
    betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_params() :: #{
    limit => 1..100 | omit,
    page => binary() | null | omit,
    betas => [binary()] | omit
}.
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "Delete the resource with default client options.".
-spec delete(anthropic_client:client(), id_params()) -> result().
delete(Client, Params) ->
    delete(Client, Params, #{}).

-doc "Delete the resource with the given representation and optional beta flags.".
-spec delete(anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()) ->
    result().
delete(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_organization_external_keys:delete_resource(
                Client,
                maps:remove(betas, Params),
                Resolved,
                <<"Beta.Organization.ExternalKeyDeleteResponse">>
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
            anthropic_client_organization_external_keys:list_resource(
                Client,
                maps:remove(betas, Params),
                Resolved,
                <<"Beta.Organization.ExternalKeys.Page">>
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
            anthropic_client_organization_external_keys:retrieve_resource(
                Client, maps:remove(betas, Params), Resolved, <<"BetaExternalKey">>
            );
        {error, _} = Error ->
            Error
    end;
retrieve(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Validate the resource with default client options.".
-spec validate(anthropic_client:client(), id_params()) -> result().
validate(Client, Params) ->
    validate(Client, Params, #{}).

-doc "Validate the resource with the given representation and optional beta flags.".
-spec validate(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
validate(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_organization_external_keys:validate_resource(
                Client,
                maps:remove(betas, Params),
                Resolved,
                <<"Beta.Organization.ExternalKeyValidateResponse">>
            );
        {error, _} = Error ->
            Error
    end;
validate(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Create the beta resource with default request options.".
-spec create(anthropic_client:client(), create_params()) -> result().
create(Client, Params) ->
    create(Client, Params, #{}).

-doc "Create the resource using its beta request schema and the selected HTTP representation.".
-spec create(
    anthropic_client:client(), create_params(), anthropic_resource_request:batch_id_options()
) -> result().
create(Client, #{provider_config := _} = Params, Options) ->
    Target = #{
        template => <<"/v1/organizations/external_keys">>,
        method => post,
        body_descriptor => <<"Beta.Organization.ExternalKeyCreateParams">>,
        response_descriptor => <<"BetaExternalKey">>
    },
    Input = #{body => maps:without([betas], Params), betas => maps:get(betas, Params, omit)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
create(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Update the beta resource with default request options.".
-spec update(anthropic_client:client(), update_params()) -> result().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Update the resource using its beta request schema and the selected HTTP representation.".
-spec update(
    anthropic_client:client(), update_params(), anthropic_resource_request:batch_id_options()
) -> result().
update(Client, #{external_key_id := Id} = Params, Options) ->
    Target = #{
        template => <<"/v1/organizations/external_keys/{external_key_id}">>,
        method => post,
        body_descriptor => <<"Beta.Organization.ExternalKeyUpdateParams">>,
        response_descriptor => <<"BetaExternalKey">>
    },
    Input = #{
        bindings => #{external_key_id => Id},
        body => maps:without([betas, external_key_id], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
update(_, _, _) ->
    {error, {invalid_option, external_key_id}}.
