%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_messages_batches).

-moduledoc """
Manage beta Message Batches through the shared Client dispatcher. The results
call retrieves metadata first and applies extra query and headers to the
download. Both hops share one total deadline and results URLs must meet the
Client's same-origin policy.
""".

-export([create/2, create/3, list/2, list/3, retrieve/2, retrieve/3]).
-export([delete/2, delete/3, cancel/2, cancel/3, results/2, results/3]).
-export_type([create_params/0, list_params/0, id_params/0]).

-type batch_request() :: #{
    custom_id := binary(), params := anthropic_client_beta_messages:create_params()
}.
-type create_params() :: #{requests := [batch_request(), ...], betas => [binary()] | omit}.
-type list_params() :: #{
    after_id => binary() | omit,
    before_id => binary() | omit,
    limit => 1..1000 | omit,
    betas => [binary()] | omit
}.
-type id_params() :: #{message_batch_id := binary(), betas => [binary()] | omit}.
-type result() :: anthropic_client_messages_batches:result().
-type create_options() :: anthropic_resource_request:batch_create_options().
-type list_options() :: anthropic_resource_request:batch_list_options().
-type id_options() :: anthropic_resource_request:batch_id_options().

-doc "Create a beta batch using default client options.".
-spec create(anthropic_client:client(), create_params()) -> result().
create(Client, Params) ->
    create(Client, Params, #{}).

-doc "Prepare nested beta Messages once and dispatch the batch upload.".
-spec create(anthropic_client:client(), create_params(), create_options()) -> result().
create(Client, #{requests := [_ | _] = Requests} = Params, Options) when is_list(Requests) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            Payload = (maps:remove(betas, Params))#{
                requests := lists:map(fun message_wire/1, Requests)
            },
            anthropic_client_messages_batches:create_resource(
                Client, Payload, Resolved, #{
                    request => <<"Beta.Messages.BatchCreateParams">>,
                    response => <<"BetaMessageBatch">>
                }
            );
        {error, _} = Error ->
            Error
    end;
create(_, _, _) ->
    {error, {invalid_option, requests}}.

-doc "Encode beta-specific native union tags in a nested request.".
-spec message_wire(batch_request()) -> batch_request().
message_wire(#{params := Params} = Request) ->
    Request#{params := anthropic_client_beta_messages:wire_params(Params)};
message_wire(Request) ->
    Request.

-doc "List batches using cursor filters with the default request options.".
-spec list(anthropic_client:client(), list_params()) -> result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List batches using cursor filters and return the selected response representation.".
-spec list(anthropic_client:client(), list_params(), list_options()) -> result().
list(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_messages_batches:list_resource(
                Client, maps:remove(betas, Params), maps:remove(extra_json, Resolved), beta
            );
        {error, _} = Error ->
            Error
    end;
list(_, _, _) ->
    {error, {invalid_option, query}}.

-doc "Retrieve a batch by ID with the default request options.".
-spec retrieve(anthropic_client:client(), id_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve a batch by ID and return the selected response representation.".
-spec retrieve(anthropic_client:client(), id_params(), id_options()) -> result().
retrieve(Client, #{message_batch_id := Id} = Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_messages_batches:member_resource(
                Client, Id, maps:remove(extra_json, Resolved), #{method => get, namespace => beta}
            );
        {error, _} = Error ->
            Error
    end;
retrieve(_, _, _) ->
    {error, {invalid_option, message_batch_id}}.

-doc "Cancel a batch by ID with the default request options.".
-spec cancel(anthropic_client:client(), id_params()) -> result().
cancel(Client, Params) ->
    cancel(Client, Params, #{}).

-doc "Cancel a batch by ID and return the selected response representation.".
-spec cancel(anthropic_client:client(), id_params(), id_options()) -> result().
cancel(Client, #{message_batch_id := Id} = Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_messages_batches:member_resource(
                Client, Id, Resolved, #{method => post, namespace => beta}
            );
        {error, _} = Error ->
            Error
    end;
cancel(_, _, _) ->
    {error, {invalid_option, message_batch_id}}.

-doc "Delete an ended batch with the default request options.".
-spec delete(anthropic_client:client(), id_params()) -> result().
delete(Client, Params) ->
    delete(Client, Params, #{}).

-doc "Delete an ended batch and return the selected response representation.".
-spec delete(anthropic_client:client(), id_params(), id_options()) -> result().
delete(Client, #{message_batch_id := Id} = Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_messages_batches:member_resource(
                Client, Id, Resolved, #{method => delete, namespace => beta}
            );
        {error, _} = Error ->
            Error
    end;
delete(_, _, _) ->
    {error, {invalid_option, message_batch_id}}.

-doc "Download the results of an ended batch with the default request options.".
-spec results(anthropic_client:client(), id_params()) -> result().
results(Client, Params) ->
    results(Client, Params, #{}).

-doc "Download the results of an ended batch and return the selected response representation.".
-spec results(anthropic_client:client(), id_params(), id_options()) -> result().
results(Client, #{message_batch_id := Id} = Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_messages_batches:results_resource(
                Client, Id, maps:remove(extra_json, Resolved), beta
            );
        {error, _} = Error ->
            Error
    end;
results(_, _, _) ->
    {error, {invalid_option, message_batch_id}}.
