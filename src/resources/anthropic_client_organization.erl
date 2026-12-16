%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_organization).

-moduledoc "Retrieve the organization associated with the authenticated client.".

-export([retrieve/2, retrieve/3, retrieve_resource/4]).

-doc "Retrieve the organization with default request options.".
-spec retrieve(anthropic_client:client(), #{}) -> anthropic_http:dispatch_result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve the caller's organization in the selected response representation.".
-spec retrieve(anthropic_client:client(), #{}, anthropic_resource_request:batch_id_options()) ->
    anthropic_http:dispatch_result().
retrieve(Client, Params, Options) ->
    retrieve_resource(Client, Params, Options, <<"OrganizationInfo">>).

-doc "Retrieve organization identity using the response model of the calling namespace.".
-spec retrieve_resource(
    anthropic_client:client(),
    #{},
    anthropic_resource_request:batch_id_options(),
    anthropic_schema:descriptor_id()
) -> anthropic_http:dispatch_result().
retrieve_resource(Client, Params, Options, Descriptor) when map_size(Params) =:= 0 ->
    Target = #{
        method => get,
        path => <<"/v1/organizations/me">>,
        mode => parsed,
        response_descriptor => Descriptor
    },
    anthropic_resource_request:dispatch(Client, Target, none, Options, none);
retrieve_resource(_, _, _, _) ->
    {error, {invalid_option, params}}.
