%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_memory_stores).

-moduledoc "Manage beta memory stores and their metadata.".

-export([
    archive/2, archive/3,
    delete/2, delete/3,
    retrieve/2, retrieve/3,
    create/2, create/3,
    update/2, update/3,
    list/2, list/3
]).
-export_type([member_params/0, create_params/0, update_params/0, list_params/0]).

-type member_params() :: #{memory_store_id := binary(), betas => [binary()] | omit}.
-type create_params() :: #{
    name := binary(),
    description => binary() | omit,
    metadata => #{binary() => binary()} | omit,
    betas => [binary()] | omit
}.
-type update_params() :: #{
    memory_store_id := binary(),
    name => binary() | null | omit,
    description => binary() | null | omit,
    metadata => #{binary() => binary() | null} | null | omit,
    betas => [binary()] | omit
}.
-type list_params() :: #{
    created_at_gte => binary() | omit,
    created_at_lte => binary() | omit,
    include_archived => boolean() | omit,
    limit => -2147483648..2147483647 | omit,
    page => binary() | omit,
    betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "Archive a memory store with default client options.".
-spec archive(anthropic_client:client(), member_params()) -> result().
archive(Client, Params) ->
    archive(Client, Params, #{}).

-doc "Archive a memory store and return the requested response representation.".
-spec archive(
    anthropic_client:client(), member_params(), anthropic_resource_request:batch_id_options()
) -> result().
archive(Client, #{memory_store_id := MemoryStoreId} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaManagedAgentsMemoryStore">>,
        required_beta => <<"agent-memory-2026-07-22">>,
        template => <<"/v1/memory_stores/{memory_store_id}/archive">>,
        method => post
    },
    Input = #{
        bindings => #{memory_store_id => MemoryStoreId}, betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
archive(_, _, _) ->
    {error, {invalid_option, memory_store_id}}.

-doc "Delete a memory store with default client options.".
-spec delete(anthropic_client:client(), member_params()) -> result().
delete(Client, Params) ->
    delete(Client, Params, #{}).

-doc "Delete a memory store and return the requested response representation.".
-spec delete(
    anthropic_client:client(), member_params(), anthropic_resource_request:batch_id_options()
) -> result().
delete(Client, #{memory_store_id := MemoryStoreId} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaManagedAgentsDeletedMemoryStore">>,
        required_beta => <<"agent-memory-2026-07-22">>,
        template => <<"/v1/memory_stores/{memory_store_id}">>,
        method => delete
    },
    Input = #{
        bindings => #{memory_store_id => MemoryStoreId}, betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
delete(_, _, _) ->
    {error, {invalid_option, memory_store_id}}.

-doc "Retrieve memory store metadata with default client options.".
-spec retrieve(anthropic_client:client(), member_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve memory store metadata and return the requested response representation.".
-spec retrieve(
    anthropic_client:client(), member_params(), anthropic_resource_request:batch_id_options()
) -> result().
retrieve(Client, #{memory_store_id := MemoryStoreId} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaManagedAgentsMemoryStore">>,
        required_beta => <<"agent-memory-2026-07-22">>,
        template => <<"/v1/memory_stores/{memory_store_id}">>,
        method => get
    },
    Input = #{
        bindings => #{memory_store_id => MemoryStoreId}, betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
retrieve(_, _, _) ->
    {error, {invalid_option, memory_store_id}}.

-doc "Create a named memory store with default client options.".
-spec create(anthropic_client:client(), create_params()) -> result().
create(Client, Params) ->
    create(Client, Params, #{}).

-doc "Create a named memory store and return the requested response representation.".
-spec create(
    anthropic_client:client(), create_params(), anthropic_resource_request:batch_id_options()
) -> result().
create(Client, #{name := _} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaManagedAgentsMemoryStore">>,
        required_beta => <<"agent-memory-2026-07-22">>,
        template => <<"/v1/memory_stores">>,
        method => post,
        body_descriptor => <<"MemoryStoreCreateParams">>
    },
    Input = #{body => maps:without([betas], Params), betas => maps:get(betas, Params, omit)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
create(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Update memory store metadata with default client options.".
-spec update(anthropic_client:client(), update_params()) -> result().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Update memory store metadata and return the requested response representation.".
-spec update(
    anthropic_client:client(), update_params(), anthropic_resource_request:batch_id_options()
) -> result().
update(Client, #{memory_store_id := MemoryStoreId} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaManagedAgentsMemoryStore">>,
        required_beta => <<"agent-memory-2026-07-22">>,
        template => <<"/v1/memory_stores/{memory_store_id}">>,
        method => post,
        body_descriptor => <<"MemoryStoreUpdateParams">>
    },
    Input = #{
        bindings => #{memory_store_id => MemoryStoreId},
        body => maps:without([memory_store_id, betas], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
update(_, _, _) ->
    {error, {invalid_option, memory_store_id}}.

-doc "List memory stores using optional date and archive filters with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List memory stores using optional date and archive filters and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"Beta.MemoryStores.Page">>,
        required_beta => <<"agent-memory-2026-07-22">>,
        template => <<"/v1/memory_stores">>,
        method => get,
        query_descriptor => <<"MemoryStoreListParams">>,
        page => page_cursor
    },
    Input = #{
        query_params => maps:with(
            [created_at_gte, created_at_lte, include_archived, limit, page], Params
        ),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list(_, _, _) ->
    {error, {invalid_option, params}}.
