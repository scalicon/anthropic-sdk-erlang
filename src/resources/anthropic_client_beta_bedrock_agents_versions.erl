%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_bedrock_agents_versions).

-moduledoc "List the versions of a Bedrock agent configuration.".

-export([list/2, list/3]).
-export_type([list_params/0]).

-type list_params() :: #{
    agent_id := binary(),
    limit => -2147483648..2147483647 | omit,
    page => binary() | omit,
    betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "List the versions of a Bedrock agent with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List the versions of a Bedrock agent and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, #{agent_id := AgentId} = Params, Options) when is_map(Params) ->
    Target = #{
        template => <<"/v1/agents/{agent_id}/versions">>,
        method => get,
        query_descriptor => <<"BedrockVersionListParams">>,
        response_descriptor => <<"Beta.Bedrock.Agents.Page">>,
        required_beta => <<"managed-agents-2026-04-01">>,
        page => page_cursor
    },
    Input = #{
        bindings => #{agent_id => AgentId},
        query_params => maps:with([limit, page], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list(_, _, _) ->
    {error, {invalid_option, agent_id}}.
