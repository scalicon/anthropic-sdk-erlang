%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_compliance_review_items).

-moduledoc "Read beta compliance review items using the optional user profile header.".

-export([retrieve/2, retrieve/3]).
-export_type([retrieve_params/0]).

-type retrieve_params() :: #{
    item_id := binary(), user_profile_id => binary() | omit, betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result().

-doc "Read one compliance review item with default request options.".
-spec retrieve(anthropic_client:client(), retrieve_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve an item and conditionally send the matching user profile header.".
-spec retrieve(
    anthropic_client:client(), retrieve_params(), anthropic_resource_request:batch_id_options()
) -> result().
retrieve(Client, #{item_id := Id} = Params, Options) ->
    case maps:get(user_profile_id, Params, omit) of
        Profile when is_binary(Profile); Profile =:= omit ->
            Headers =
                case Profile of
                    omit -> [];
                    _ -> [#{name => <<"anthropic-user-profile-id">>, value => Profile}]
                end,
            Target = #{
                method => get,
                template => <<"/v1/compliance/review/items/{item_id}">>,
                response_descriptor => <<"BetaComplianceReviewItem">>,
                headers => Headers
            },
            Input = #{bindings => #{item_id => Id}, betas => maps:get(betas, Params, omit)},
            anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
        _ ->
            {error, {invalid_option, user_profile_id}}
    end;
retrieve(_, _, _) ->
    {error, {invalid_option, item_id}}.
