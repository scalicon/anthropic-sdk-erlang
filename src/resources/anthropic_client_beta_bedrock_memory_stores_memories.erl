%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_bedrock_memory_stores_memories).

-moduledoc "Manipulate memory records through Bedrock control-plane paths.".

-export([
    create/2, create/3,
    delete/2, delete/3,
    list/2, list/3,
    retrieve/2, retrieve/3,
    update/2, update/3
]).
-export_type([create_params/0, delete_params/0, list_params/0, retrieve_params/0, update_params/0]).

-type int32() :: -2147483648..2147483647.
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
-type update_params() :: #{
    memory_store_id := binary(),
    memory_id := binary(),
    view => binary() | omit,
    content => binary() | null | omit,
    path => binary() | null | omit,
    precondition => #{type := binary(), content_sha256 => binary() | omit} | omit,
    betas => [binary()] | omit
}.
-type list_params() :: #{
    memory_store_id := binary(),
    depth => int32() | omit,
    limit => int32() | omit,
    page => binary() | omit,
    path_prefix => binary() | omit,
    view => binary() | omit,
    betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "Create a memory record with nullable content with default client options.".
-spec create(anthropic_client:client(), create_params()) -> result().
create(Client, Params) ->
    create(Client, Params, #{}).

-doc "Create a memory record with nullable content and return the requested response representation.".
-spec create(
    anthropic_client:client(), create_params(), anthropic_resource_request:batch_id_options()
) -> result().
create(Client, #{memory_store_id := MemoryStoreId, content := _, path := _} = Params, Options) when
    is_map(Params)
->
    Target = #{
        response_descriptor => <<"BetaManagedAgentsMemory">>,
        template => <<"/v1/memory_stores/{memory_store_id}/memories">>,
        method => post,
        body_descriptor => <<"BedrockMemoryCreateParams">>,
        query_descriptor => <<"BedrockMemoryCreateParams">>,
        required_beta => <<"managed-agents-2026-04-01">>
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

-doc "Delete the record with an optional expected digest with default client options.".
-spec delete(anthropic_client:client(), delete_params()) -> result().
delete(Client, Params) ->
    delete(Client, Params, #{}).

-doc "Delete the record with an optional expected digest and return the requested response representation.".
-spec delete(
    anthropic_client:client(), delete_params(), anthropic_resource_request:batch_id_options()
) -> result().
delete(Client, #{memory_store_id := MemoryStoreId, memory_id := MemoryId} = Params, Options) when
    is_map(Params)
->
    Target = #{
        response_descriptor => <<"BetaManagedAgentsDeletedMemory">>,
        template => <<"/v1/memory_stores/{memory_store_id}/memories/{memory_id}">>,
        method => delete,
        query_descriptor => <<"BedrockMemoryDeleteParams">>,
        required_beta => <<"managed-agents-2026-04-01">>
    },
    Input = #{
        bindings => #{memory_store_id => MemoryStoreId, memory_id => MemoryId},
        query_params => maps:with([expected_content_sha256], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
delete(_, _, _) ->
    {error, {invalid_option, memory_id}}.

-doc "List memory records by prefix, view and depth with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List memory records by prefix, view and depth and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, #{memory_store_id := MemoryStoreId} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"Beta.MemoryStores.Memories.Page">>,
        template => <<"/v1/memory_stores/{memory_store_id}/memories">>,
        method => get,
        query_descriptor => <<"BedrockMemoryListParams">>,
        required_beta => <<"managed-agents-2026-04-01">>,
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

-doc "Retrieve a memory record and selected view with default client options.".
-spec retrieve(anthropic_client:client(), retrieve_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve a memory record and selected view and return the requested response representation.".
-spec retrieve(
    anthropic_client:client(), retrieve_params(), anthropic_resource_request:batch_id_options()
) -> result().
retrieve(Client, #{memory_store_id := MemoryStoreId, memory_id := MemoryId} = Params, Options) when
    is_map(Params)
->
    Target = #{
        response_descriptor => <<"BetaManagedAgentsMemory">>,
        template => <<"/v1/memory_stores/{memory_store_id}/memories/{memory_id}">>,
        method => get,
        query_descriptor => <<"BedrockMemoryRetrieveParams">>,
        required_beta => <<"managed-agents-2026-04-01">>
    },
    Input = #{
        bindings => #{memory_store_id => MemoryStoreId, memory_id => MemoryId},
        query_params => maps:with([view], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
retrieve(_, _, _) ->
    {error, {invalid_option, memory_id}}.

-doc "Update a memory record with an optional content precondition with default client options.".
-spec update(anthropic_client:client(), update_params()) -> result().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Update a memory record with an optional content precondition and return the requested response representation.".
-spec update(
    anthropic_client:client(), update_params(), anthropic_resource_request:batch_id_options()
) -> result().
update(Client, #{memory_store_id := MemoryStoreId, memory_id := MemoryId} = Params, Options) when
    is_map(Params)
->
    Target = #{
        response_descriptor => <<"BetaManagedAgentsMemory">>,
        template => <<"/v1/memory_stores/{memory_store_id}/memories/{memory_id}">>,
        method => post,
        body_descriptor => <<"BedrockMemoryUpdateParams">>,
        query_descriptor => <<"BedrockMemoryUpdateParams">>,
        required_beta => <<"managed-agents-2026-04-01">>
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
