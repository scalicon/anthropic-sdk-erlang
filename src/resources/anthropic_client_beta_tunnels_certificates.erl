%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_tunnels_certificates).

-moduledoc "Manage CA certificate records for a beta tunnel.".

-export([archive/2, archive/3, create/2, create/3, list/2, list/3, retrieve/2, retrieve/3]).
-export_type([id_params/0, create_params/0, list_params/0]).

-type id_params() :: #{
    tunnel_id := binary(), certificate_id := binary(), betas => [binary()] | omit
}.
-type create_params() :: #{
    tunnel_id := binary(), ca_certificate_pem := binary(), betas => [binary()] | omit
}.
-type list_params() :: #{
    tunnel_id := binary(),
    include_archived => boolean() | omit,
    limit => -2147483648..2147483647 | omit,
    page => binary() | omit,
    betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "Archive a CA certificate record with default client options.".
-spec archive(anthropic_client:client(), id_params()) -> result().
archive(Client, Params) ->
    archive(Client, Params, #{}).

-doc "Archive a CA certificate record and return the requested response representation.".
-spec archive(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
archive(Client, #{tunnel_id := TunnelId, certificate_id := CertificateId} = Params, Options) when
    is_map(Params)
->
    Target = #{
        response_descriptor => <<"BetaTunnelCertificate">>,
        required_beta => <<"mcp-tunnels-2026-06-22">>,
        template => <<"/v1/tunnels/{tunnel_id}/certificates/{certificate_id}/archive">>,
        method => post
    },
    Input = #{
        bindings => #{tunnel_id => TunnelId, certificate_id => CertificateId},
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
archive(_, _, _) ->
    {error, {invalid_option, certificate_id}}.

-doc "Register a supplied CA certificate PEM with default client options.".
-spec create(anthropic_client:client(), create_params()) -> result().
create(Client, Params) ->
    create(Client, Params, #{}).

-doc "Register a supplied CA certificate PEM and return the requested response representation.".
-spec create(
    anthropic_client:client(), create_params(), anthropic_resource_request:batch_id_options()
) -> result().
create(Client, #{tunnel_id := TunnelId, ca_certificate_pem := _} = Params, Options) when
    is_map(Params)
->
    Target = #{
        response_descriptor => <<"BetaTunnelCertificate">>,
        required_beta => <<"mcp-tunnels-2026-06-22">>,
        template => <<"/v1/tunnels/{tunnel_id}/certificates">>,
        method => post,
        body_descriptor => <<"CertificateCreateParams">>
    },
    Input = #{
        bindings => #{tunnel_id => TunnelId},
        body => maps:without([tunnel_id, betas], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
create(_, _, _) ->
    {error, {invalid_option, tunnel_id}}.

-doc "List CA certificate records with cursor pagination with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List CA certificate records with cursor pagination and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, #{tunnel_id := TunnelId} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"Beta.Tunnels.Certificates.Page">>,
        required_beta => <<"mcp-tunnels-2026-06-22">>,
        template => <<"/v1/tunnels/{tunnel_id}/certificates">>,
        method => get,
        query_descriptor => <<"CertificateListParams">>,
        page => page_cursor
    },
    Input = #{
        bindings => #{tunnel_id => TunnelId},
        query_params => maps:with([include_archived, limit, page], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list(_, _, _) ->
    {error, {invalid_option, tunnel_id}}.

-doc "Retrieve one CA certificate record with default client options.".
-spec retrieve(anthropic_client:client(), id_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve one CA certificate record and return the requested response representation.".
-spec retrieve(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
retrieve(Client, #{tunnel_id := TunnelId, certificate_id := CertificateId} = Params, Options) when
    is_map(Params)
->
    Target = #{
        response_descriptor => <<"BetaTunnelCertificate">>,
        required_beta => <<"mcp-tunnels-2026-06-22">>,
        template => <<"/v1/tunnels/{tunnel_id}/certificates/{certificate_id}">>,
        method => get
    },
    Input = #{
        bindings => #{tunnel_id => TunnelId, certificate_id => CertificateId},
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
retrieve(_, _, _) ->
    {error, {invalid_option, certificate_id}}.
