%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_organization_spend_limits_increase_requests).

-moduledoc "Read and decide organization spend limit increase requests. Beta flags are optional.".

-export([approve/2, approve/3, deny/2, deny/3, list/2, list/3, retrieve/2, retrieve/3]).
-export_type([approve_params/0, deny_params/0, list_params/0, id_params/0]).

-type approve_params() :: #{
    spend_limit_increase_request_id := binary(),
    amount := binary(),
    period => binary() | null | omit,
    suppress_notification => boolean() | omit,
    betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type deny_params() :: #{
    spend_limit_increase_request_id := binary(),
    suppress_notification => boolean() | omit,
    betas => [binary()] | omit
}.
-type list_params() :: #{
    actor_ids => [binary()] | null | omit,
    status => [binary()] | null | omit,
    limit => 1..1000 | omit,
    page => binary() | null | omit,
    betas => [binary()] | omit
}.
-type list_result() :: result() | {ok, anthropic_page:page()}.
-type id_params() :: #{
    spend_limit_increase_request_id := binary(),
    betas => [binary()] | omit
}.

-doc "Approve the resource with default client options.".
-spec approve(anthropic_client:client(), approve_params()) -> result().
approve(Client, Params) ->
    approve(Client, Params, #{}).

-doc "Approve the resource with the given representation and optional beta flags.".
-spec approve(
    anthropic_client:client(), approve_params(), anthropic_resource_request:batch_id_options()
) -> result().
approve(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_organization_spend_limits_increase_requests:approve_resource(
                Client,
                maps:remove(betas, Params),
                Resolved,
                <<"Beta.Organization.SpendLimits.IncreaseRequestApproveResponse">>
            );
        {error, _} = Error ->
            Error
    end;
approve(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Deny the resource with default client options.".
-spec deny(anthropic_client:client(), deny_params()) -> result().
deny(Client, Params) ->
    deny(Client, Params, #{}).

-doc "Deny the resource with the given representation and optional beta flags.".
-spec deny(anthropic_client:client(), deny_params(), anthropic_resource_request:batch_id_options()) ->
    result().
deny(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_organization_spend_limits_increase_requests:deny_resource(
                Client, maps:remove(betas, Params), Resolved, <<"BetaSpendLimitIncreaseRequest">>
            );
        {error, _} = Error ->
            Error
    end;
deny(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "List records with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List records with the given representation and optional beta flags.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_organization_spend_limits_increase_requests:list_resource(
                Client,
                maps:remove(betas, Params),
                Resolved,
                <<"Beta.Organization.SpendLimits.IncreaseRequests.Page">>
            );
        {error, _} = Error ->
            Error
    end;
list(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Retrieve the resource with default client options.".
-spec retrieve(anthropic_client:client(), id_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve the resource with the given representation and optional beta flags.".
-spec retrieve(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
retrieve(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_organization_spend_limits_increase_requests:retrieve_resource(
                Client, maps:remove(betas, Params), Resolved, <<"BetaSpendLimitIncreaseRequest">>
            );
        {error, _} = Error ->
            Error
    end;
retrieve(_, _, _) ->
    {error, {invalid_option, params}}.
