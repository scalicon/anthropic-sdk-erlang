%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_organization_claude_code_managed_settings_rbac_group_default).

-moduledoc "Manage default Claude Code settings applied to RBAC groups.".

-export([retrieve/2, retrieve/3, update/2, update/3]).
-export_type([retrieve_params/0, update_params/0]).

-type retrieve_params() :: #{betas => [binary()] | omit}.
-type update_params() :: #{
    settings := #{binary() => json:encode_value()} | null, betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result().

-doc "Read the default RBAC group settings with default client options.".
-spec retrieve(anthropic_client:client(), retrieve_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Read the default RBAC group settings and return the requested response representation.".
-spec retrieve(
    anthropic_client:client(), retrieve_params(), anthropic_resource_request:batch_id_options()
) -> result().
retrieve(Client, Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaClaudeCodeRBACGroupDefaultManagedSettings">>,
        template => <<"/v1/organizations/claude_code/managed_settings/rbac_group_default">>,
        method => get,
        required_beta => <<"ce-claude-code-managed-settings-2026-10-06">>
    },
    Input = #{betas => maps:get(betas, Params, omit)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
retrieve(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Update default settings or explicitly clear them with null with default client options.".
-spec update(anthropic_client:client(), update_params()) -> result().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Update default settings or explicitly clear them with null and return the requested response representation.".
-spec update(
    anthropic_client:client(), update_params(), anthropic_resource_request:batch_id_options()
) -> result().
update(Client, #{settings := _} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaClaudeCodeRBACGroupDefaultManagedSettings">>,
        template => <<"/v1/organizations/claude_code/managed_settings/rbac_group_default">>,
        method => post,
        body_descriptor => <<"RBACGroupDefaultUpdateParams">>,
        required_beta => <<"ce-claude-code-managed-settings-2026-10-06">>
    },
    Input = #{body => maps:without([betas], Params), betas => maps:get(betas, Params, omit)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
update(_, _, _) ->
    {error, {invalid_option, params}}.
