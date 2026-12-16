%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_organization).

-moduledoc "Retrieve the organization associated with the authenticated client. Beta flags are optional.".

-export([retrieve/2, retrieve/3]).
-export_type([empty_params/0]).

-type empty_params() :: #{
    betas => [binary()] | omit
}.

-doc "Retrieve the resource with default client options.".
-spec retrieve(anthropic_client:client(), empty_params()) -> anthropic_http:dispatch_result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve the resource with the given representation and optional beta flags.".
-spec retrieve(
    anthropic_client:client(), empty_params(), anthropic_resource_request:batch_id_options()
) -> anthropic_http:dispatch_result().
retrieve(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_organization:retrieve_resource(
                Client, maps:remove(betas, Params), Resolved, <<"BetaOrganization">>
            );
        {error, _} = Error ->
            Error
    end;
retrieve(_, _, _) ->
    {error, {invalid_option, params}}.
