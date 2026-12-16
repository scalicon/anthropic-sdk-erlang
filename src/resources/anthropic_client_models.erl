%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_models).

-moduledoc """
List and retrieve models using a shared Anthropic client. Parsed results
preserve the service's binary-key JSON maps. Select the page mode for cursor
continuations or raw/lazy mode for explicit response ownership.
""".

-export([list/2, list/3, retrieve/2, retrieve/3]).
-export([list_resource/4, retrieve_resource/4]).
-export_type([list_params/0, retrieve_params/0, list_options/0, retrieve_options/0]).

-type lifecycle() :: binary().
-type list_params() :: #{
    after_id => binary() | omit,
    before_id => binary() | omit,
    lifecycle => [lifecycle()] | omit,
    limit => 1..1000 | omit
}.
-type retrieve_params() :: #{model_id := binary()}.
-type list_options() :: anthropic_resource_request:batch_list_options().
-type retrieve_options() :: anthropic_resource_request:batch_id_options().
-type list_result() :: anthropic_http:dispatch_result() | {ok, anthropic_page:page()}.

-doc "List models with client defaults and return the decoded response object.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc """
List models with cursor and lifecycle filters. Omitted filters use service
defaults. Explicit query overrides replace all named entries of the same
key. The page representation preserves request options on continuation.
""".
-spec list(anthropic_client:client(), list_params(), list_options()) -> list_result().
list(Client, Params, Options) when is_map(Params) ->
    list_resource(Client, Params, Options, <<"ModelListParams">>);
list(_, _, _) ->
    {error, {invalid_option, query}}.

-doc "Dispatch the shared Models list using the stable or beta query descriptor.".
-spec list_resource(
    anthropic_client:client(), list_params(), list_options(), anthropic_schema:descriptor_id()
) -> list_result().
list_resource(Client, Params, Options, Descriptor) ->
    case anthropic_resource_request:query_fields(Descriptor, Params) of
        {ok, Query} ->
            Target = #{
                method => get,
                path => <<"/v1/models">>,
                mode => parsed,
                response_descriptor => list_response(Descriptor),
                query => Query
            },
            anthropic_resource_request:dispatch(Client, Target, none, Options, cursor);
        {error, _} = Error ->
            Error
    end.

-doc "Choose the page descriptor corresponding to stable or beta model inventory.".
-spec list_response(anthropic_schema:descriptor_id()) -> anthropic_schema:descriptor_id().
list_response(<<"Beta.ModelListParams">>) -> <<"Wire.BetaListResponse_ModelInfo_">>;
list_response(_) -> <<"Wire.ListResponse_ModelInfo_">>.

-doc "Retrieve one model or resolve a model alias with the client defaults.".
-spec retrieve(anthropic_client:client(), retrieve_params()) -> anthropic_http:dispatch_result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc """
Retrieve one model with optional workspace and response mode. The identifier
is encoded as one URI segment; an invalid identifier fails before dispatch.
""".
-spec retrieve(anthropic_client:client(), retrieve_params(), retrieve_options()) ->
    anthropic_http:dispatch_result().
retrieve(Client, #{model_id := Id}, Options) ->
    retrieve_resource(Client, Id, Options, <<"ModelInfo">>);
retrieve(_, _, _) ->
    {error, {invalid_option, model_id}}.

-doc false.
-spec retrieve_resource(
    anthropic_client:client(),
    binary(),
    retrieve_options(),
    anthropic_schema:descriptor_id()
) -> anthropic_http:dispatch_result().
retrieve_resource(Client, Id, Options, Descriptor) ->
    case anthropic_path:path_template(<<"/v1/models/{model_id}">>, #{model_id => Id}) of
        {ok, Path} ->
            anthropic_resource_request:dispatch(
                Client,
                #{method => get, path => Path, mode => parsed, response_descriptor => Descriptor},
                none,
                Options,
                none
            );
        {error, _} = Error ->
            Error
    end.
