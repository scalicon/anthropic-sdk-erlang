%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_organization_providers_google_projects_data_controls).

-moduledoc "Manage data controls for a Google-managed project configured in the organization.".

-export([retrieve/2, retrieve/3, update/2, update/3]).
-export_type([retrieve_params/0, update_params/0]).

-type retrieve_params() :: #{project_number := binary(), betas => [binary()] | omit}.
-type update_params() :: #{
    project_number := binary(),
    cmek =>
        #{type := binary(), external_key_ids => #{binary() => binary() | null} | null | omit}
        | omit,
    storage =>
        #{
            type := binary(),
            buckets =>
                #{binary() => #{bucket_name := binary(), project_number := binary()} | null} | omit
        }
        | omit,
    betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result().

-doc "Retrieve the data controls registered for a Google project with default client options.".
-spec retrieve(anthropic_client:client(), retrieve_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve the data controls registered for a Google project and return the requested response representation.".
-spec retrieve(
    anthropic_client:client(), retrieve_params(), anthropic_resource_request:batch_id_options()
) -> result().
retrieve(Client, #{project_number := ProjectNumber} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaGoogleManagedProjectDataControls">>,
        template =>
            <<"/v1/organizations/providers/google/projects/{project_number}/data_controls">>,
        method => get,
        required_beta => <<"google-managed-data-controls-2026-09-01">>
    },
    Input = #{
        bindings => #{project_number => ProjectNumber}, betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
retrieve(_, _, _) ->
    {error, {invalid_option, project_number}}.

-doc "Update the registered project's encryption or storage parameters with default client options.".
-spec update(anthropic_client:client(), update_params()) -> result().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Update the registered project's encryption or storage parameters and return the requested response representation.".
-spec update(
    anthropic_client:client(), update_params(), anthropic_resource_request:batch_id_options()
) -> result().
update(Client, #{project_number := ProjectNumber} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaGoogleManagedProjectDataControls">>,
        template =>
            <<"/v1/organizations/providers/google/projects/{project_number}/data_controls">>,
        method => post,
        body_descriptor =>
            <<"Beta.Organization.Providers.Google.Projects.DataControlUpdateParams">>,
        required_beta => <<"google-managed-data-controls-2026-09-01">>
    },
    Input = #{
        bindings => #{project_number => ProjectNumber},
        body => maps:without([project_number, betas], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
update(_, _, _) ->
    {error, {invalid_option, project_number}}.
