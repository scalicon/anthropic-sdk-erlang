%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_bedrock_memory_stores_memory_versions).

-moduledoc "Read and redact historical Bedrock memory records.".

-export([list/2, list/3, redact/2, redact/3, retrieve/2, retrieve/3]).
-export_type([list_params/0, id_params/0, retrieve_params/0]).

-type int32() :: -2147483648..2147483647.
-type id_params() :: #{
    memory_store_id := binary(), memory_version_id := binary(), betas => [binary()] | omit
}.
-type retrieve_params() :: #{
    memory_store_id := binary(),
    memory_version_id := binary(),
    view => binary() | omit,
    betas => [binary()] | omit
}.
-type list_params() :: #{
    memory_store_id := binary(),
    created_at_gte => binary() | omit,
    created_at_lte => binary() | omit,
    created_by_me => boolean() | omit,
    limit => int32() | omit,
    memory_id => binary() | omit,
    operation => binary() | omit,
    page => binary() | omit,
    session_id => binary() | omit,
    session_thread_id => binary() | omit,
    tool_use_id => binary() | omit,
    view => binary() | omit,
    betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "List Bedrock memory versions with filters with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List Bedrock memory versions with filters and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, #{memory_store_id := MemoryStoreId} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"Beta.Bedrock.MemoryStores.Versions.Page">>,
        template => <<"/v1/memory_stores/{memory_store_id}/memory_versions">>,
        method => get,
        query_descriptor => <<"BedrockMemoryVersionListParams">>,
        required_beta => <<"managed-agents-2026-04-01">>,
        page => page_cursor
    },
    Input = #{
        bindings => #{memory_store_id => MemoryStoreId},
        query_params => maps:with(
            [
                created_at_gte,
                created_at_lte,
                created_by_me,
                limit,
                memory_id,
                operation,
                page,
                session_id,
                session_thread_id,
                tool_use_id,
                view
            ],
            Params
        ),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list(_, _, _) ->
    {error, {invalid_option, memory_store_id}}.

-doc "Redact a historical Bedrock memory version with default client options.".
-spec redact(anthropic_client:client(), id_params()) -> result().
redact(Client, Params) ->
    redact(Client, Params, #{}).

-doc "Redact a historical Bedrock memory version and return the requested response representation.".
-spec redact(anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()) ->
    result().
redact(
    Client,
    #{memory_store_id := MemoryStoreId, memory_version_id := MemoryVersionId} = Params,
    Options
) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaManagedAgentsBedrockMemoryVersion">>,
        template =>
            <<"/v1/memory_stores/{memory_store_id}/memory_versions/{memory_version_id}/redact">>,
        method => post,
        required_beta => <<"managed-agents-2026-04-01">>
    },
    Input = #{
        bindings => #{memory_store_id => MemoryStoreId, memory_version_id => MemoryVersionId},
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
redact(_, _, _) ->
    {error, {invalid_option, memory_version_id}}.

-doc "Retrieve a Bedrock memory version with its requested view with default client options.".
-spec retrieve(anthropic_client:client(), retrieve_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve a Bedrock memory version with its requested view and return the requested response representation.".
-spec retrieve(
    anthropic_client:client(), retrieve_params(), anthropic_resource_request:batch_id_options()
) -> result().
retrieve(
    Client,
    #{memory_store_id := MemoryStoreId, memory_version_id := MemoryVersionId} = Params,
    Options
) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaManagedAgentsBedrockMemoryVersion">>,
        template => <<"/v1/memory_stores/{memory_store_id}/memory_versions/{memory_version_id}">>,
        method => get,
        query_descriptor => <<"BedrockMemoryVersionRetrieveParams">>,
        required_beta => <<"managed-agents-2026-04-01">>
    },
    Input = #{
        bindings => #{memory_store_id => MemoryStoreId, memory_version_id => MemoryVersionId},
        query_params => maps:with([view], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
retrieve(_, _, _) ->
    {error, {invalid_option, memory_version_id}}.
