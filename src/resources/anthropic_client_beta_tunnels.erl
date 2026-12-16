%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_tunnels).

-moduledoc "Manage beta tunnel configurations and their issued tokens.".

-export([
    archive/2, archive/3,
    create/2, create/3,
    list/2, list/3,
    retrieve/2, retrieve/3,
    reveal_token/2, reveal_token/3,
    rotate_token/2, rotate_token/3
]).
-export_type([id_params/0, create_params/0, list_params/0, rotate_params/0]).

-type id_params() :: #{tunnel_id := binary(), betas => [binary()] | omit}.
-type create_params() :: #{display_name => binary() | null | omit, betas => [binary()] | omit}.
-type rotate_params() :: #{
    tunnel_id := binary(), reason => binary() | null | omit, betas => [binary()] | omit
}.
-type list_params() :: #{
    include_archived => boolean() | omit,
    limit => -2147483648..2147483647 | omit,
    page => binary() | omit,
    betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "Archive an existing tunnel with default client options.".
-spec archive(anthropic_client:client(), id_params()) -> result().
archive(Client, Params) ->
    archive(Client, Params, #{}).

-doc "Archive an existing tunnel and return the requested response representation.".
-spec archive(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
archive(Client, #{tunnel_id := TunnelId} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaTunnel">>,
        required_beta => <<"mcp-tunnels-2026-06-22">>,
        template => <<"/v1/tunnels/{tunnel_id}/archive">>,
        method => post
    },
    Input = #{bindings => #{tunnel_id => TunnelId}, betas => maps:get(betas, Params, omit)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
archive(_, _, _) ->
    {error, {invalid_option, tunnel_id}}.

-doc "Create a tunnel with optional display name with default client options.".
-spec create(anthropic_client:client(), create_params()) -> result().
create(Client, Params) ->
    create(Client, Params, #{}).

-doc "Create a tunnel with optional display name and return the requested response representation.".
-spec create(
    anthropic_client:client(), create_params(), anthropic_resource_request:batch_id_options()
) -> result().
create(Client, Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaTunnel">>,
        required_beta => <<"mcp-tunnels-2026-06-22">>,
        template => <<"/v1/tunnels">>,
        method => post,
        body_descriptor => <<"TunnelCreateParams">>
    },
    Input = #{body => maps:without([betas], Params), betas => maps:get(betas, Params, omit)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
create(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "List tunnels with an optional archived filter with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List tunnels with an optional archived filter and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"Beta.Tunnels.Page">>,
        required_beta => <<"mcp-tunnels-2026-06-22">>,
        template => <<"/v1/tunnels">>,
        method => get,
        query_descriptor => <<"TunnelListParams">>,
        page => page_cursor
    },
    Input = #{
        query_params => maps:with([include_archived, limit, page], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Retrieve an existing tunnel configuration with default client options.".
-spec retrieve(anthropic_client:client(), id_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve an existing tunnel configuration and return the requested response representation.".
-spec retrieve(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
retrieve(Client, #{tunnel_id := TunnelId} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaTunnel">>,
        required_beta => <<"mcp-tunnels-2026-06-22">>,
        template => <<"/v1/tunnels/{tunnel_id}">>,
        method => get
    },
    Input = #{bindings => #{tunnel_id => TunnelId}, betas => maps:get(betas, Params, omit)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
retrieve(_, _, _) ->
    {error, {invalid_option, tunnel_id}}.

-doc "Request the current tunnel token from the service with default client options.".
-spec reveal_token(anthropic_client:client(), id_params()) -> result().
reveal_token(Client, Params) ->
    reveal_token(Client, Params, #{}).

-doc "Request the current tunnel token from the service and return the requested response representation.".
-spec reveal_token(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
reveal_token(Client, #{tunnel_id := TunnelId} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaTunnelToken">>,
        required_beta => <<"mcp-tunnels-2026-06-22">>,
        template => <<"/v1/tunnels/{tunnel_id}/reveal_token">>,
        method => post
    },
    Input = #{bindings => #{tunnel_id => TunnelId}, betas => maps:get(betas, Params, omit)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
reveal_token(_, _, _) ->
    {error, {invalid_option, tunnel_id}}.

-doc "Request a replacement tunnel token with an optional reason with default client options.".
-spec rotate_token(anthropic_client:client(), rotate_params()) -> result().
rotate_token(Client, Params) ->
    rotate_token(Client, Params, #{}).

-doc "Request a replacement tunnel token with an optional reason and return the requested response representation.".
-spec rotate_token(
    anthropic_client:client(), rotate_params(), anthropic_resource_request:batch_id_options()
) -> result().
rotate_token(Client, #{tunnel_id := TunnelId} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaTunnelToken">>,
        required_beta => <<"mcp-tunnels-2026-06-22">>,
        template => <<"/v1/tunnels/{tunnel_id}/rotate_token">>,
        method => post,
        body_descriptor => <<"TunnelRotateTokenParams">>
    },
    Input = #{
        bindings => #{tunnel_id => TunnelId},
        body => maps:without([tunnel_id, betas], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
rotate_token(_, _, _) ->
    {error, {invalid_option, tunnel_id}}.
