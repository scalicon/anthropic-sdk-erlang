%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_organization_api_keys).

-moduledoc "List, retrieve and update API key records using the authenticated organization client.".

-export([list/2, list/3, retrieve/2, retrieve/3, update/2, update/3]).
-export([list_resource/4, retrieve_resource/4, update_resource/4]).
-export_type([list_params/0, retrieve_params/0, update_params/0]).

-type list_params() :: #{
    after_id => binary() | omit,
    before_id => binary() | omit,
    created_by_user_id => binary() | null | omit,
    limit => 1..1000 | omit,
    status => binary() | null | omit,
    workspace_id => binary() | null | omit
}.
-type retrieve_params() :: #{api_key_id := binary()}.
-type update_params() :: #{
    api_key_id := binary(), name => binary() | null | omit, status => binary() | null | omit
}.
-type options() :: anthropic_resource_request:batch_id_options().
-type list_options() :: anthropic_resource_request:batch_list_options().
-type result() :: anthropic_http:dispatch_result().

-doc "List key records with default client options.".
-spec list(anthropic_client:client(), list_params()) -> result() | {ok, anthropic_page:page()}.
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List organization API keys with optional filters and cursor continuation.".
-spec list(anthropic_client:client(), list_params(), list_options()) ->
    result() | {ok, anthropic_page:page()}.
list(Client, Params, Options) ->
    list_resource(Client, Params, Options, <<"Organization.APIKeys.Page">>).

-doc "List API keys using the page model of the calling namespace.".
-spec list_resource(
    anthropic_client:client(),
    list_params(),
    list_options(),
    anthropic_schema:descriptor_id()
) -> result() | {ok, anthropic_page:page()}.
list_resource(Client, Params, Options, Descriptor) ->
    case anthropic_resource_request:query_fields(<<"Organization.APIKeyListParams">>, Params) of
        {ok, Query} ->
            Target = #{
                method => get,
                path => <<"/v1/organizations/api_keys">>,
                mode => parsed,
                query => Query,
                response_descriptor => Descriptor
            },
            anthropic_resource_request:dispatch(Client, Target, none, Options, cursor);
        {error, _} = Error ->
            Error
    end.

-doc "Retrieve an API key record with client defaults.".
-spec retrieve(anthropic_client:client(), retrieve_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve a key record by its ID without changing the client credentials.".
-spec retrieve(anthropic_client:client(), retrieve_params(), options()) -> result().
retrieve(Client, Params, Options) ->
    retrieve_resource(Client, Params, Options, <<"APIKey">>).

-doc "Retrieve a record and validate with the selected namespace's model.".
-spec retrieve_resource(
    anthropic_client:client(),
    retrieve_params(),
    options(),
    anthropic_schema:descriptor_id()
) -> result().
retrieve_resource(Client, #{api_key_id := Id}, Options, Descriptor) ->
    Target = #{
        method => get,
        template => <<"/v1/organizations/api_keys/{api_key_id}">>,
        response_descriptor => Descriptor
    },
    anthropic_resource_request:member(Client, Target, #{api_key_id => Id}, none, Options);
retrieve_resource(_, _, _, _) ->
    {error, {invalid_option, api_key_id}}.

-doc "Update a key record with default request options.".
-spec update(anthropic_client:client(), update_params()) -> result().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Update the name or status of an API key record using explicit request options.".
-spec update(anthropic_client:client(), update_params(), options()) -> result().
update(Client, Params, Options) ->
    update_resource(Client, Params, Options, <<"APIKey">>).

-doc "Update a record and validate the reply with the selected namespace's model.".
-spec update_resource(
    anthropic_client:client(),
    update_params(),
    options(),
    anthropic_schema:descriptor_id()
) -> result().
update_resource(Client, #{api_key_id := Id} = Params, Options, Descriptor) ->
    Target = #{
        method => post,
        template => <<"/v1/organizations/api_keys/{api_key_id}">>,
        descriptor => <<"Organization.APIKeyUpdateParams">>,
        response_descriptor => Descriptor
    },
    Body = maps:remove(api_key_id, Params),
    anthropic_resource_request:member(Client, Target, #{api_key_id => Id}, Body, Options);
update_resource(_, _, _, _) ->
    {error, {invalid_option, api_key_id}}.
