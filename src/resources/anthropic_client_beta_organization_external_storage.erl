%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_organization_external_storage).

-moduledoc "Manage external storage registrations for an organization.".

-export([
    activate/2, activate/3,
    create/2, create/3,
    delete/2, delete/3,
    list/2, list/3,
    retrieve/2, retrieve/3,
    update/2, update/3
]).
-export_type([id_params/0, create_params/0, list_params/0, update_params/0]).

-type provider_config() ::
    #{type := binary(), account_id := binary(), bucket_name := binary(), region := binary()}
    | #{type := binary(), bucket_name := binary(), project_number := binary(), region := binary()}.
-type id_params() :: #{external_storage_id := binary(), betas => [binary()] | omit}.
-type create_params() :: #{
    provider_config := provider_config(),
    display_name => binary() | null | omit,
    user_profile_id => binary() | null | omit,
    betas => [binary()] | omit
}.
-type update_params() :: #{
    external_storage_id := binary(),
    display_name => binary() | null | omit,
    betas => [binary()] | omit
}.
-type list_params() :: #{
    limit => 1..1000 | omit,
    page => binary() | null | omit,
    user_profile_ids => [binary()] | null | omit,
    betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "Activate a registered external storage destination with default client options.".
-spec activate(anthropic_client:client(), id_params()) -> result().
activate(Client, Params) ->
    activate(Client, Params, #{}).

-doc "Activate a registered external storage destination and return the requested response representation.".
-spec activate(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
activate(Client, #{external_storage_id := ExternalStorageId} = Params, Options) when
    is_map(Params)
->
    Target = #{
        response_descriptor => <<"BetaExternalStorage">>,
        template => <<"/v1/organizations/external_storage/{external_storage_id}/activate">>,
        method => post,
        required_beta => <<"efs-2026-10-01">>
    },
    Input = #{
        bindings => #{external_storage_id => ExternalStorageId},
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
activate(_, _, _) ->
    {error, {invalid_option, external_storage_id}}.

-doc "Register the supplied external storage configuration with default client options.".
-spec create(anthropic_client:client(), create_params()) -> result().
create(Client, Params) ->
    create(Client, Params, #{}).

-doc "Register the supplied external storage configuration and return the requested response representation.".
-spec create(
    anthropic_client:client(), create_params(), anthropic_resource_request:batch_id_options()
) -> result().
create(Client, #{provider_config := _} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaExternalStorage">>,
        template => <<"/v1/organizations/external_storage">>,
        method => post,
        body_descriptor => <<"ExternalStorageCreateParams">>,
        required_beta => <<"efs-2026-10-01">>
    },
    Input = #{body => maps:without([betas], Params), betas => maps:get(betas, Params, omit)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
create(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Delete a registered external storage destination with default client options.".
-spec delete(anthropic_client:client(), id_params()) -> result().
delete(Client, Params) ->
    delete(Client, Params, #{}).

-doc "Delete a registered external storage destination and return the requested response representation.".
-spec delete(anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()) ->
    result().
delete(Client, #{external_storage_id := ExternalStorageId} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaDeletedExternalStorage">>,
        template => <<"/v1/organizations/external_storage/{external_storage_id}">>,
        method => delete,
        required_beta => <<"efs-2026-10-01">>
    },
    Input = #{
        bindings => #{external_storage_id => ExternalStorageId},
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
delete(_, _, _) ->
    {error, {invalid_option, external_storage_id}}.

-doc "List the registered external storage destinations with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List the registered external storage destinations and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"Beta.Organization.ExternalStorage.Page">>,
        template => <<"/v1/organizations/external_storage">>,
        method => get,
        query_descriptor => <<"ExternalStorageListParams">>,
        required_beta => <<"efs-2026-10-01">>,
        page => page_cursor
    },
    Input = #{
        query_params => maps:with([limit, page, user_profile_ids], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Retrieve an external storage destination with default client options.".
-spec retrieve(anthropic_client:client(), id_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve an external storage destination and return the requested response representation.".
-spec retrieve(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
retrieve(Client, #{external_storage_id := ExternalStorageId} = Params, Options) when
    is_map(Params)
->
    Target = #{
        response_descriptor => <<"BetaExternalStorage">>,
        template => <<"/v1/organizations/external_storage/{external_storage_id}">>,
        method => get,
        required_beta => <<"efs-2026-10-01">>
    },
    Input = #{
        bindings => #{external_storage_id => ExternalStorageId},
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
retrieve(_, _, _) ->
    {error, {invalid_option, external_storage_id}}.

-doc "Update the display name of a storage registration with default client options.".
-spec update(anthropic_client:client(), update_params()) -> result().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Update the display name of a storage registration and return the requested response representation.".
-spec update(
    anthropic_client:client(), update_params(), anthropic_resource_request:batch_id_options()
) -> result().
update(Client, #{external_storage_id := ExternalStorageId} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaExternalStorage">>,
        template => <<"/v1/organizations/external_storage/{external_storage_id}">>,
        method => post,
        body_descriptor => <<"ExternalStorageUpdateParams">>,
        required_beta => <<"efs-2026-10-01">>
    },
    Input = #{
        bindings => #{external_storage_id => ExternalStorageId},
        body => maps:without([external_storage_id, betas], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
update(_, _, _) ->
    {error, {invalid_option, external_storage_id}}.
