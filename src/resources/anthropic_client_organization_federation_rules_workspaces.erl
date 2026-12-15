%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT

-module(anthropic_client_organization_federation_rules_workspaces).

-moduledoc "Manage workspace assignments to organization federation rules.".

-export([add/2, add/3, list/2, list/3, remove/2, remove/3]).
-export_type([member_params/0, list_params/0]).

-type member_params() :: #{federation_rule_id := binary(), workspace_id := binary()}.
-type list_params() :: #{
    federation_rule_id := binary(), limit => 1..100 | omit, page => binary() | null | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "Add a workspace assignment to a federation rule with default client options.".
-spec add(anthropic_client:client(), member_params()) -> result().
add(Client, Params) ->
    add(Client, Params, #{}).

-doc "Add a workspace assignment to a federation rule and return the requested response representation.".
-spec add(
    anthropic_client:client(), member_params(), anthropic_resource_request:batch_id_options()
) -> result().
add(Client, #{federation_rule_id := FederationRuleId, workspace_id := _} = Params, Options) when
    is_map(Params)
->
    Target = #{
        template => <<"/v1/organizations/federation_rules/{federation_rule_id}/workspaces">>,
        method => post,
        body_descriptor => <<"Organization.Federation.Rules.WorkspaceAddParams">>
    },
    Input = #{
        bindings => #{federation_rule_id => FederationRuleId},
        body => maps:without([federation_rule_id, betas], Params)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
add(_, _, _) ->
    {error, {invalid_option, federation_rule_id}}.

-doc "List the workspaces assigned to a federation rule with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List the workspaces assigned to a federation rule and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, #{federation_rule_id := FederationRuleId} = Params, Options) when is_map(Params) ->
    Target = #{
        template => <<"/v1/organizations/federation_rules/{federation_rule_id}/workspaces">>,
        method => get,
        query_descriptor => <<"Organization.Federation.Rules.WorkspaceListParams">>,
        page => page_cursor
    },
    Input = #{
        bindings => #{federation_rule_id => FederationRuleId},
        query_params => maps:with([limit, page], Params)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list(_, _, _) ->
    {error, {invalid_option, federation_rule_id}}.

-doc "Remove a workspace assignment from a federation rule with default client options.".
-spec remove(anthropic_client:client(), member_params()) -> result().
remove(Client, Params) ->
    remove(Client, Params, #{}).

-doc "Remove a workspace assignment from a federation rule and return the requested response representation.".
-spec remove(
    anthropic_client:client(), member_params(), anthropic_resource_request:batch_id_options()
) -> result().
remove(
    Client, #{federation_rule_id := FederationRuleId, workspace_id := WorkspaceId} = Params, Options
) when is_map(Params) ->
    Target = #{
        template =>
            <<"/v1/organizations/federation_rules/{federation_rule_id}/workspaces/{workspace_id}">>,
        method => delete
    },
    Input = #{bindings => #{federation_rule_id => FederationRuleId, workspace_id => WorkspaceId}},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
remove(_, _, _) ->
    {error, {invalid_option, workspace_id}}.
