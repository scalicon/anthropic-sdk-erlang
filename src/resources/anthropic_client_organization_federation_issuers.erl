%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_organization_federation_issuers).

-export([
    archive_resource/4, create_resource/4, list_resource/4, retrieve_resource/4, update_resource/4
]).

-moduledoc "Configure the organization's federated token issuers.".

-export([
    archive/2, archive/3,
    create/2, create/3,
    list/2, list/3,
    retrieve/2, retrieve/3,
    update/2, update/3
]).
-export_type([id_params/0, create_params/0, list_params/0, update_params/0]).

-type jwks() ::
    #{
        type := binary(),
        discovery_base => binary() | null | omit,
        ca_cert_pem => binary() | null | omit
    }
    | #{type := binary(), url := binary(), ca_cert_pem => binary() | null | omit}
    | #{type := binary(), keys := [#{binary() => json:encode_value()}, ...]}.
-type id_params() :: #{federation_issuer_id := binary()}.
-type create_params() :: #{
    issuer_url := binary(),
    name := binary(),
    check_jti => boolean() | null | omit,
    jwks => jwks() | omit,
    max_jwt_lifetime_seconds => pos_integer() | null | omit
}.
-type update_params() :: #{
    federation_issuer_id := binary(),
    check_jti => boolean() | null | omit,
    issuer_url => binary() | null | omit,
    jwks => jwks() | null | omit,
    jwks_polling_disabled => boolean() | null | omit,
    max_jwt_lifetime_seconds => pos_integer() | null | omit,
    name => binary() | null | omit
}.
-type list_params() :: #{
    include_archived => boolean() | omit, limit => 1..100 | omit, page => binary() | null | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "Archive a federated issuer with default client options.".
-spec archive(anthropic_client:client(), id_params()) -> result().
archive(Client, Params) ->
    archive(Client, Params, #{}).

-doc "Archive a federated issuer and return the requested response representation.".
-spec archive(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
archive(Client, Params, Options) ->
    archive_resource(Client, Params, Options, <<"FederationIssuer">>).

-doc "Dispatch the Federation archive request with the caller's response model.".
-spec archive_resource(
    anthropic_client:client(),
    id_params(),
    anthropic_resource_request:batch_id_options(),
    anthropic_schema:descriptor_id()
) -> result().
archive_resource(
    Client, #{federation_issuer_id := FederationIssuerId} = Params, Options, Descriptor
) when
    is_map(Params)
->
    Target = #{
        response_descriptor => Descriptor,
        template => <<"/v1/organizations/federation_issuers/{federation_issuer_id}/archive">>,
        method => post
    },
    Input = #{bindings => #{federation_issuer_id => FederationIssuerId}},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
archive_resource(_, _, _, _) ->
    {error, {invalid_option, federation_issuer_id}}.

-doc "Create an issuer with explicit verification settings with default client options.".
-spec create(anthropic_client:client(), create_params()) -> result().
create(Client, Params) ->
    create(Client, Params, #{}).

-doc "Create an issuer with explicit verification settings and return the requested response representation.".
-spec create(
    anthropic_client:client(), create_params(), anthropic_resource_request:batch_id_options()
) -> result().
create(Client, Params, Options) ->
    create_resource(Client, Params, Options, <<"FederationIssuer">>).

-doc "Dispatch the Federation create request with the caller's response model.".
-spec create_resource(
    anthropic_client:client(),
    create_params(),
    anthropic_resource_request:batch_id_options(),
    anthropic_schema:descriptor_id()
) -> result().
create_resource(Client, #{issuer_url := _, name := _} = Params, Options, Descriptor) when
    is_map(Params)
->
    Target = #{
        response_descriptor => Descriptor,
        template => <<"/v1/organizations/federation_issuers">>,
        method => post,
        body_descriptor => <<"Organization.Federation.IssuerCreateParams">>
    },
    Input = #{body => maps:without([betas], Params)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
create_resource(_, _, _, _) ->
    {error, {invalid_option, params}}.

-doc "List the registered federation issuers with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List the registered federation issuers and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, Params, Options) ->
    list_resource(Client, Params, Options, <<"Organization.Federation.Issuers.Page">>).

-doc "Dispatch the Federation list request with the caller's response model.".
-spec list_resource(
    anthropic_client:client(),
    list_params(),
    anthropic_resource_request:batch_list_options(),
    anthropic_schema:descriptor_id()
) -> list_result().
list_resource(Client, Params, Options, Descriptor) when is_map(Params) ->
    Target = #{
        response_descriptor => Descriptor,
        template => <<"/v1/organizations/federation_issuers">>,
        method => get,
        query_descriptor => <<"Organization.Federation.IssuerListParams">>,
        page => page_cursor
    },
    Input = #{query_params => maps:with([include_archived, limit, page], Params)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list_resource(_, _, _, _) ->
    {error, {invalid_option, params}}.

-doc "Retrieve one federation issuer with default client options.".
-spec retrieve(anthropic_client:client(), id_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve one federation issuer and return the requested response representation.".
-spec retrieve(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
retrieve(Client, Params, Options) ->
    retrieve_resource(Client, Params, Options, <<"FederationIssuer">>).

-doc "Dispatch the Federation retrieve request with the caller's response model.".
-spec retrieve_resource(
    anthropic_client:client(),
    id_params(),
    anthropic_resource_request:batch_id_options(),
    anthropic_schema:descriptor_id()
) -> result().
retrieve_resource(
    Client, #{federation_issuer_id := FederationIssuerId} = Params, Options, Descriptor
) when
    is_map(Params)
->
    Target = #{
        response_descriptor => Descriptor,
        template => <<"/v1/organizations/federation_issuers/{federation_issuer_id}">>,
        method => get
    },
    Input = #{bindings => #{federation_issuer_id => FederationIssuerId}},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
retrieve_resource(_, _, _, _) ->
    {error, {invalid_option, federation_issuer_id}}.

-doc "Update a federation issuer's configuration with default client options.".
-spec update(anthropic_client:client(), update_params()) -> result().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Update a federation issuer's configuration and return the requested response representation.".
-spec update(
    anthropic_client:client(), update_params(), anthropic_resource_request:batch_id_options()
) -> result().
update(Client, Params, Options) ->
    update_resource(Client, Params, Options, <<"FederationIssuer">>).

-doc "Dispatch the Federation update request with the caller's response model.".
-spec update_resource(
    anthropic_client:client(),
    update_params(),
    anthropic_resource_request:batch_id_options(),
    anthropic_schema:descriptor_id()
) -> result().
update_resource(
    Client, #{federation_issuer_id := FederationIssuerId} = Params, Options, Descriptor
) when
    is_map(Params)
->
    Target = #{
        response_descriptor => Descriptor,
        template => <<"/v1/organizations/federation_issuers/{federation_issuer_id}">>,
        method => post,
        body_descriptor => <<"Organization.Federation.IssuerUpdateParams">>
    },
    Input = #{
        bindings => #{federation_issuer_id => FederationIssuerId},
        body => maps:without([federation_issuer_id, betas], Params)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
update_resource(_, _, _, _) ->
    {error, {invalid_option, federation_issuer_id}}.
