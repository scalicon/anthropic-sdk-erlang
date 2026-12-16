%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_organization_plugins_shares).

-moduledoc "List the share records for an organization plugin.".

-export([list/2, list/3]).
-export_type([list_params/0]).

-type list_params() :: #{
    plugin_id := binary(),
    limit => 1..1000 | omit,
    page => binary() | null | omit,
    organization_id => binary() | null | omit,
    target_type => binary() | null | omit,
    betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "List plugin share records using the supplied target filters with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List plugin share records using the supplied target filters and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, #{plugin_id := PluginId} = Params, Options) when is_map(Params) ->
    Target = #{
        template => <<"/v1/organizations/plugins/{plugin_id}/shares">>,
        method => get,
        query_descriptor => <<"ShareListParams">>,
        response_descriptor => <<"Beta.Organization.Plugins.Shares.Page">>,
        required_beta => <<"ce-plugins-2026-09-01">>,
        page => page_cursor
    },
    Input = #{
        bindings => #{plugin_id => PluginId},
        query_params => maps:with([limit, page, organization_id, target_type], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list(_, _, _) ->
    {error, {invalid_option, plugin_id}}.
