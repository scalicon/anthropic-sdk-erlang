%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_organization_federation_rules_workspaces).

-export([add_resource/4, list_resource/4, remove_resource/4]).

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
add(Client, Params, Options) ->
    add_resource(Client, Params, Options, <<"FederationRuleWorkspace">>).

-doc "Dispatch the Federation add request with the caller's response model.".
-spec add_resource(
    anthropic_client:client(),
    member_params(),
    anthropic_resource_request:batch_id_options(),
    anthropic_schema:descriptor_id()
) -> result().
add_resource(
    Client,
    #{federation_rule_id := FederationRuleId, workspace_id := _} = Params,
    Options,
    Descriptor
) when
    is_map(Params)
->
    Target = #{
        response_descriptor => Descriptor,
        template => <<"/v1/organizations/federation_rules/{federation_rule_id}/workspaces">>,
        method => post,
        body_descriptor => <<"Organization.Federation.Rules.WorkspaceAddParams">>
    },
    Input = #{
        bindings => #{federation_rule_id => FederationRuleId},
        body => maps:without([federation_rule_id, betas], Params)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
add_resource(_, _, _, _) ->
    {error, {invalid_option, federation_rule_id}}.

-doc "List the workspaces assigned to a federation rule with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List the workspaces assigned to a federation rule and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, Params, Options) ->
    list_resource(Client, Params, Options, <<"Organization.Federation.Rules.Workspaces.Page">>).

-doc "Dispatch the Federation list request with the caller's response model.".
-spec list_resource(
    anthropic_client:client(),
    list_params(),
    anthropic_resource_request:batch_list_options(),
    anthropic_schema:descriptor_id()
) -> list_result().
list_resource(Client, #{federation_rule_id := FederationRuleId} = Params, Options, Descriptor) when
    is_map(Params)
->
    Target = #{
        response_descriptor => Descriptor,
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
list_resource(_, _, _, _) ->
    {error, {invalid_option, federation_rule_id}}.

-doc "Remove a workspace assignment from a federation rule with default client options.".
-spec remove(anthropic_client:client(), member_params()) -> result().
remove(Client, Params) ->
    remove(Client, Params, #{}).

-doc "Remove a workspace assignment from a federation rule and return the requested response representation.".
-spec remove(
    anthropic_client:client(), member_params(), anthropic_resource_request:batch_id_options()
) -> result().
remove(Client, Params, Options) ->
    remove_resource(
        Client, Params, Options, <<"Organization.Federation.Rules.WorkspaceRemoveResponse">>
    ).

-doc "Dispatch the Federation remove request with the caller's response model.".
-spec remove_resource(
    anthropic_client:client(),
    member_params(),
    anthropic_resource_request:batch_id_options(),
    anthropic_schema:descriptor_id()
) -> result().
remove_resource(
    Client,
    #{federation_rule_id := FederationRuleId, workspace_id := WorkspaceId} = Params,
    Options,
    Descriptor
) when is_map(Params) ->
    Target = #{
        response_descriptor => Descriptor,
        template =>
            <<"/v1/organizations/federation_rules/{federation_rule_id}/workspaces/{workspace_id}">>,
        method => delete
    },
    Input = #{bindings => #{federation_rule_id => FederationRuleId, workspace_id => WorkspaceId}},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
remove_resource(_, _, _, _) ->
    {error, {invalid_option, workspace_id}}.
