%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_organization_compliance_settings).

-moduledoc "Read and update organization compliance settings. Beta flags are optional.".

-export([retrieve/2, retrieve/3, update/2, update/3]).
-export_type([retrieve_params/0, update_params/0]).

-type retrieve_params() :: #{
    betas => [binary()] | omit
}.
-type response() :: anthropic_http:dispatch_result().
-type update_params() :: #{
    state := #{type := binary()},
    betas => [binary()] | omit
}.

-doc "Retrieve the resource with default client options.".
-spec retrieve(anthropic_client:client(), retrieve_params()) -> response().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve the resource with the given representation and optional beta flags.".
-spec retrieve(
    anthropic_client:client(), retrieve_params(), anthropic_resource_request:batch_id_options()
) -> response().
retrieve(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_organization_compliance_settings:retrieve_resource(
                Client, maps:remove(betas, Params), Resolved, <<"BetaComplianceSettings">>
            );
        {error, _} = Error ->
            Error
    end;
retrieve(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Update the resource with default client options.".
-spec update(anthropic_client:client(), update_params()) -> response().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Update the resource with the given representation and optional beta flags.".
-spec update(
    anthropic_client:client(), update_params(), anthropic_resource_request:batch_id_options()
) -> response().
update(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_organization_compliance_settings:update_resource(
                Client, maps:remove(betas, Params), Resolved, <<"BetaComplianceSettings">>
            );
        {error, _} = Error ->
            Error
    end;
update(_, _, _) ->
    {error, {invalid_option, params}}.
