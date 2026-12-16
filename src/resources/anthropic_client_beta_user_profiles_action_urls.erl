%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_user_profiles_action_urls).

-moduledoc "Create Verification Portal action URLs for beta profiles.".

-export([create/2, create/3]).
-export_type([action_params/0]).

-type action_params() :: #{
    user_profile_id := binary(), action := #{type := binary()}, betas => [binary()] | omit
}.
-type response() :: anthropic_http:dispatch_result().

-doc "Create a Verification Portal action URL with default request options.".
-spec create(anthropic_client:client(), action_params()) -> response().
create(Client, Params) ->
    create(Client, Params, #{}).

-doc "Create a Verification Portal action URL; explicit headers take precedence over the beta flag list.".
-spec create(
    anthropic_client:client(), action_params(), anthropic_resource_request:batch_id_options()
) -> response().
create(Client, #{user_profile_id := Id, action := Action} = Params, Options) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            Target = #{
                method => post,
                template => <<"/v1/user_profiles/{user_profile_id}/action_urls">>,
                descriptor => <<"Beta.UserProfiles.ActionURLCreateParams">>,
                response_descriptor => <<"BetaUserProfileActionURL">>
            },
            anthropic_resource_request:member(
                Client, Target, #{user_profile_id => Id}, #{action => Action}, Resolved
            );
        {error, _} = Error ->
            Error
    end;
create(_, _, _) ->
    {error, {invalid_option, action}}.
