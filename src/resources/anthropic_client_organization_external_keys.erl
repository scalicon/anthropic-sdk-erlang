%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_organization_external_keys).

-export([delete_resource/4, list_resource/4, retrieve_resource/4, validate_resource/4]).

-moduledoc "Manage external key configurations registered with the organization.".

-export([
    create/2, create/3,
    delete/2, delete/3,
    list/2, list/3,
    retrieve/2, retrieve/3,
    update/2, update/3,
    validate/2, validate/3
]).
-export_type([create_params/0, id_params/0, list_params/0, update_params/0]).

-type optional_string() :: binary() | null | omit.
-type provider_config() ::
    #{type := binary(), kms_arn := binary(), region => optional_string()}
    | #{type := binary(), key_name := binary()}
    | #{
        type := binary(),
        key_name := binary(),
        tenant_id := binary(),
        vault_uri := binary(),
        client_id => optional_string()
    }.
-type id_params() :: #{external_key_id := binary()}.
-type create_params() :: #{
    provider_config := provider_config(),
    display_name => optional_string(),
    geo => binary() | omit,
    user_profile_id => optional_string()
}.
-type update_params() :: #{
    external_key_id := binary(),
    display_name => optional_string(),
    geo => optional_string(),
    provider_config => provider_config() | null | omit
}.
-type list_params() :: #{limit => 1..100 | omit, page => binary() | null | omit}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "Register an external key configuration with default client options.".
-spec create(anthropic_client:client(), create_params()) -> result().
create(Client, Params) ->
    create(Client, Params, #{}).

-doc "Register an external key configuration and return the requested response representation.".
-spec create(
    anthropic_client:client(), create_params(), anthropic_resource_request:batch_id_options()
) -> result().
create(Client, #{provider_config := _} = Params, Options) when is_map(Params) ->
    Target = #{
        template => <<"/v1/organizations/external_keys">>,
        method => post,
        body_descriptor => <<"Organization.ExternalKeyCreateParams">>,
        response_descriptor => <<"ExternalKey">>
    },
    Input = #{body => maps:without([betas], Params)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
create(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Delete an external key registration with default client options.".
-spec delete(anthropic_client:client(), id_params()) -> result().
delete(Client, Params) ->
    delete(Client, Params, #{}).

-doc "Delete an external key registration and return the requested response representation.".
-spec delete(anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()) ->
    result().
delete(Client, Params, Options) ->
    delete_resource(Client, Params, Options, <<"Organization.ExternalKeyDeleteResponse">>).

-doc "Dispatch External Keys delete with the caller's response model.".
-spec delete_resource(
    anthropic_client:client(),
    id_params(),
    anthropic_resource_request:batch_id_options(),
    anthropic_schema:descriptor_id()
) ->
    result().
delete_resource(Client, #{external_key_id := ExternalKeyId} = Params, Options, Descriptor) when
    is_map(Params)
->
    Target = #{
        response_descriptor => Descriptor,
        template => <<"/v1/organizations/external_keys/{external_key_id}">>,
        method => delete
    },
    Input = #{bindings => #{external_key_id => ExternalKeyId}},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
delete_resource(_, _, _, _) ->
    {error, {invalid_option, external_key_id}}.

-doc "List registered external key configurations with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List registered external key configurations and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, Params, Options) ->
    list_resource(Client, Params, Options, <<"Organization.ExternalKeys.Page">>).

-doc "Dispatch External Keys list with the caller's response model.".
-spec list_resource(
    anthropic_client:client(),
    list_params(),
    anthropic_resource_request:batch_list_options(),
    anthropic_schema:descriptor_id()
) -> list_result().
list_resource(Client, Params, Options, Descriptor) when is_map(Params) ->
    Target = #{
        response_descriptor => Descriptor,
        template => <<"/v1/organizations/external_keys">>,
        method => get,
        query_descriptor => <<"Organization.ExternalKeyListParams">>,
        page => page_cursor
    },
    Input = #{query_params => maps:with([limit, page], Params)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list_resource(_, _, _, _) ->
    {error, {invalid_option, params}}.

-doc "Retrieve an external key registration with default client options.".
-spec retrieve(anthropic_client:client(), id_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve an external key registration and return the requested response representation.".
-spec retrieve(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
retrieve(Client, Params, Options) ->
    retrieve_resource(Client, Params, Options, <<"ExternalKey">>).

-doc "Dispatch External Keys retrieve with the caller's response model.".
-spec retrieve_resource(
    anthropic_client:client(),
    id_params(),
    anthropic_resource_request:batch_id_options(),
    anthropic_schema:descriptor_id()
) -> result().
retrieve_resource(Client, #{external_key_id := ExternalKeyId} = Params, Options, Descriptor) when
    is_map(Params)
->
    Target = #{
        response_descriptor => Descriptor,
        template => <<"/v1/organizations/external_keys/{external_key_id}">>,
        method => get
    },
    Input = #{bindings => #{external_key_id => ExternalKeyId}},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
retrieve_resource(_, _, _, _) ->
    {error, {invalid_option, external_key_id}}.

-doc "Update the supplied external key settings with default client options.".
-spec update(anthropic_client:client(), update_params()) -> result().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Update the supplied external key settings and return the requested response representation.".
-spec update(
    anthropic_client:client(), update_params(), anthropic_resource_request:batch_id_options()
) -> result().
update(Client, #{external_key_id := ExternalKeyId} = Params, Options) when is_map(Params) ->
    Target = #{
        template => <<"/v1/organizations/external_keys/{external_key_id}">>,
        method => post,
        body_descriptor => <<"Organization.ExternalKeyUpdateParams">>,
        response_descriptor => <<"ExternalKey">>
    },
    Input = #{
        bindings => #{external_key_id => ExternalKeyId},
        body => maps:without([external_key_id, betas], Params)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
update(_, _, _) ->
    {error, {invalid_option, external_key_id}}.

-doc "Request validation of an external key configuration with default client options.".
-spec validate(anthropic_client:client(), id_params()) -> result().
validate(Client, Params) ->
    validate(Client, Params, #{}).

-doc "Request validation of an external key configuration and return the requested response representation.".
-spec validate(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
validate(Client, Params, Options) ->
    validate_resource(Client, Params, Options, <<"Organization.ExternalKeyValidateResponse">>).

-doc "Dispatch External Keys validate with the caller's response model.".
-spec validate_resource(
    anthropic_client:client(),
    id_params(),
    anthropic_resource_request:batch_id_options(),
    anthropic_schema:descriptor_id()
) -> result().
validate_resource(Client, #{external_key_id := ExternalKeyId} = Params, Options, Descriptor) when
    is_map(Params)
->
    Target = #{
        response_descriptor => Descriptor,
        template => <<"/v1/organizations/external_keys/{external_key_id}/validate">>,
        method => post
    },
    Input = #{bindings => #{external_key_id => ExternalKeyId}},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
validate_resource(_, _, _, _) ->
    {error, {invalid_option, external_key_id}}.
