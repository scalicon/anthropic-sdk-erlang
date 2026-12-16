%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_organization_spend_limits).

-moduledoc "Read and manage organization spend limits.".

-export([delete/2, delete/3, list/2, list/3, retrieve/2, retrieve/3, set/2, set/3]).
-export_type([id_params/0, list_params/0, set_params/0]).

-type scope() ::
    #{type := binary()}
    | #{type := binary(), workspace_id := binary()}
    | #{type := binary(), user_id := binary()}.
-type id_params() :: #{spend_limit_id := binary(), betas => [binary()] | omit}.
-type set_params() :: #{
    amount := binary() | null,
    scope := scope(),
    period => binary() | omit,
    betas => [binary()] | omit
}.
-type list_params() :: #{
    limit => 1..1000 | omit,
    page => binary() | null | omit,
    scope_type => [binary()] | null | omit,
    workspace_id => binary() | null | omit,
    betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "Delete a spend limit with default client options.".
-spec delete(anthropic_client:client(), id_params()) -> result().
delete(Client, Params) ->
    delete(Client, Params, #{}).

-doc "Delete a spend limit and return the requested response representation.".
-spec delete(anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()) ->
    result().
delete(Client, #{spend_limit_id := SpendLimitId} = Params, Options) when is_map(Params) ->
    Target = #{
        template => <<"/v1/organizations/spend_limits/{spend_limit_id}">>,
        method => delete,
        response_descriptor => <<"SpendLimitDeleteResponse">>
    },
    Input = #{
        bindings => #{spend_limit_id => SpendLimitId}, betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
delete(_, _, _) ->
    {error, {invalid_option, spend_limit_id}}.

-doc "List configured spend limits filtered by scope or workspace with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List configured spend limits filtered by scope or workspace and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, Params, Options) when is_map(Params) ->
    Target = #{
        template => <<"/v1/organizations/spend_limits">>,
        method => get,
        query_descriptor => <<"SpendLimitListParams">>,
        response_descriptor => <<"Beta.Organization.SpendLimits.Page">>,
        required_beta => <<"spend-limit-reads-2026-09-26">>,
        page => page_cursor
    },
    Input = #{
        query_params => maps:with([limit, page, scope_type, workspace_id], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Retrieve a configured spend limit with default client options.".
-spec retrieve(anthropic_client:client(), id_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve a configured spend limit and return the requested response representation.".
-spec retrieve(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
retrieve(Client, #{spend_limit_id := SpendLimitId} = Params, Options) when is_map(Params) ->
    Target = #{
        template => <<"/v1/organizations/spend_limits/{spend_limit_id}">>,
        method => get,
        response_descriptor => <<"BetaSpendLimit">>
    },
    Input = #{
        bindings => #{spend_limit_id => SpendLimitId}, betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
retrieve(_, _, _) ->
    {error, {invalid_option, spend_limit_id}}.

-doc "Set the amount for the supplied scope and period with default client options.".
-spec set(anthropic_client:client(), set_params()) -> result().
set(Client, Params) ->
    set(Client, Params, #{}).

-doc "Set the amount for the supplied scope and period and return the requested response representation.".
-spec set(anthropic_client:client(), set_params(), anthropic_resource_request:batch_id_options()) ->
    result().
set(Client, #{amount := _, scope := _} = Params, Options) when is_map(Params) ->
    Target = #{
        template => <<"/v1/organizations/spend_limits">>,
        method => post,
        response_descriptor => <<"BetaSpendLimit">>,
        body_descriptor => <<"SpendLimitSetParams">>
    },
    Input = #{body => maps:without([betas], Params), betas => maps:get(betas, Params, omit)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
set(_, _, _) ->
    {error, {invalid_option, params}}.
