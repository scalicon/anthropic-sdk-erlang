%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT

-module(anthropic_client_organization_spend_limits_increase_requests).

-moduledoc "Read and decide organization spend limit increase requests.".

-export([approve/2, approve/3, deny/2, deny/3, list/2, list/3, retrieve/2, retrieve/3]).
-export_type([approve_params/0, deny_params/0, list_params/0, id_params/0]).

-type id_params() :: #{spend_limit_increase_request_id := binary()}.
-type approve_params() :: #{
    spend_limit_increase_request_id := binary(),
    amount := binary(),
    period => binary() | null | omit,
    suppress_notification => boolean() | omit
}.
-type deny_params() :: #{
    spend_limit_increase_request_id := binary(), suppress_notification => boolean() | omit
}.
-type list_params() :: #{
    actor_ids => [binary()] | null | omit,
    status => [binary()] | null | omit,
    limit => 1..1000 | omit,
    page => binary() | null | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "Approve the given increase amount and period with default client options.".
-spec approve(anthropic_client:client(), approve_params()) -> result().
approve(Client, Params) ->
    approve(Client, Params, #{}).

-doc "Approve the given increase amount and period and return the requested response representation.".
-spec approve(
    anthropic_client:client(), approve_params(), anthropic_resource_request:batch_id_options()
) -> result().
approve(
    Client,
    #{spend_limit_increase_request_id := SpendLimitIncreaseRequestId, amount := _} = Params,
    Options
) when is_map(Params) ->
    Target = #{
        template =>
            <<"/v1/organizations/spend_limit_increase_requests/{spend_limit_increase_request_id}/approve">>,
        method => post,
        body_descriptor => <<"Organization.SpendLimits.IncreaseRequestApproveParams">>
    },
    Input = #{
        bindings => #{spend_limit_increase_request_id => SpendLimitIncreaseRequestId},
        body => maps:without([spend_limit_increase_request_id, betas], Params)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
approve(_, _, _) ->
    {error, {invalid_option, spend_limit_increase_request_id}}.

-doc "Deny a spend limit increase request with default client options.".
-spec deny(anthropic_client:client(), deny_params()) -> result().
deny(Client, Params) ->
    deny(Client, Params, #{}).

-doc "Deny a spend limit increase request and return the requested response representation.".
-spec deny(anthropic_client:client(), deny_params(), anthropic_resource_request:batch_id_options()) ->
    result().
deny(
    Client, #{spend_limit_increase_request_id := SpendLimitIncreaseRequestId} = Params, Options
) when is_map(Params) ->
    Target = #{
        template =>
            <<"/v1/organizations/spend_limit_increase_requests/{spend_limit_increase_request_id}/deny">>,
        method => post,
        body_descriptor => <<"Organization.SpendLimits.IncreaseRequestDenyParams">>
    },
    Input = #{
        bindings => #{spend_limit_increase_request_id => SpendLimitIncreaseRequestId},
        body => maps:without([spend_limit_increase_request_id, betas], Params)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
deny(_, _, _) ->
    {error, {invalid_option, spend_limit_increase_request_id}}.

-doc "List increase requests by actor or status with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List increase requests by actor or status and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, Params, Options) when is_map(Params) ->
    Target = #{
        template => <<"/v1/organizations/spend_limit_increase_requests">>,
        method => get,
        query_descriptor => <<"Organization.SpendLimits.IncreaseRequestListParams">>,
        page => page_cursor
    },
    Input = #{query_params => maps:with([actor_ids, status, limit, page], Params)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Retrieve one spend limit increase request with default client options.".
-spec retrieve(anthropic_client:client(), id_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve one spend limit increase request and return the requested response representation.".
-spec retrieve(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
retrieve(
    Client, #{spend_limit_increase_request_id := SpendLimitIncreaseRequestId} = Params, Options
) when is_map(Params) ->
    Target = #{
        template =>
            <<"/v1/organizations/spend_limit_increase_requests/{spend_limit_increase_request_id}">>,
        method => get
    },
    Input = #{bindings => #{spend_limit_increase_request_id => SpendLimitIncreaseRequestId}},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
retrieve(_, _, _) ->
    {error, {invalid_option, spend_limit_increase_request_id}}.
