%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_memory_stores_memory_versions).

-moduledoc "Inspect and redact historical versions of beta memory records.".

-export([redact/2, redact/3, retrieve/2, retrieve/3, list/2, list/3]).
-export_type([redact_params/0, retrieve_params/0, list_params/0]).

-type redact_params() :: #{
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
    api_key_id => binary() | omit,
    created_at_gte => binary() | omit,
    created_at_lte => binary() | omit,
    limit => -2147483648..2147483647 | omit,
    memory_id => binary() | omit,
    operation => binary() | omit,
    page => binary() | omit,
    service_account_id => binary() | omit,
    session_id => binary() | omit,
    view => binary() | omit,
    betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "Redact a historical memory version with default client options.".
-spec redact(anthropic_client:client(), redact_params()) -> result().
redact(Client, Params) ->
    redact(Client, Params, #{}).

-doc "Redact a historical memory version and return the requested response representation.".
-spec redact(
    anthropic_client:client(), redact_params(), anthropic_resource_request:batch_id_options()
) -> result().
redact(
    Client,
    #{memory_store_id := MemoryStoreId, memory_version_id := MemoryVersionId} = Params,
    Options
) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaManagedAgentsMemoryVersion">>,
        required_beta => <<"agent-memory-2026-07-22">>,
        template =>
            <<"/v1/memory_stores/{memory_store_id}/memory_versions/{memory_version_id}/redact">>,
        method => post
    },
    Input = #{
        bindings => #{memory_store_id => MemoryStoreId, memory_version_id => MemoryVersionId},
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
redact(_, _, _) ->
    {error, {invalid_option, memory_version_id}}.

-doc "Retrieve one version with the chosen service view with default client options.".
-spec retrieve(anthropic_client:client(), retrieve_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve one version with the chosen service view and return the requested response representation.".
-spec retrieve(
    anthropic_client:client(), retrieve_params(), anthropic_resource_request:batch_id_options()
) -> result().
retrieve(
    Client,
    #{memory_store_id := MemoryStoreId, memory_version_id := MemoryVersionId} = Params,
    Options
) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaManagedAgentsMemoryVersion">>,
        required_beta => <<"agent-memory-2026-07-22">>,
        template => <<"/v1/memory_stores/{memory_store_id}/memory_versions/{memory_version_id}">>,
        method => get,
        query_descriptor => <<"MemoryVersionRetrieveParams">>
    },
    Input = #{
        bindings => #{memory_store_id => MemoryStoreId, memory_version_id => MemoryVersionId},
        query_params => maps:with([view], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
retrieve(_, _, _) ->
    {error, {invalid_option, memory_version_id}}.

-doc "List memory versions by record, author, operation or cursor with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List memory versions by record, author, operation or cursor and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, #{memory_store_id := MemoryStoreId} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"Beta.MemoryStores.Versions.Page">>,
        required_beta => <<"agent-memory-2026-07-22">>,
        template => <<"/v1/memory_stores/{memory_store_id}/memory_versions">>,
        method => get,
        query_descriptor => <<"MemoryVersionListParams">>,
        page => page_cursor
    },
    Input = #{
        bindings => #{memory_store_id => MemoryStoreId},
        query_params => maps:with(
            [
                api_key_id,
                created_at_gte,
                created_at_lte,
                limit,
                memory_id,
                operation,
                page,
                service_account_id,
                session_id,
                view
            ],
            Params
        ),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list(_, _, _) ->
    {error, {invalid_option, memory_store_id}}.
