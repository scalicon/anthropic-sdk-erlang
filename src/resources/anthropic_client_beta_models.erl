%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_models).

-moduledoc """
Beta Models with beta flags and binary-key response maps. The stable and beta
resources share transport and pagination code. Beta capability fields are
kept as supplied by the service.
""".

-export([list/2, list/3, retrieve/2, retrieve/3]).
-export_type([list_params/0, retrieve_params/0]).

-type list_params() :: #{
    after_id => binary() | omit,
    before_id => binary() | omit,
    lifecycle => [binary()] | omit,
    limit => 1..1000 | omit,
    betas => [binary()] | omit
}.
-type retrieve_params() :: #{model_id := binary(), betas => [binary()] | omit}.
-type list_result() :: anthropic_http:dispatch_result() | {ok, anthropic_page:page()}.

-doc "List beta models with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List beta models with optional flags, lifecycle filters and cursor representation.".
-spec list(anthropic_client:client(), list_params(), anthropic_client_models:list_options()) ->
    list_result().
list(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_models:list_resource(
                Client, maps:remove(betas, Params), Resolved, <<"Beta.ModelListParams">>
            );
        {error, _} = Error ->
            Error
    end;
list(_, _, _) ->
    {error, {invalid_option, query}}.

-doc "Retrieve a beta model by identifier or alias with client defaults.".
-spec retrieve(anthropic_client:client(), retrieve_params()) -> anthropic_http:dispatch_result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve a beta model, preserving explicit header precedence over named beta flags.".
-spec retrieve(
    anthropic_client:client(), retrieve_params(), anthropic_client_models:retrieve_options()
) -> anthropic_http:dispatch_result().
retrieve(Client, #{model_id := Id} = Params, Options) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_models:retrieve_resource(Client, Id, Resolved, <<"BetaModelInfo">>);
        {error, _} = Error ->
            Error
    end;
retrieve(_, _, _) ->
    {error, {invalid_option, model_id}}.
