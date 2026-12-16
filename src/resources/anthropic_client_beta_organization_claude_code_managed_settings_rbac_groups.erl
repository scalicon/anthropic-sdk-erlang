%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_organization_claude_code_managed_settings_rbac_groups).

-moduledoc "Manage Claude Code settings for individual RBAC groups.".

-export([delete/2, delete/3, list/2, list/3, retrieve/2, retrieve/3, set/2, set/3]).
-export_type([id_params/0, list_params/0, set_params/0]).

-type id_params() :: #{rbac_group_id := binary(), betas => [binary()] | omit}.
-type list_params() :: #{
    limit => 1..100 | omit, page => binary() | null | omit, betas => [binary()] | omit
}.
-type set_params() :: #{
    rbac_group_id := binary(),
    settings := #{binary() => json:encode_value()},
    betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "Delete the managed settings for a group with default client options.".
-spec delete(anthropic_client:client(), id_params()) -> result().
delete(Client, Params) ->
    delete(Client, Params, #{}).

-doc "Delete the managed settings for a group and return the requested response representation.".
-spec delete(anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()) ->
    result().
delete(Client, #{rbac_group_id := RbacGroupId} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaDeletedClaudeCodeRBACGroupManagedSettings">>,
        template =>
            <<"/v1/organizations/claude_code/managed_settings/rbac_groups/{rbac_group_id}">>,
        method => delete,
        required_beta => <<"ce-claude-code-managed-settings-2026-10-06">>
    },
    Input = #{bindings => #{rbac_group_id => RbacGroupId}, betas => maps:get(betas, Params, omit)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
delete(_, _, _) ->
    {error, {invalid_option, rbac_group_id}}.

-doc "List RBAC groups that have managed settings with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List RBAC groups that have managed settings and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"Beta.Organization.ClaudeCode.ManagedSettings.RBACGroups.Page">>,
        template => <<"/v1/organizations/claude_code/managed_settings/rbac_groups">>,
        method => get,
        query_descriptor => <<"Beta.Organization.ClaudeCode.ManagedSettings.RBACGroupListParams">>,
        required_beta => <<"ce-claude-code-managed-settings-2026-10-06">>,
        page => page_cursor
    },
    Input = #{
        query_params => maps:with([limit, page], Params), betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Retrieve the managed settings for one group with default client options.".
-spec retrieve(anthropic_client:client(), id_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve the managed settings for one group and return the requested response representation.".
-spec retrieve(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
retrieve(Client, #{rbac_group_id := RbacGroupId} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaClaudeCodeRBACGroupManagedSettings">>,
        template =>
            <<"/v1/organizations/claude_code/managed_settings/rbac_groups/{rbac_group_id}">>,
        method => get,
        required_beta => <<"ce-claude-code-managed-settings-2026-10-06">>
    },
    Input = #{bindings => #{rbac_group_id => RbacGroupId}, betas => maps:get(betas, Params, omit)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
retrieve(_, _, _) ->
    {error, {invalid_option, rbac_group_id}}.

-doc "Set the managed settings for a group with default client options.".
-spec set(anthropic_client:client(), set_params()) -> result().
set(Client, Params) ->
    set(Client, Params, #{}).

-doc "Set the managed settings for a group and return the requested response representation.".
-spec set(anthropic_client:client(), set_params(), anthropic_resource_request:batch_id_options()) ->
    result().
set(Client, #{rbac_group_id := RbacGroupId, settings := _} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaClaudeCodeRBACGroupManagedSettings">>,
        template =>
            <<"/v1/organizations/claude_code/managed_settings/rbac_groups/{rbac_group_id}">>,
        method => post,
        body_descriptor => <<"RBACGroupSetParams">>,
        required_beta => <<"ce-claude-code-managed-settings-2026-10-06">>
    },
    Input = #{
        bindings => #{rbac_group_id => RbacGroupId},
        body => maps:without([rbac_group_id, betas], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
set(_, _, _) ->
    {error, {invalid_option, rbac_group_id}}.
