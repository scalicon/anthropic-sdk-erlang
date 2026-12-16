%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_memory_stores_memories).

-moduledoc "Create, list and change records in a beta memory store.".

-export([
    create/2, create/3,
    delete/2, delete/3,
    retrieve/2, retrieve/3,
    update/2, update/3,
    list/2, list/3
]).
-export_type([create_params/0, delete_params/0, retrieve_params/0, update_params/0, list_params/0]).

-type create_params() :: #{
    memory_store_id := binary(),
    content := binary() | null,
    path := binary(),
    view => binary() | omit,
    betas => [binary()] | omit
}.
-type delete_params() :: #{
    memory_store_id := binary(),
    memory_id := binary(),
    expected_content_sha256 => binary() | omit,
    betas => [binary()] | omit
}.
-type retrieve_params() :: #{
    memory_store_id := binary(),
    memory_id := binary(),
    view => binary() | omit,
    betas => [binary()] | omit
}.
-type precondition() :: #{type := binary(), content_sha256 => binary() | omit}.
-type update_params() :: #{
    memory_store_id := binary(),
    memory_id := binary(),
    view => binary() | omit,
    content => binary() | null | omit,
    path => binary() | null | omit,
    precondition => precondition() | omit,
    betas => [binary()] | omit
}.
-type list_params() :: #{
    memory_store_id := binary(),
    depth => integer() | omit,
    limit => -2147483648..2147483647 | omit,
    page => binary() | omit,
    path_prefix => binary() | omit,
    view => binary() | omit,
    betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "Create a memory with content and a service-side path with default client options.".
-spec create(anthropic_client:client(), create_params()) -> result().
create(Client, Params) ->
    create(Client, Params, #{}).

-doc "Create a memory with content and a service-side path and return the requested response representation.".
-spec create(
    anthropic_client:client(), create_params(), anthropic_resource_request:batch_id_options()
) -> result().
create(Client, #{memory_store_id := MemoryStoreId, content := _, path := _} = Params, Options) when
    is_map(Params)
->
    Target = #{
        response_descriptor => <<"BetaManagedAgentsMemory">>,
        required_beta => <<"agent-memory-2026-07-22">>,
        template => <<"/v1/memory_stores/{memory_store_id}/memories">>,
        method => post,
        body_descriptor => <<"MemoryCreateParams">>,
        query_descriptor => <<"MemoryCreateParams">>
    },
    Input = #{
        bindings => #{memory_store_id => MemoryStoreId},
        query_params => maps:with([view], Params),
        body => maps:without([memory_store_id, view, betas], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
create(_, _, _) ->
    {error, {invalid_option, memory_store_id}}.

-doc "Delete a memory with an optional expected content digest with default client options.".
-spec delete(anthropic_client:client(), delete_params()) -> result().
delete(Client, Params) ->
    delete(Client, Params, #{}).

-doc "Delete a memory with an optional expected content digest and return the requested response representation.".
-spec delete(
    anthropic_client:client(), delete_params(), anthropic_resource_request:batch_id_options()
) -> result().
delete(Client, #{memory_store_id := MemoryStoreId, memory_id := MemoryId} = Params, Options) when
    is_map(Params)
->
    Target = #{
        response_descriptor => <<"BetaManagedAgentsDeletedMemory">>,
        required_beta => <<"agent-memory-2026-07-22">>,
        template => <<"/v1/memory_stores/{memory_store_id}/memories/{memory_id}">>,
        method => delete,
        query_descriptor => <<"MemoryDeleteParams">>
    },
    Input = #{
        bindings => #{memory_store_id => MemoryStoreId, memory_id => MemoryId},
        query_params => maps:with([expected_content_sha256], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
delete(_, _, _) ->
    {error, {invalid_option, memory_id}}.

-doc "Retrieve a memory with the selected service view with default client options.".
-spec retrieve(anthropic_client:client(), retrieve_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve a memory with the selected service view and return the requested response representation.".
-spec retrieve(
    anthropic_client:client(), retrieve_params(), anthropic_resource_request:batch_id_options()
) -> result().
retrieve(Client, #{memory_store_id := MemoryStoreId, memory_id := MemoryId} = Params, Options) when
    is_map(Params)
->
    Target = #{
        response_descriptor => <<"BetaManagedAgentsMemory">>,
        required_beta => <<"agent-memory-2026-07-22">>,
        template => <<"/v1/memory_stores/{memory_store_id}/memories/{memory_id}">>,
        method => get,
        query_descriptor => <<"MemoryRetrieveParams">>
    },
    Input = #{
        bindings => #{memory_store_id => MemoryStoreId, memory_id => MemoryId},
        query_params => maps:with([view], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
retrieve(_, _, _) ->
    {error, {invalid_option, memory_id}}.

-doc "Update a memory and apply the optional content precondition with default client options.".
-spec update(anthropic_client:client(), update_params()) -> result().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Update a memory and apply the optional content precondition and return the requested response representation.".
-spec update(
    anthropic_client:client(), update_params(), anthropic_resource_request:batch_id_options()
) -> result().
update(Client, #{memory_store_id := MemoryStoreId, memory_id := MemoryId} = Params, Options) when
    is_map(Params)
->
    Target = #{
        response_descriptor => <<"BetaManagedAgentsMemory">>,
        required_beta => <<"agent-memory-2026-07-22">>,
        template => <<"/v1/memory_stores/{memory_store_id}/memories/{memory_id}">>,
        method => post,
        body_descriptor => <<"MemoryUpdateParams">>,
        query_descriptor => <<"MemoryUpdateParams">>
    },
    Input = #{
        bindings => #{memory_store_id => MemoryStoreId, memory_id => MemoryId},
        query_params => maps:with([view], Params),
        body => maps:without([memory_store_id, memory_id, view, betas], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
update(_, _, _) ->
    {error, {invalid_option, memory_id}}.

-doc "List memory records with path prefix, depth and cursor filters with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List memory records with path prefix, depth and cursor filters and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, #{memory_store_id := MemoryStoreId} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"Beta.MemoryStores.Memories.Page">>,
        required_beta => <<"agent-memory-2026-07-22">>,
        template => <<"/v1/memory_stores/{memory_store_id}/memories">>,
        method => get,
        query_descriptor => <<"MemoryListParams">>,
        page => page_cursor
    },
    Input = #{
        bindings => #{memory_store_id => MemoryStoreId},
        query_params => maps:with([depth, limit, page, path_prefix, view], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list(_, _, _) ->
    {error, {invalid_option, memory_store_id}}.
