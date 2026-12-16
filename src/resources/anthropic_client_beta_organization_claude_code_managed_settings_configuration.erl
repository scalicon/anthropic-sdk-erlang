%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_organization_claude_code_managed_settings_configuration).

-moduledoc "Read and update the organization configuration for Claude Code managed settings.".

-export([retrieve/2, retrieve/3, update/2, update/3]).
-export_type([retrieve_params/0, update_params/0]).

-type retrieve_params() :: #{betas => [binary()] | omit}.
-type update_params() :: #{
    mode => #{type := binary()} | omit,
    rbac_group_order => [binary()] | omit,
    rbac_group_order_version => binary() | omit,
    betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result().

-doc "Retrieve the managed settings configuration with default client options.".
-spec retrieve(anthropic_client:client(), retrieve_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve the managed settings configuration and return the requested response representation.".
-spec retrieve(
    anthropic_client:client(), retrieve_params(), anthropic_resource_request:batch_id_options()
) -> result().
retrieve(Client, Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaClaudeCodeManagedSettingsConfiguration">>,
        template => <<"/v1/organizations/claude_code/managed_settings/configuration">>,
        method => get,
        required_beta => <<"ce-claude-code-managed-settings-2026-10-06">>
    },
    Input = #{betas => maps:get(betas, Params, omit)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
retrieve(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Update the default mode and RBAC group ordering with default client options.".
-spec update(anthropic_client:client(), update_params()) -> result().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Update the default mode and RBAC group ordering and return the requested response representation.".
-spec update(
    anthropic_client:client(), update_params(), anthropic_resource_request:batch_id_options()
) -> result().
update(Client, Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaClaudeCodeManagedSettingsConfiguration">>,
        template => <<"/v1/organizations/claude_code/managed_settings/configuration">>,
        method => post,
        body_descriptor => <<"ConfigurationUpdateParams">>,
        required_beta => <<"ce-claude-code-managed-settings-2026-10-06">>
    },
    Input = #{body => maps:without([betas], Params), betas => maps:get(betas, Params, omit)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
update(_, _, _) ->
    {error, {invalid_option, params}}.
