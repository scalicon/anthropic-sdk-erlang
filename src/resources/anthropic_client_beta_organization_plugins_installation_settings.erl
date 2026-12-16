%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_organization_plugins_installation_settings).

-moduledoc "Manage installation preferences for one plugin.".

-export([list/2, list/3, remove/2, remove/3, set/2, set/3]).
-export_type([list_params/0, remove_params/0, set_params/0]).

-type list_params() :: #{
    plugin_id := binary(),
    limit => 1..1000 | omit,
    page => binary() | null | omit,
    organization_id => binary() | null | omit,
    target_type => binary() | null | omit,
    betas => [binary()] | omit
}.
-type remove_params() :: #{plugin_id := binary(), target := binary(), betas => [binary()] | omit}.
-type set_params() :: #{
    plugin_id := binary(),
    target := binary(),
    installation_preference := binary(),
    betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "List the installation preferences for a plugin with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List the installation preferences for a plugin and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, #{plugin_id := PluginId} = Params, Options) when is_map(Params) ->
    Target = #{
        template => <<"/v1/organizations/plugins/{plugin_id}/installation_settings">>,
        method => get,
        query_descriptor => <<"InstallationSettingListParams">>,
        response_descriptor => <<"Beta.Organization.Plugins.InstallationSettings.Page">>,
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

-doc "Remove the installation preference for a target with default client options.".
-spec remove(anthropic_client:client(), remove_params()) -> result().
remove(Client, Params) ->
    remove(Client, Params, #{}).

-doc "Remove the installation preference for a target and return the requested response representation.".
-spec remove(
    anthropic_client:client(), remove_params(), anthropic_resource_request:batch_id_options()
) -> result().
remove(Client, #{plugin_id := PluginId, target := SettingTarget} = Params, Options) ->
    Target = #{
        template => <<"/v1/organizations/plugins/{plugin_id}/installation_settings/{target}">>,
        method => delete,
        response_descriptor => <<"BetaDeletedPluginInstallationSetting">>,
        required_beta => <<"ce-plugins-2026-09-01">>
    },
    Input = #{
        bindings => #{plugin_id => PluginId, target => SettingTarget},
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
remove(_, _, _) ->
    {error, {invalid_option, target}}.

-doc "Set the installation preference for a target with default client options.".
-spec set(anthropic_client:client(), set_params()) -> result().
set(Client, Params) ->
    set(Client, Params, #{}).

-doc "Set the installation preference for a target and return the requested response representation.".
-spec set(anthropic_client:client(), set_params(), anthropic_resource_request:batch_id_options()) ->
    result().
set(
    Client,
    #{plugin_id := PluginId, target := SettingTarget, installation_preference := _} = Params,
    Options
) ->
    Target = #{
        template => <<"/v1/organizations/plugins/{plugin_id}/installation_settings/{target}">>,
        method => post,
        body_descriptor => <<"InstallationSettingSetParams">>,
        response_descriptor => <<"BetaPluginInstallationSetting">>,
        required_beta => <<"ce-plugins-2026-09-01">>
    },
    Input = #{
        bindings => #{plugin_id => PluginId, target => SettingTarget},
        body => maps:without([plugin_id, target, betas], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
set(_, _, _) ->
    {error, {invalid_option, target}}.
