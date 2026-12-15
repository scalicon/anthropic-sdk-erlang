%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT

-module(anthropic_client_organization_spend_limits_effective).

-moduledoc "Read effective spend limits for organization users.".

-export([list/2, list/3]).
-export_type([list_params/0]).

-type list_params() :: #{
    limit => 1..1000 | omit,
    page => binary() | null | omit,
    period => [binary()] | null | omit,
    user_ids => [binary()] | null | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "List effective spend limits by period or user with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List effective spend limits by period or user and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, Params, Options) when is_map(Params) ->
    Target = #{
        template => <<"/v1/organizations/spend_limits/effective">>,
        method => get,
        query_descriptor => <<"Organization.SpendLimits.EffectiveListParams">>,
        page => page_cursor
    },
    Input = #{query_params => maps:with([limit, page, period, user_ids], Params)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list(_, _, _) ->
    {error, {invalid_option, params}}.
