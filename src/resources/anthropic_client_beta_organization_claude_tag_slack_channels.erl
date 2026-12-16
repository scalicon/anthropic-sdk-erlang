%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_organization_claude_tag_slack_channels).

-moduledoc "Manage Claude Tag configurations for Slack channels.".

-export([
    create/2, create/3,
    delete/2, delete/3,
    list/2, list/3,
    retrieve/2, retrieve/3,
    update/2, update/3
]).
-export_type([create_params/0, id_params/0, list_params/0, retrieve_params/0, update_params/0]).

-type settings() :: #{
    enabled => boolean() | null | omit,
    environment_id => binary() | null | omit,
    guest_policy => #{type := binary()} | null | omit,
    instructions => binary() | null | omit,
    model => binary() | null | omit,
    reply_mode => #{type := binary()} | null | omit
}.
-type id_params() :: #{id := binary(), betas => [binary()] | omit}.
-type create_params() :: #{
    slack := #{channel_id := binary(), workspace_id := binary()},
    settings => settings() | omit,
    betas => [binary()] | omit
}.
-type list_params() :: #{
    slack_workspace_id := binary(),
    slack_channel_id => binary() | omit,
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

-doc "Create channel settings for a Slack workspace and channel with default client options.".
-spec create(anthropic_client:client(), create_params()) -> result().
create(Client, Params) ->
    create(Client, Params, #{}).

-doc "Create channel settings for a Slack workspace and channel and return the requested response representation.".
-spec create(
    anthropic_client:client(), create_params(), anthropic_resource_request:batch_id_options()
) -> result().
create(Client, #{slack := _} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaClaudeTagSlackChannel">>,
        template => <<"/v1/organizations/claude_tag/slack_channels">>,
        method => post,
        body_descriptor => <<"SlackChannelCreateParams">>,
        required_beta => <<"experimental-claude-tag-2026-10-21">>
    },
    Input = #{body => maps:without([betas], Params), betas => maps:get(betas, Params, omit)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
create(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Delete the configuration for a Slack channel with default client options.".
-spec delete(anthropic_client:client(), id_params()) -> result().
delete(Client, Params) ->
    delete(Client, Params, #{}).

-doc "Delete the configuration for a Slack channel and return the requested response representation.".
-spec delete(anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()) ->
    result().
delete(Client, #{id := Id} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaClaudeTagDeletedSlackChannel">>,
        template => <<"/v1/organizations/claude_tag/slack_channels/{id}">>,
        method => delete,
        required_beta => <<"experimental-claude-tag-2026-10-21">>
    },
    Input = #{bindings => #{id => Id}, betas => maps:get(betas, Params, omit)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
delete(_, _, _) ->
    {error, {invalid_option, id}}.

-doc "List channel configurations for the named Slack workspace with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List channel configurations for the named Slack workspace and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, #{slack_workspace_id := _} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"Beta.Organization.ClaudeTag.SlackChannels.Page">>,
        template => <<"/v1/organizations/claude_tag/slack_channels">>,
        method => get,
        query_descriptor => <<"SlackChannelListParams">>,
        required_beta => <<"experimental-claude-tag-2026-10-21">>,
        page => page_cursor
    },
    Input = #{
        query_params => maps:with(
            [limit, page, include_inherited, slack_workspace_id, slack_channel_id], Params
        ),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Retrieve a channel configuration with optional inherited values with default client options.".
-spec retrieve(anthropic_client:client(), retrieve_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve a channel configuration with optional inherited values and return the requested response representation.".
-spec retrieve(
    anthropic_client:client(), retrieve_params(), anthropic_resource_request:batch_id_options()
) -> result().
retrieve(Client, #{id := Id} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaClaudeTagSlackChannel">>,
        template => <<"/v1/organizations/claude_tag/slack_channels/{id}">>,
        method => get,
        query_descriptor => <<"SlackChannelRetrieveParams">>,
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

-doc "Update the supplied Slack channel settings with default client options.".
-spec update(anthropic_client:client(), update_params()) -> result().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Update the supplied Slack channel settings and return the requested response representation.".
-spec update(
    anthropic_client:client(), update_params(), anthropic_resource_request:batch_id_options()
) -> result().
update(Client, #{id := Id, settings := _} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaClaudeTagSlackChannel">>,
        template => <<"/v1/organizations/claude_tag/slack_channels/{id}">>,
        method => post,
        body_descriptor => <<"SlackChannelUpdateParams">>,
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
