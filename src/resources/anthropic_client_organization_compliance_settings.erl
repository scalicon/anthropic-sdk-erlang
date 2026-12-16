%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_organization_compliance_settings).

-moduledoc "Read and update organization compliance settings.".

-export([retrieve/2, retrieve/3, update/2, update/3]).
-export([retrieve_resource/4, update_resource/4]).
-export_type([retrieve_params/0, update_params/0]).

-type retrieve_params() :: #{}.
-type update_params() :: #{state := #{type := binary()}}.
-type response() :: anthropic_http:dispatch_result().
-type options() :: anthropic_resource_request:batch_id_options().

-doc "Read the current organization compliance settings using default client options.".
-spec retrieve(anthropic_client:client(), retrieve_params()) -> response().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Read the current organization compliance settings and return the selected representation.".
-spec retrieve(
    anthropic_client:client(), retrieve_params(), anthropic_resource_request:batch_id_options()
) -> response().
retrieve(Client, Params, Options) ->
    retrieve_resource(Client, Params, Options, <<"OrganizationComplianceSettings">>).

-doc "Dispatch the settings lookup using the caller's response model.".
-spec retrieve_resource(
    anthropic_client:client(),
    retrieve_params(),
    options(),
    anthropic_schema:descriptor_id()
) -> response().
retrieve_resource(Client, #{} = Params, Options, Descriptor) when map_size(Params) =:= 0 ->
    Target = #{
        method => get,
        path => <<"/v1/organizations/compliance_settings">>,
        mode => parsed,
        response_descriptor => Descriptor
    },
    anthropic_resource_request:dispatch(Client, Target, none, Options, none);
retrieve_resource(_, _, _, _) ->
    {error, {invalid_option, params}}.

-doc "Update the organization's compliance state using default client options.".
-spec update(anthropic_client:client(), update_params()) -> response().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Update the organization's compliance state and return the selected representation.".
-spec update(
    anthropic_client:client(), update_params(), anthropic_resource_request:batch_id_options()
) -> response().
update(Client, Params, Options) ->
    update_resource(Client, Params, Options, <<"OrganizationComplianceSettings">>).

-doc "Update compliance state and validate the response with the selected namespace model.".
-spec update_resource(
    anthropic_client:client(),
    update_params(),
    options(),
    anthropic_schema:descriptor_id()
) -> response().
update_resource(Client, #{state := _} = Params, Options, Descriptor) ->
    Target = #{
        method => post,
        path => <<"/v1/organizations/compliance_settings">>,
        mode => parsed,
        descriptor => <<"Organization.ComplianceSettingUpdateParams">>,
        response_descriptor => Descriptor
    },
    anthropic_resource_request:dispatch(Client, Target, Params, Options, none);
update_resource(_, _, _, _) ->
    {error, {invalid_option, state}}.
