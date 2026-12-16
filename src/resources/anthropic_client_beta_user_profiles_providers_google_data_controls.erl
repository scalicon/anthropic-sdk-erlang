%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_user_profiles_providers_google_data_controls).

-moduledoc "Read and update Google-specific data controls for beta user profiles.".

-export([retrieve/2, retrieve/3, update/2, update/3]).
-export_type([id_params/0, update_params/0]).

-define(GOOGLE_BETAS, <<"user-profiles-2026-09-04,google-managed-data-controls-2026-09-01">>).

-type id_params() :: #{user_profile_id := binary(), betas => [binary()] | omit}.
-type cmek() :: #{
    type := binary(), external_key_ids => #{binary() => binary() | null} | null | omit
}.
-type bucket() :: #{bucket_name := binary(), project_number := binary()}.
-type storage() :: #{type := binary(), buckets => #{binary() => bucket() | null} | omit}.
-type update_params() :: #{
    user_profile_id := binary(),
    cmek => cmek() | omit,
    storage => storage() | omit,
    betas => [binary()] | omit
}.
-type response() :: anthropic_http:dispatch_result().

-doc "Retrieve the beta profile's Google data controls with default request options.".
-spec retrieve(anthropic_client:client(), id_params()) -> response().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve the beta profile's Google data controls; explicit headers take precedence over the beta flag list.".
-spec retrieve(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> response().
retrieve(Client, #{user_profile_id := Id} = Params, Options) ->
    case
        anthropic_resource_request:with_betas(maps:get(betas, Params, omit), ?GOOGLE_BETAS, Options)
    of
        {ok, Resolved} ->
            Target = #{
                method => get,
                template =>
                    <<"/v1/user_profiles/{user_profile_id}/providers/google/data_controls">>,
                response_descriptor => <<"BetaGoogleManagedDataControls">>
            },
            anthropic_resource_request:member(
                Client, Target, #{user_profile_id => Id}, none, Resolved
            );
        {error, _} = Error ->
            Error
    end;
retrieve(_, _, _) ->
    {error, {invalid_option, user_profile_id}}.

-doc "Update Google-managed encryption and storage settings with default request options.".
-spec update(anthropic_client:client(), update_params()) -> response().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Update Google-managed encryption and storage settings; explicit headers take precedence over the beta flag list.".
-spec update(
    anthropic_client:client(), update_params(), anthropic_resource_request:batch_id_options()
) -> response().
update(Client, #{user_profile_id := Id} = Params, Options) ->
    case
        anthropic_resource_request:with_betas(maps:get(betas, Params, omit), ?GOOGLE_BETAS, Options)
    of
        {ok, Resolved} ->
            Target = #{
                method => post,
                template =>
                    <<"/v1/user_profiles/{user_profile_id}/providers/google/data_controls">>,
                descriptor => <<"Beta.UserProfiles.Providers.Google.DataControlUpdateParams">>,
                response_descriptor => <<"BetaGoogleManagedDataControls">>
            },
            anthropic_resource_request:member(
                Client,
                Target,
                #{user_profile_id => Id},
                maps:without([user_profile_id, betas], Params),
                Resolved
            );
        {error, _} = Error ->
            Error
    end;
update(_, _, _) ->
    {error, {invalid_option, user_profile_id}}.
