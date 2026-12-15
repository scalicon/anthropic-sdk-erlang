%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT

-module(anthropic_client_files).

-moduledoc """
List, upload, retrieve metadata for, download, and delete files. File uploads
reuse the generic multipart source lifecycle. Downloads preserve original bytes.
""".

-export([list/2, list/3, retrieve_metadata/2, retrieve_metadata/3, delete/2, delete/3]).
-export([download/2, download/3, upload/2, upload/3]).
-export([list_resource/4, download_resource/4, download_target/3]).
-export_type([list_params/0, file_params/0, upload_params/0, upload_file/0, download_result/0]).

-type list_params() :: #{
    ids => [binary()] | null | omit, limit => 1..1000 | omit, page => binary() | null | omit
}.
-type file_params() :: #{file_id := binary()}.
-type upload_file() :: #{
    source := anthropic_multipart:source(), filename => binary(), content_type => binary()
}.
-type upload_params() :: #{file := upload_file(), expires_in_seconds => 3600..7776000 | omit}.
-type options() :: anthropic_resource_request:batch_id_options().
-type list_options() :: anthropic_resource_request:batch_list_options().
-type response() :: anthropic_http:dispatch_result().
-type download_result() ::
    response() | {ok, binary() | #{value := binary(), metadata := anthropic_http:metadata()}}.

-doc "List files with default request options.".
-spec list(anthropic_client:client(), list_params()) -> response() | {ok, anthropic_page:page()}.
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List files using the service's opaque page cursor or an explicit ID filter.".
-spec list(anthropic_client:client(), list_params(), list_options()) ->
    response() | {ok, anthropic_page:page()}.
list(Client, Params, Options) ->
    list_resource(Client, Params, Options, <<"FileListParams">>).

-doc false.
-spec list_resource(
    anthropic_client:client(), list_params(), list_options(), anthropic_schema:descriptor_id()
) -> response() | {ok, anthropic_page:page()}.
list_resource(Client, Params, Options, Descriptor) ->
    case anthropic_resource_request:query_fields(Descriptor, Params) of
        {ok, Query} ->
            Target = #{method => get, path => <<"/v1/files">>, mode => parsed, query => Query},
            anthropic_resource_request:dispatch(Client, Target, none, Options, page_cursor);
        {error, _} = Error ->
            Error
    end.

-doc "Get a file's metadata without downloading its contents.".
-spec retrieve_metadata(anthropic_client:client(), file_params()) -> response().
retrieve_metadata(Client, Params) ->
    retrieve_metadata(Client, Params, #{}).

-doc "Get metadata with explicit request options; invalid IDs fail before dispatch.".
-spec retrieve_metadata(anthropic_client:client(), file_params(), options()) -> response().
retrieve_metadata(Client, Params, Options) ->
    file_request(Client, Params, Options, get).

-doc "Delete a file using default request options.".
-spec delete(anthropic_client:client(), file_params()) -> response().
delete(Client, Params) ->
    delete(Client, Params, #{}).

-doc "Delete a file and return the API deletion result in the selected representation.".
-spec delete(anthropic_client:client(), file_params(), options()) -> response().
delete(Client, Params, Options) ->
    file_request(Client, Params, Options, delete).

-doc "Download a file as buffered bytes with default request options.".
-spec download(anthropic_client:client(), file_params()) -> download_result().
download(Client, Params) ->
    download(Client, Params, #{}).

-doc """
Download a file without interpreting its bytes as text or JSON. Explicit raw
and lazy modes expose the usual response and body types instead.
""".
-spec download(anthropic_client:client(), file_params(), options()) -> download_result().
download(Client, #{file_id := Id}, Options) when is_map(Options) ->
    download_resource(Client, <<"/v1/files/{file_id}/content">>, #{file_id => Id}, Options);
download(_, _, _) ->
    {error, {invalid_option, file_id}}.

-doc false.
-spec download_resource(
    anthropic_client:client(), binary(), anthropic_path:bindings(), options()
) -> download_result().
download_resource(Client, Template, Bindings, Options) when is_map(Options) ->
    case anthropic_path:path_template(Template, Bindings) of
        {ok, Path} ->
            download_target(Client, #{method => get, path => Path, mode => raw}, Options);
        {error, _} = Error ->
            Error
    end;
download_resource(_, _, _, _) ->
    {error, {invalid_option, resource_options}}.

-doc false.
-spec download_target(anthropic_client:client(), anthropic_resource_request:target(), options()) ->
    download_result().
download_target(Client, Target, Options) ->
    Headers = [#{name => <<"accept">>, value => <<"application/binary">>}],
    download_mode(Client, Target#{headers => Headers}, Options, maps:get(mode, Options, parsed)).

-doc "Upload a file with default client options.".
-spec upload(anthropic_client:client(), upload_params()) -> response().
upload(Client, Params) ->
    upload(Client, Params, #{}).

-doc """
Upload one file from a byte, file or producer source. The SDK manages multipart
ownership and applies extra form fields after the optional expiration field.
""".
-spec upload(anthropic_client:client(), upload_params(), options()) -> response().
upload(Client, #{file := #{source := _} = File} = Params, Options) when is_map(Options) ->
    Expiry = maps:get(expires_in_seconds, Params, omit),
    case maps:get(extra_json, Options, #{}) of
        Extra when is_map(Extra) ->
            Fields = maps:merge(#{<<"expires_in_seconds">> => Expiry}, Extra),
            upload_parts(Client, File, Fields, Options);
        _ ->
            {error, {invalid_option, extra_json}}
    end;
upload(_, _, _) ->
    {error, {invalid_option, file}}.

-doc "Validate the expiration field and hand off the complete set of multipart descriptors.".
-spec upload_parts(
    anthropic_client:client(),
    upload_file(),
    #{binary() => json:decode_value() | omit},
    options()
) -> response().
upload_parts(Client, File, Fields, Options) ->
    case maps:get(<<"expires_in_seconds">>, Fields) of
        Expiry when Expiry =:= omit; is_integer(Expiry), Expiry >= 3600, Expiry =< 7776000 ->
            Form = anthropic_resource_request:form_parts(Fields),
            Part = File#{name => <<"file">>},
            Target = #{method => post, path => <<"/v1/files">>, mode => parsed},
            anthropic_resource_request:dispatch(
                Client, Target, #{multipart => Form ++ [Part]}, Options, none
            );
        _ ->
            {error, {invalid_option, expires_in_seconds}}
    end.

-doc "Resolve a shared Files member URI and dispatch the selected method.".
-spec file_request(anthropic_client:client(), file_params(), options(), get | delete) -> response().
file_request(Client, #{file_id := Id}, Options, Method) ->
    case anthropic_path:path_template(<<"/v1/files/{file_id}">>, #{file_id => Id}) of
        {ok, Path} ->
            Target = #{method => Method, path => Path, mode => parsed},
            anthropic_resource_request:dispatch(Client, Target, none, Options, none);
        {error, _} = Error ->
            Error
    end;
file_request(_, _, _, _) ->
    {error, {invalid_option, file_id}}.

-doc "Use the same bounded raw response path for the native buffered binary result.".
-spec download_mode(
    anthropic_client:client(),
    anthropic_resource_request:target(),
    options(),
    anthropic_resource_request:mode()
) -> download_result().
download_mode(Client, Target, Options, Mode) when Mode =:= parsed; Mode =:= with_metadata ->
    case anthropic_resource_request:dispatch(Client, Target, none, Options#{mode => raw}, none) of
        {ok, Raw} when Mode =:= parsed ->
            {ok, anthropic_response:body(Raw)};
        {ok, Raw} ->
            {ok, #{
                value => anthropic_response:body(Raw), metadata => anthropic_response:metadata(Raw)
            }};
        {error, _} = Error ->
            Error
    end;
download_mode(Client, Target, Options, _) ->
    anthropic_resource_request:dispatch(Client, Target, none, Options, none).
