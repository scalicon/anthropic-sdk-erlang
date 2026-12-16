%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_organization_service_accounts).

-export([
    archive_resource/4, create_resource/4, list_resource/4, retrieve_resource/4, update_resource/4
]).

-moduledoc "Manage service accounts in an organization.".

-export([
    archive/2, archive/3,
    create/2, create/3,
    list/2, list/3,
    retrieve/2, retrieve/3,
    update/2, update/3
]).
-export_type([id_params/0, create_params/0, list_params/0, update_params/0]).

-type id_params() :: #{service_account_id := binary()}.
-type create_params() :: #{
    name := binary(), description => binary() | null | omit, organization_role => binary() | omit
}.
-type update_params() :: #{
    service_account_id := binary(),
    description => binary() | null | omit,
    organization_role => binary() | null | omit
}.
-type list_params() :: #{
    include_archived => boolean() | omit, limit => 1..100 | omit, page => binary() | null | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "Archive a service account with default client options.".
-spec archive(anthropic_client:client(), id_params()) -> result().
archive(Client, Params) ->
    archive(Client, Params, #{}).

-doc "Archive a service account and return the requested response representation.".
-spec archive(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
archive(Client, Params, Options) ->
    archive_resource(Client, Params, Options, <<"ServiceAccount">>).

-doc "Dispatch archive with the response model of the caller's namespace.".
-spec archive_resource(
    anthropic_client:client(),
    id_params(),
    anthropic_resource_request:batch_id_options(),
    anthropic_schema:descriptor_id()
) -> result().
archive_resource(
    Client, #{service_account_id := ServiceAccountId} = Params, Options, Descriptor
) when is_map(Params) ->
    Target = #{
        response_descriptor => Descriptor,
        template => <<"/v1/organizations/service_accounts/{service_account_id}/archive">>,
        method => post
    },
    Input = #{bindings => #{service_account_id => ServiceAccountId}},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
archive_resource(_, _, _, _) ->
    {error, {invalid_option, service_account_id}}.

-doc "Create a named service account with default client options.".
-spec create(anthropic_client:client(), create_params()) -> result().
create(Client, Params) ->
    create(Client, Params, #{}).

-doc "Create a named service account and return the requested response representation.".
-spec create(
    anthropic_client:client(), create_params(), anthropic_resource_request:batch_id_options()
) -> result().
create(Client, Params, Options) ->
    create_resource(Client, Params, Options, <<"ServiceAccount">>).

-doc "Dispatch create with the response model of the caller's namespace.".
-spec create_resource(
    anthropic_client:client(),
    create_params(),
    anthropic_resource_request:batch_id_options(),
    anthropic_schema:descriptor_id()
) -> result().
create_resource(Client, #{name := _} = Params, Options, Descriptor) when is_map(Params) ->
    Target = #{
        response_descriptor => Descriptor,
        template => <<"/v1/organizations/service_accounts">>,
        method => post,
        body_descriptor => <<"Organization.ServiceAccountCreateParams">>
    },
    Input = #{body => maps:without([betas], Params)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
create_resource(_, _, _, _) ->
    {error, {invalid_option, params}}.

-doc "List service accounts with optional archived entries with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List service accounts with optional archived entries and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, Params, Options) ->
    list_resource(Client, Params, Options, <<"Organization.ServiceAccounts.Page">>).

-doc "Dispatch list with the response model of the caller's namespace.".
-spec list_resource(
    anthropic_client:client(),
    list_params(),
    anthropic_resource_request:batch_list_options(),
    anthropic_schema:descriptor_id()
) -> list_result().
list_resource(Client, Params, Options, Descriptor) when is_map(Params) ->
    Target = #{
        response_descriptor => Descriptor,
        template => <<"/v1/organizations/service_accounts">>,
        method => get,
        query_descriptor => <<"Organization.ServiceAccountListParams">>,
        page => page_cursor
    },
    Input = #{query_params => maps:with([include_archived, limit, page], Params)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list_resource(_, _, _, _) ->
    {error, {invalid_option, params}}.

-doc "Retrieve one service account with default client options.".
-spec retrieve(anthropic_client:client(), id_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve one service account and return the requested response representation.".
-spec retrieve(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
retrieve(Client, Params, Options) ->
    retrieve_resource(Client, Params, Options, <<"ServiceAccount">>).

-doc "Dispatch retrieve with the response model of the caller's namespace.".
-spec retrieve_resource(
    anthropic_client:client(),
    id_params(),
    anthropic_resource_request:batch_id_options(),
    anthropic_schema:descriptor_id()
) -> result().
retrieve_resource(
    Client, #{service_account_id := ServiceAccountId} = Params, Options, Descriptor
) when is_map(Params) ->
    Target = #{
        response_descriptor => Descriptor,
        template => <<"/v1/organizations/service_accounts/{service_account_id}">>,
        method => get
    },
    Input = #{bindings => #{service_account_id => ServiceAccountId}},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
retrieve_resource(_, _, _, _) ->
    {error, {invalid_option, service_account_id}}.

-doc "Update a service account description or role with default client options.".
-spec update(anthropic_client:client(), update_params()) -> result().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Update a service account description or role and return the requested response representation.".
-spec update(
    anthropic_client:client(), update_params(), anthropic_resource_request:batch_id_options()
) -> result().
update(Client, Params, Options) ->
    update_resource(Client, Params, Options, <<"ServiceAccount">>).

-doc "Dispatch update with the response model of the caller's namespace.".
-spec update_resource(
    anthropic_client:client(),
    update_params(),
    anthropic_resource_request:batch_id_options(),
    anthropic_schema:descriptor_id()
) -> result().
update_resource(
    Client, #{service_account_id := ServiceAccountId} = Params, Options, Descriptor
) when is_map(Params) ->
    Target = #{
        response_descriptor => Descriptor,
        template => <<"/v1/organizations/service_accounts/{service_account_id}">>,
        method => post,
        body_descriptor => <<"Organization.ServiceAccountUpdateParams">>
    },
    Input = #{
        bindings => #{service_account_id => ServiceAccountId},
        body => maps:without([service_account_id, betas], Params)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
update_resource(_, _, _, _) ->
    {error, {invalid_option, service_account_id}}.
