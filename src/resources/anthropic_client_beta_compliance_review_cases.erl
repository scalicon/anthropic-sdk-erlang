%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_compliance_review_cases).

-moduledoc "Read and respond to beta compliance review cases.".

-export([list/2, list/3, respond/2, respond/3, retrieve/2, retrieve/3]).
-export_type([list_params/0, respond_params/0, id_params/0]).

-type id_params() :: #{case_id := binary(), betas => [binary()] | omit}.
-type verdict() :: #{
    determination := binary(), item_id := binary(), policy_category => binary() | null | omit
}.
-type respond_params() :: #{
    case_id := binary(),
    determination := binary(),
    policy_categories => [binary()] | omit,
    verdicts => [verdict()] | omit,
    betas => [binary()] | omit
}.
-type list_params() :: #{
    created_at_gt => binary() | omit,
    created_at_gte => binary() | omit,
    created_at_lt => binary() | omit,
    created_at_lte => binary() | omit,
    updated_at_gt => binary() | omit,
    updated_at_gte => binary() | omit,
    updated_at_lt => binary() | omit,
    updated_at_lte => binary() | omit,
    order => binary() | omit,
    order_by => binary() | omit,
    page => binary() | omit,
    status => binary() | omit,
    user_profile_id => binary() | omit,
    limit => -2147483648..2147483647 | omit,
    betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "List review cases using status, dates and user profile filters with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List review cases using status, dates and user profile filters and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, Params, Options) when is_map(Params) ->
    Target = #{
        template => <<"/v1/compliance/review/cases">>,
        method => get,
        query_descriptor => <<"CaseListParams">>,
        response_descriptor => <<"Beta.Compliance.Review.Cases.Page">>,
        page => page_cursor
    },
    Input = #{
        query_params => maps:with(
            [
                created_at_gt,
                created_at_gte,
                created_at_lt,
                created_at_lte,
                updated_at_gt,
                updated_at_gte,
                updated_at_lt,
                updated_at_lte,
                order,
                order_by,
                page,
                status,
                user_profile_id,
                limit
            ],
            Params
        ),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Send a determination and optional per-item verdicts with default client options.".
-spec respond(anthropic_client:client(), respond_params()) -> result().
respond(Client, Params) ->
    respond(Client, Params, #{}).

-doc "Send a determination and optional per-item verdicts and return the requested response representation.".
-spec respond(
    anthropic_client:client(), respond_params(), anthropic_resource_request:batch_id_options()
) -> result().
respond(Client, #{case_id := CaseId, determination := _} = Params, Options) when is_map(Params) ->
    Target = #{
        template => <<"/v1/compliance/review/cases/{case_id}/respond">>,
        method => post,
        body_descriptor => <<"CaseRespondParams">>,
        response_descriptor => <<"BetaComplianceReviewCase">>
    },
    Input = #{
        bindings => #{case_id => CaseId},
        body => maps:without([case_id, betas], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
respond(_, _, _) ->
    {error, {invalid_option, case_id}}.

-doc "Retrieve the current state of a compliance case with default client options.".
-spec retrieve(anthropic_client:client(), id_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve the current state of a compliance case and return the requested response representation.".
-spec retrieve(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
retrieve(Client, #{case_id := CaseId} = Params, Options) when is_map(Params) ->
    Target = #{
        template => <<"/v1/compliance/review/cases/{case_id}">>,
        method => get,
        response_descriptor => <<"BetaComplianceReviewCase">>
    },
    Input = #{bindings => #{case_id => CaseId}, betas => maps:get(betas, Params, omit)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
retrieve(_, _, _) ->
    {error, {invalid_option, case_id}}.
