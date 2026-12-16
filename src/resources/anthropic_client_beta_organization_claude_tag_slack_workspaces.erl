%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_organization_claude_tag_slack_workspaces).

-moduledoc "Manage Claude Tag configurations for Slack workspaces.".

-export([list/2, list/3, retrieve/2, retrieve/3, update/2, update/3]).
-export_type([list_params/0, retrieve_params/0, update_params/0]).

-type settings() :: #{
    enabled => boolean() | null | omit,
    environment_id => binary() | null | omit,
    guest_policy => #{type := binary()} | null | omit,
    instructions => binary() | null | omit,
    model => binary() | null | omit,
    reply_mode => #{type := binary()} | null | omit
}.
-type list_params() :: #{
    slack_workspace_id => binary() | omit,
    include_inherited => boolean() | omit,
    limit => -2147483648..2147483647 | omit,
    page => binary() | omit,
    betas => [binary()] | omit
}.
-type retrieve_params() :: #{
    id := binary(), include_inherited => boolean() | omit, betas => [binary()] | omit
}.
-type update_params() :: #{id := binary(), settings := settings(), betas => [binary()] | omit}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "List the Slack workspaces with Claude Tag settings with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List the Slack workspaces with Claude Tag settings and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"Beta.Organization.ClaudeTag.SlackWorkspaces.Page">>,
        template => <<"/v1/organizations/claude_tag/slack_workspaces">>,
        method => get,
        query_descriptor => <<"SlackWorkspaceListParams">>,
        required_beta => <<"experimental-claude-tag-2026-10-21">>,
        page => page_cursor
    },
    Input = #{
        query_params => maps:with([limit, page, include_inherited, slack_workspace_id], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Retrieve a workspace configuration with optional inherited values with default client options.".
-spec retrieve(anthropic_client:client(), retrieve_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve a workspace configuration with optional inherited values and return the requested response representation.".
-spec retrieve(
    anthropic_client:client(), retrieve_params(), anthropic_resource_request:batch_id_options()
) -> result().
retrieve(Client, #{id := Id} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaClaudeTagSlackWorkspace">>,
        template => <<"/v1/organizations/claude_tag/slack_workspaces/{id}">>,
        method => get,
        query_descriptor => <<"SlackWorkspaceRetrieveParams">>,
        required_beta => <<"experimental-claude-tag-2026-10-21">>
    },
    Input = #{
        bindings => #{id => Id},
        query_params => maps:with([include_inherited], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
retrieve(_, _, _) ->
    {error, {invalid_option, id}}.

-doc "Update the supplied Slack workspace settings with default client options.".
-spec update(anthropic_client:client(), update_params()) -> result().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Update the supplied Slack workspace settings and return the requested response representation.".
-spec update(
    anthropic_client:client(), update_params(), anthropic_resource_request:batch_id_options()
) -> result().
update(Client, #{id := Id, settings := _} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaClaudeTagSlackWorkspace">>,
        template => <<"/v1/organizations/claude_tag/slack_workspaces/{id}">>,
        method => post,
        body_descriptor => <<"SlackWorkspaceUpdateParams">>,
        required_beta => <<"experimental-claude-tag-2026-10-21">>
    },
    Input = #{
        bindings => #{id => Id},
        body => maps:without([id, betas], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
update(_, _, _) ->
    {error, {invalid_option, id}}.
