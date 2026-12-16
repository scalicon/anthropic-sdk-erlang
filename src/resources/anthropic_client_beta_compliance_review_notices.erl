%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_compliance_review_notices).

-moduledoc "List beta compliance review notices.".

-export([list/2, list/3]).
-export_type([list_params/0]).

-type list_params() :: #{
    created_at_gt => binary() | omit,
    created_at_gte => binary() | omit,
    created_at_lt => binary() | omit,
    created_at_lte => binary() | omit,
    order => binary() | omit,
    page => binary() | omit,
    case_id => binary() | omit,
    limit => -2147483648..2147483647 | omit,
    betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "List compliance notices filtered by case or timestamp with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List compliance notices filtered by case or timestamp and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, Params, Options) when is_map(Params) ->
    Target = #{
        template => <<"/v1/compliance/review/notices">>,
        method => get,
        query_descriptor => <<"NoticeListParams">>,
        response_descriptor => <<"Beta.Compliance.Review.Notices.Page">>,
        page => page_cursor
    },
    Input = #{
        query_params => maps:with(
            [
                created_at_gt,
                created_at_gte,
                created_at_lt,
                created_at_lte,
                order,
                page,
                case_id,
                limit
            ],
            Params
        ),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list(_, _, _) ->
    {error, {invalid_option, params}}.
