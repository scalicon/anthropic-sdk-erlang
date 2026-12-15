%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT

-module(anthropic_client_organization).

-moduledoc "Retrieve the organization associated with the authenticated client.".

-export([retrieve/2, retrieve/3]).

-doc "Retrieve the organization with default request options.".
-spec retrieve(anthropic_client:client(), #{}) -> anthropic_http:dispatch_result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve the caller's organization in the selected response representation.".
-spec retrieve(anthropic_client:client(), #{}, anthropic_resource_request:batch_id_options()) ->
    anthropic_http:dispatch_result().
retrieve(Client, Params, Options) when map_size(Params) =:= 0 ->
    Target = #{method => get, path => <<"/v1/organizations/me">>, mode => parsed},
    anthropic_resource_request:dispatch(Client, Target, none, Options, none);
retrieve(_, _, _) ->
    {error, {invalid_option, params}}.
