%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT

-module(anthropic_client_organization_compliance_settings).

-moduledoc "Read and update organization compliance settings.".

-export([retrieve/2, retrieve/3, update/2, update/3]).
-export_type([retrieve_params/0, update_params/0]).

-type retrieve_params() :: #{}.
-type update_params() :: #{state := #{type := binary()}}.
-type response() :: anthropic_http:dispatch_result().

-doc "Read the current organization compliance settings using default client options.".
-spec retrieve(anthropic_client:client(), retrieve_params()) -> response().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Read the current organization compliance settings and return the selected representation.".
-spec retrieve(
    anthropic_client:client(), retrieve_params(), anthropic_resource_request:batch_id_options()
) -> response().
retrieve(Client, #{} = Params, Options) when map_size(Params) =:= 0 ->
    Target = #{method => get, path => <<"/v1/organizations/compliance_settings">>, mode => parsed},
    anthropic_resource_request:dispatch(Client, Target, none, Options, none);
retrieve(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Update the organization's compliance state using default client options.".
-spec update(anthropic_client:client(), update_params()) -> response().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Update the organization's compliance state and return the selected representation.".
-spec update(
    anthropic_client:client(), update_params(), anthropic_resource_request:batch_id_options()
) -> response().
update(Client, #{state := _} = Params, Options) ->
    Target = #{
        method => post,
        path => <<"/v1/organizations/compliance_settings">>,
        mode => parsed,
        descriptor => <<"Organization.ComplianceSettingUpdateParams">>
    },
    anthropic_resource_request:dispatch(Client, Target, Params, Options, none);
update(_, _, _) ->
    {error, {invalid_option, state}}.
