%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_files).

-moduledoc """
Beta Files uses the same multipart, binary download and cursor mechanisms as
stable Files. Beta flags become headers and scope_id is a list filter.
""".

-export([list/2, list/3, retrieve_metadata/2, retrieve_metadata/3, delete/2, delete/3]).
-export([download/2, download/3, upload/2, upload/3]).
-export_type([list_params/0, file_params/0, upload_params/0]).

-type list_params() :: #{
    ids => [binary()] | null | omit,
    limit => 1..1000 | omit,
    page => binary() | null | omit,
    scope_id => binary() | omit,
    betas => [binary()] | omit
}.
-type file_params() :: #{file_id := binary(), betas => [binary()] | omit}.
-type upload_params() :: #{
    file := anthropic_client_files:upload_file(),
    expires_in_seconds => 3600..7776000 | omit,
    betas => [binary()] | omit
}.
-type list_options() :: anthropic_resource_request:batch_list_options().
-type options() :: anthropic_resource_request:batch_id_options().
-type response() :: anthropic_http:dispatch_result().
-type list_result() :: response() | {ok, anthropic_page:page()}.
-type download_result() :: anthropic_client_files:download_result().

-doc "List beta files with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List beta files by IDs, scope or opaque page cursor.".
-spec list(anthropic_client:client(), list_params(), list_options()) -> list_result().
list(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_files:list_resource(
                Client, maps:remove(betas, Params), Resolved, #{
                    query => <<"Beta.FileListParams">>, response => <<"Beta.Files.MetadataPage">>
                }
            );
        {error, _} = Error ->
            Error
    end;
list(_, _, _) ->
    {error, {invalid_option, query}}.

-doc "Retrieve beta file metadata with default client options.".
-spec retrieve_metadata(anthropic_client:client(), file_params()) -> response().
retrieve_metadata(Client, Params) ->
    retrieve_metadata(Client, Params, #{}).

-doc "Preserve request header overrides and return the chosen response mode.".
-spec retrieve_metadata(anthropic_client:client(), file_params(), options()) -> response().
retrieve_metadata(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_files:file_request(Client, maps:remove(betas, Params), Resolved, #{
                method => get, descriptor => <<"BetaFileMetadata">>
            });
        {error, _} = Error ->
            Error
    end;
retrieve_metadata(_, _, _) ->
    {error, {invalid_option, file_id}}.

-doc "Delete a beta file with default client options.".
-spec delete(anthropic_client:client(), file_params()) -> response().
delete(Client, Params) ->
    delete(Client, Params, #{}).

-doc "Encode the identifier as one path segment and return the deletion result.".
-spec delete(anthropic_client:client(), file_params(), options()) -> response().
delete(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_files:file_request(Client, maps:remove(betas, Params), Resolved, #{
                method => delete, descriptor => <<"BetaDeletedFile">>
            });
        {error, _} = Error ->
            Error
    end;
delete(_, _, _) ->
    {error, {invalid_option, file_id}}.

-doc "Download a beta file with default client options.".
-spec download(anthropic_client:client(), file_params()) -> download_result().
download(Client, Params) ->
    download(Client, Params, #{}).

-doc "Return buffered bytes or expose a raw response or caller-owned Body.".
-spec download(anthropic_client:client(), file_params(), options()) -> download_result().
download(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_files:download(Client, maps:remove(betas, Params), Resolved);
        {error, _} = Error ->
            Error
    end;
download(_, _, _) ->
    {error, {invalid_option, file_id}}.

-doc "Upload a beta file with default client options.".
-spec upload(anthropic_client:client(), upload_params()) -> response().
upload(Client, Params) ->
    upload(Client, Params, #{}).

-doc "Use the shared bounded multipart source lifecycle and optional expiration field.".
-spec upload(anthropic_client:client(), upload_params(), options()) -> response().
upload(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_files:upload_resource(
                Client, maps:remove(betas, Params), Resolved, <<"BetaFileMetadata">>
            );
        {error, _} = Error ->
            Error
    end;
upload(_, _, _) ->
    {error, {invalid_option, file}}.
