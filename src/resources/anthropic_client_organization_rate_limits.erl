%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_organization_rate_limits).

-moduledoc "Read the rate limit groups visible to the organization.".

-export([list/2, list/3]).
-export([list_resource/4]).
-export_type([list_params/0]).

-type list_params() :: #{
    group_type => binary() | null | omit,
    limit => 1..1000 | null | omit,
    model => binary() | null | omit,
    page => binary() | null | omit
}.
-type response() :: anthropic_http:dispatch_result().
-type list_result() :: response() | {ok, anthropic_page:page()}.

-doc "List organization rate limits using the optional group and model filters using default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List organization rate limits using the optional group and model filters and return the selected representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, Params, Options) ->
    list_resource(Client, Params, Options, <<"Organization.RateLimits.Page">>).

-doc "Fetch a rate-limit page with the caller's response model.".
-spec list_resource(
    anthropic_client:client(),
    list_params(),
    anthropic_resource_request:batch_list_options(),
    anthropic_schema:descriptor_id()
) -> list_result().
list_resource(Client, Params, Options, Descriptor) ->
    Target = #{
        path => <<"/v1/organizations/rate_limits">>,
        query_descriptor => <<"Organization.RateLimitListParams">>,
        response_descriptor => Descriptor,
        page => page_cursor
    },
    anthropic_resource_request:list_endpoint(Client, Target, Params, Options).
