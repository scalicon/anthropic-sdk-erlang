%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_vaults).

-moduledoc "Create and manage beta vaults for managed agents.".

-export([archive/2, archive/3, create/2, create/3, delete/2, delete/3]).
-export([list/2, list/3, retrieve/2, retrieve/3, update/2, update/3]).
-export_type([id_params/0, create_params/0, list_params/0, update_params/0]).

-type id_params() :: #{vault_id := binary(), betas => [binary()] | omit}.
-type create_params() :: #{
    display_name := binary(), metadata => #{binary() => binary()} | omit, betas => [binary()] | omit
}.
-type update_params() :: #{
    vault_id := binary(),
    display_name => binary() | null | omit,
    metadata => #{binary() => binary() | null} | null | omit,
    betas => [binary()] | omit
}.
-type list_params() :: #{
    include_archived => boolean() | omit,
    limit => -2147483648..2147483647 | omit,
    page => binary() | omit,
    betas => [binary()] | omit
}.
-type options() :: anthropic_resource_request:batch_id_options().
-type list_options() :: anthropic_resource_request:batch_list_options().
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-define(COLLECTION, <<"/v1/vaults">>).
-define(MEMBER, <<"/v1/vaults/{vault_id}">>).

-doc "Archive a beta vault with default request options.".
-spec archive(anthropic_client:client(), id_params()) -> result().
archive(Client, Params) ->
    archive(Client, Params, #{}).

-doc "Archive a beta vault and return the selected representation.".
-spec archive(anthropic_client:client(), id_params(), options()) -> result().
archive(Client, #{vault_id := Id} = Params, Options) when is_map(Params) ->
    case
        anthropic_resource_request:with_betas(
            maps:get(betas, Params, omit), <<"managed-agents-2026-04-01">>, Options
        )
    of
        {ok, Resolved} ->
            Target = #{
                method => post,
                template => <<"/v1/vaults/{vault_id}/archive">>,
                response_descriptor => <<"BetaManagedAgentsVault">>
            },
            anthropic_resource_request:member(Client, Target, #{vault_id => Id}, none, Resolved);
        {error, _} = Error ->
            Error
    end;
archive(_, _, _) ->
    {error, {invalid_option, vault_id}}.

-doc "Create a named beta vault with default request options.".
-spec create(anthropic_client:client(), create_params()) -> result().
create(Client, Params) ->
    create(Client, Params, #{}).

-doc "Create a named beta vault and return the selected representation.".
-spec create(anthropic_client:client(), create_params(), options()) -> result().
create(Client, #{display_name := _} = Params, Options) when is_map(Params) ->
    case
        anthropic_resource_request:with_betas(
            maps:get(betas, Params, omit), <<"managed-agents-2026-04-01">>, Options
        )
    of
        {ok, Resolved} ->
            Target = #{
                method => post,
                path => ?COLLECTION,
                mode => parsed,
                descriptor => <<"VaultCreateParams">>,
                response_descriptor => <<"BetaManagedAgentsVault">>
            },
            anthropic_resource_request:dispatch(
                Client, Target, maps:remove(betas, Params), Resolved, none
            );
        {error, _} = Error ->
            Error
    end;
create(_, _, _) ->
    {error, {invalid_option, display_name}}.

-doc "Delete a beta vault with default request options.".
-spec delete(anthropic_client:client(), id_params()) -> result().
delete(Client, Params) ->
    delete(Client, Params, #{}).

-doc "Delete a beta vault and return the selected representation.".
-spec delete(anthropic_client:client(), id_params(), options()) -> result().
delete(Client, #{vault_id := Id} = Params, Options) when is_map(Params) ->
    case
        anthropic_resource_request:with_betas(
            maps:get(betas, Params, omit), <<"managed-agents-2026-04-01">>, Options
        )
    of
        {ok, Resolved} ->
            Target = #{
                method => delete,
                template => ?MEMBER,
                response_descriptor => <<"BetaManagedAgentsDeletedVault">>
            },
            anthropic_resource_request:member(Client, Target, #{vault_id => Id}, none, Resolved);
        {error, _} = Error ->
            Error
    end;
delete(_, _, _) ->
    {error, {invalid_option, vault_id}}.

-doc "List beta vaults with optional archived items with default request options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List beta vaults with optional archived items and return the selected representation.".
-spec list(anthropic_client:client(), list_params(), list_options()) -> list_result().
list(Client, Params, Options) when is_map(Params) ->
    case
        anthropic_resource_request:with_betas(
            maps:get(betas, Params, omit), <<"managed-agents-2026-04-01">>, Options
        )
    of
        {ok, Resolved} ->
            Target = #{
                path => ?COLLECTION,
                query_descriptor => <<"VaultListParams">>,
                page => page_cursor,
                response_descriptor => <<"Beta.Vaults.Page">>
            },
            anthropic_resource_request:list_endpoint(
                Client, Target, maps:remove(betas, Params), Resolved
            );
        {error, _} = Error ->
            Error
    end;
list(_, _, _) ->
    {error, {invalid_option, query}}.

-doc "Retrieve beta vault metadata with default request options.".
-spec retrieve(anthropic_client:client(), id_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve beta vault metadata and return the selected representation.".
-spec retrieve(anthropic_client:client(), id_params(), options()) -> result().
retrieve(Client, #{vault_id := Id} = Params, Options) when is_map(Params) ->
    case
        anthropic_resource_request:with_betas(
            maps:get(betas, Params, omit), <<"managed-agents-2026-04-01">>, Options
        )
    of
        {ok, Resolved} ->
            Target = #{
                method => get,
                template => ?MEMBER,
                response_descriptor => <<"BetaManagedAgentsVault">>
            },
            anthropic_resource_request:member(Client, Target, #{vault_id => Id}, none, Resolved);
        {error, _} = Error ->
            Error
    end;
retrieve(_, _, _) ->
    {error, {invalid_option, vault_id}}.

-doc "Update metadata or the display name of a beta vault with default request options.".
-spec update(anthropic_client:client(), update_params()) -> result().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Update metadata or the display name of a beta vault and return the selected representation.".
-spec update(anthropic_client:client(), update_params(), options()) -> result().
update(Client, #{vault_id := Id} = Params, Options) when is_map(Params) ->
    case
        anthropic_resource_request:with_betas(
            maps:get(betas, Params, omit), <<"managed-agents-2026-04-01">>, Options
        )
    of
        {ok, Resolved} ->
            Target = #{
                method => post,
                template => ?MEMBER,
                descriptor => <<"VaultUpdateParams">>,
                response_descriptor => <<"BetaManagedAgentsVault">>
            },
            Body = maps:without([vault_id, betas], Params),
            anthropic_resource_request:member(Client, Target, #{vault_id => Id}, Body, Resolved);
        {error, _} = Error ->
            Error
    end;
update(_, _, _) ->
    {error, {invalid_option, vault_id}}.
