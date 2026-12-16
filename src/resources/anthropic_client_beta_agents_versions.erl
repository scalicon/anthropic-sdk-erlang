%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_agents_versions).

-moduledoc "List the versions of a beta agent configuration.".

-export([list/2, list/3]).
-export_type([list_params/0]).

-type list_params() :: #{
    agent_id := binary(),
    limit => -2147483648..2147483647 | omit,
    page => binary() | omit,
    betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result() | {ok, anthropic_page:page()}.

-doc "List the agent's versions using default request options.".
-spec list(anthropic_client:client(), list_params()) -> result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List versions using the service cursor and the chosen response mode.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) ->
    result().
list(Client, #{agent_id := Id} = Params, Options) ->
    Endpoint = #{
        required_beta => <<"managed-agents-2026-04-01">>,
        template => <<"/v1/agents/{agent_id}/versions">>,
        bindings => #{agent_id => Id},
        betas => maps:get(betas, Params, omit)
    },
    Fields = maps:without([agent_id, betas], Params),
    Request = fun(View, Path, Resolved) ->
        Target = #{
            path => Path,
            query_descriptor => <<"Beta.Agents.VersionListParams">>,
            page => page_cursor,
            response_descriptor => <<"Beta.Agents.Page">>
        },
        anthropic_resource_request:list_endpoint(View, Target, Fields, Resolved)
    end,
    anthropic_resource_request:with_endpoint(Client, Endpoint, Options, Request);
list(_, _, _) ->
    {error, {invalid_option, agent_id}}.
