%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_user_profiles_action_urls).

-moduledoc "Create Verification Portal action URLs for user profiles.".

-export([create/2, create/3]).
-export_type([create_params/0]).

-type create_params() :: #{user_profile_id := binary(), action := #{type := binary()}}.

-doc "Create an action URL with default client options.".
-spec create(anthropic_client:client(), create_params()) -> anthropic_http:dispatch_result().
create(Client, Params) ->
    create(Client, Params, #{}).

-doc "Create a verification action URL and return the requested response representation.".
-spec create(
    anthropic_client:client(), create_params(), anthropic_resource_request:batch_id_options()
) -> anthropic_http:dispatch_result().
create(Client, #{user_profile_id := Id, action := Action}, Options) ->
    Template = <<"/v1/user_profiles/{user_profile_id}/action_urls">>,
    case anthropic_path:path_template(Template, #{user_profile_id => Id}) of
        {ok, Path} ->
            Target = #{
                method => post,
                path => Path,
                mode => parsed,
                descriptor => <<"UserProfiles.ActionURLCreateParams">>,
                response_descriptor => <<"UserProfileActionURL">>
            },
            anthropic_resource_request:dispatch(Client, Target, #{action => Action}, Options, none);
        {error, _} = Error ->
            Error
    end;
create(_, _, _) ->
    {error, {invalid_option, action}}.
