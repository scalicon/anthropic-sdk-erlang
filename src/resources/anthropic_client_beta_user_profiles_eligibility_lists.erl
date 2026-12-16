%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_user_profiles_eligibility_lists).

-moduledoc "Read beta eligibility lists and download original file content.".

-export([download/2, download/3, list/2, list/3, retrieve/2, retrieve/3]).
-export_type([id_params/0, list_params/0]).

-type id_params() :: #{eligibility_list_id := binary(), betas => [binary()] | omit}.
-type list_params() :: #{
    policy := binary(),
    page => binary() | omit,
    limit => -2147483648..2147483647 | omit,
    betas => [binary()] | omit
}.
-type list_result() :: response() | {ok, anthropic_page:page()}.
-type download_result() :: anthropic_client_files:download_result().
-type response() :: anthropic_http:dispatch_result().

-doc "Download the eligibility list as bytes or an explicit response representation with default request options.".
-spec download(anthropic_client:client(), id_params()) -> download_result().
download(Client, Params) ->
    download(Client, Params, #{}).

-doc "Download the eligibility list as bytes or an explicit response representation; explicit headers take precedence over the beta flag list.".
-spec download(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> download_result().
download(Client, #{eligibility_list_id := Id} = Params, Options) ->
    case
        anthropic_resource_request:with_betas(
            maps:get(betas, Params, omit), <<"platform-efs-attestation-2026-11-05">>, Options
        )
    of
        {ok, Resolved} ->
            anthropic_client_files:download_resource(
                Client,
                <<"/v1/user_profiles/eligibility_lists/{eligibility_list_id}/content">>,
                #{eligibility_list_id => Id},
                Resolved
            );
        {error, _} = Error ->
            Error
    end;
download(_, _, _) ->
    {error, {invalid_option, eligibility_list_id}}.

-doc "List eligibility lists for the supplied policy with default request options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List eligibility lists for the supplied policy; explicit headers take precedence over the beta flag list.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, #{policy := _} = Params, Options) ->
    case
        anthropic_resource_request:with_betas(
            maps:get(betas, Params, omit), <<"platform-efs-attestation-2026-11-05">>, Options
        )
    of
        {ok, Resolved} ->
            Target = #{
                response_descriptor => <<"Beta.UserProfiles.EligibilityLists.Page">>,
                path => <<"/v1/user_profiles/eligibility_lists">>,
                query_descriptor => <<"EligibilityListListParams">>,
                page => page_cursor
            },
            anthropic_resource_request:list_endpoint(
                Client, Target, maps:remove(betas, Params), Resolved
            );
        {error, _} = Error ->
            Error
    end;
list(_, _, _) ->
    {error, {invalid_option, policy}}.

-doc "Retrieve the eligibility list metadata with default request options.".
-spec retrieve(anthropic_client:client(), id_params()) -> response().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve the eligibility list metadata; explicit headers take precedence over the beta flag list.".
-spec retrieve(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> response().
retrieve(Client, #{eligibility_list_id := Id} = Params, Options) ->
    case
        anthropic_resource_request:with_betas(
            maps:get(betas, Params, omit), <<"platform-efs-attestation-2026-11-05">>, Options
        )
    of
        {ok, Resolved} ->
            Target = #{
                response_descriptor => <<"BetaEligibilityList">>,
                method => get,
                template => <<"/v1/user_profiles/eligibility_lists/{eligibility_list_id}">>
            },
            anthropic_resource_request:member(
                Client, Target, #{eligibility_list_id => Id}, none, Resolved
            );
        {error, _} = Error ->
            Error
    end;
retrieve(_, _, _) ->
    {error, {invalid_option, eligibility_list_id}}.
