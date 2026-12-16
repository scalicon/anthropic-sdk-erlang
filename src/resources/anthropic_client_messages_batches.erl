%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_messages_batches).

-moduledoc """
Message Batches API of the Anthropic API, the equivalent of
`client.messages.batches` in the Python SDK.

A batch holds up to 100,000 Messages requests (256 MB at most), each with a
`custom_id` and the `params` of `anthropic_client_messages:create/2`. It is
processed asynchronously within 24 hours. Poll it with `retrieve/2` until
`processing_status` is `<<"ended">>`, then read its results with `results/2`.

Every function takes a client from `anthropic_client:new/1` as its first
argument and returns the JSON body decoded into a map with binary keys.
""".

-export([create/2, retrieve/2, list/1, list/2, delete/2, cancel/2, results/2]).
-export([create/3, retrieve/3, list/3, delete/3, cancel/3, results/3]).
-export([create_resource/4, list_resource/4, member_resource/4, results_resource/4]).

-export_type([
    batch_request/0,
    create_params/0,
    list_params/0,
    options/0,
    batch_create_options/0,
    batch_id_options/0,
    batch_list_options/0,
    batch_results_options/0,
    result/0
]).

-type options() :: anthropic_resource_request:options().
-type batch_create_options() :: anthropic_resource_request:batch_create_options().
-type batch_id_options() :: anthropic_resource_request:batch_id_options().
-type batch_list_options() :: anthropic_resource_request:batch_list_options().
-type batch_results_options() :: anthropic_resource_request:batch_results_options().
-type jsonl_result() :: [json:decode_value()].
-type result() ::
    anthropic_http:dispatch_result()
    | {ok,
        anthropic_page:page()
        | jsonl_result()
        | #{value := jsonl_result(), metadata := anthropic_http:metadata()}}.

-define(BATCH_PATH, "/v1/messages/batches/{message_batch_id}").

-doc """
One request of a batch. `custom_id` is 1 to 64 characters of letters, digits,
`-` and `_`, unique within the batch; it identifies the request in the results.
""".
-type batch_request() :: #{
    custom_id := binary(),
    params := anthropic_client_messages:message_params()
}.

-doc "Params of `create/2`.".
-type create_params() :: #{requests := [batch_request(), ...]}.

-doc "Params of `list/2`, all optional.".
-type list_params() :: #{
    after_id => binary(),
    before_id => binary(),
    limit => 1..1000
}.

-doc """
Creates a batch: sends `POST /v1/messages/batches` with `Params` as the JSON body.
Processing begins immediately.

Returns `{ok, Batch}` with `processing_status` `<<"in_progress">>`, or
`{error, Reason}` without any request when `requests` is missing or empty.
""".
-spec create(
    Client :: anthropic_client:client(),
    Params :: term()
) -> {ok, #{binary() => json:decode_value()}} | {error, term()}.
create(Client, #{requests := [_ | _]} = Params) ->
    create(Client, Params, #{max_retries => 0});
create(_, _) ->
    {error,
        <<"Missed required field for message batches API. Please provide non-empty requests.">>}.

-doc """
Retrieves a batch: sends `GET /v1/messages/batches/{message_batch_id}`.
The request is idempotent and can be used to poll for completion.
""".
-spec retrieve(
    Client :: anthropic_client:client(),
    MessageBatchId :: binary()
) -> {ok, #{binary() => json:decode_value()}} | {error, term()}.
retrieve(Client, MessageBatchId) when is_binary(MessageBatchId), MessageBatchId =/= <<>> ->
    request_batch(get, Client, <<?BATCH_PATH>>, MessageBatchId, none);
retrieve(_, MessageBatchId) ->
    empty_id_error(MessageBatchId).

-doc "Same as `list(Client, #{})`.".
-spec list(Client :: anthropic_client:client()) ->
    {ok, #{binary() => json:decode_value()}} | {error, term()}.
list(Client) ->
    list(Client, #{}).

-doc """
Lists batches, most recently created first: sends `GET /v1/messages/batches`
with `after_id`, `before_id` and `limit` of `Params` as the query.

Returns `{ok, Page}`, where `Page` has `data` (the batches), `has_more`,
`first_id` and `last_id`. While `has_more` is `true`, pass `last_id` as
`after_id` to get the next page.
""".
-spec list(
    Client :: anthropic_client:client(),
    Params :: list_params()
) -> {ok, #{binary() => json:decode_value()}} | {error, term()}.
list(Client, Params) ->
    Query = [
        {atom_to_list(Key), query_value(maps:get(Key, Params))}
     || Key <- [after_id, before_id, limit],
        is_map_key(Key, Params)
    ],
    View = anthropic_client:without_profile_header(Client),
    send(get, View, "/v1/messages/batches" ++ query_string(Query), none, #{
        response_descriptor => list_descriptor(stable)
    }).

-doc """
Deletes a batch: sends `DELETE /v1/messages/batches/{message_batch_id}`.
Only a batch that has ended can be deleted; cancel an in-progress batch first.

Returns `{ok, #{<<"id">> => Id, <<"type">> => <<"message_batch_deleted">>}}`.
""".
-spec delete(
    Client :: anthropic_client:client(),
    MessageBatchId :: binary()
) -> {ok, #{binary() => json:decode_value()}} | {error, term()}.
delete(Client, MessageBatchId) when is_binary(MessageBatchId), MessageBatchId =/= <<>> ->
    request_batch(delete, Client, <<?BATCH_PATH>>, MessageBatchId, none);
delete(_, MessageBatchId) ->
    empty_id_error(MessageBatchId).

-doc """
Cancels a batch: sends `POST /v1/messages/batches/{message_batch_id}/cancel`.

The batch moves to `processing_status` `<<"canceling">>`; requests already in
progress may still complete, so the results can mix canceled and succeeded
requests.
""".
-spec cancel(
    Client :: anthropic_client:client(),
    MessageBatchId :: binary()
) -> {ok, #{binary() => json:decode_value()}} | {error, term()}.
cancel(Client, MessageBatchId) when is_binary(MessageBatchId), MessageBatchId =/= <<>> ->
    request_batch(post, Client, <<?BATCH_PATH, "/cancel">>, MessageBatchId, #{});
cancel(_, MessageBatchId) ->
    empty_id_error(MessageBatchId).

-doc """
Returns the results of an ended batch.

The batch is retrieved first. Its `results_url` may interpolate the batch ID
and must be relative to the client base URL or share its origin.
The `.jsonl` file is decoded into a list with one map per request:
`#{<<"custom_id">> => Id, <<"result">> => Result}`, where `Result` has
`<<"type">>` `<<"succeeded">>` (with `<<"message">>`), `<<"errored">>` (with
`<<"error">>`), `<<"canceled">>` or `<<"expired">>`. Results are not in the
order of the requests; match them by `custom_id`.

Returns `{error, Reason}` without downloading when the batch has no
`results_url` yet, and `{error, {invalid_jsonl, Reason}}` for a line that is
not JSON.
""".
-spec results(
    Client :: anthropic_client:client(),
    MessageBatchId :: binary()
) -> {ok, [#{binary() => json:decode_value()}]} | {error, term()}.
results(Client, MessageBatchId) when is_binary(MessageBatchId), MessageBatchId =/= <<>> ->
    case retrieve(Client, MessageBatchId) of
        {ok, Batch} -> retrieve_results(Client, MessageBatchId, Batch);
        {error, _} = Error -> Error
    end;
results(_, MessageBatchId) ->
    empty_id_error(MessageBatchId).

-doc "Expand the returned URL before resolving its origin and downloading the results.".
-spec retrieve_results(anthropic_client:client(), binary(), #{binary() => json:decode_value()}) ->
    {ok, [json:decode_value()]} | {error, term()}.
retrieve_results(Client, MessageBatchId, Batch) ->
    case results_url(Batch) of
        {ok, Template} ->
            case batch_target(Template, MessageBatchId) of
                {ok, Url} -> download_results(anthropic_client:without_profile_header(Client), Url);
                {error, _} = Error -> Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Download and decode JSONL only when the results URL passes the origin check.".
-spec download_results(anthropic_client:client(), binary()) ->
    {ok, [json:decode_value()]} | {error, term()}.
download_results(Client, Url) ->
    case anthropic_http:dispatch_raw(Client, Url) of
        {ok, Body} -> decode_jsonl(Body);
        {error, _} = Error -> Error
    end.

%% ===================
%% Internal functions
%% ===================

-doc "Expand the batch target before dispatching a request without profile headers.".
-spec request_batch(
    get | post | delete, anthropic_client:client(), binary(), binary(), map() | none
) ->
    {ok, map()} | {error, term()}.
request_batch(Method, Client, Template, MessageBatchId, Body) ->
    case batch_target(Template, MessageBatchId) of
        {ok, Target} ->
            View = anthropic_client:without_profile_header(Client),
            Descriptor = member_descriptor(stable, Method),
            send(Method, View, binary_to_list(Target), Body, #{response_descriptor => Descriptor});
        {error, _} = Error ->
            Error
    end.

-doc "Translate path helper failures to the existing public request path error.".
-spec batch_target(binary(), binary()) -> {ok, binary()} | {error, {invalid_option, path}}.
batch_target(Template, MessageBatchId) ->
    case anthropic_path:path_template(Template, #{message_batch_id => MessageBatchId}) of
        {ok, _} = Target -> Target;
        {error, _} -> {error, {invalid_option, path}}
    end.

-doc "Send a buffered batch request using a view with the creation-only profile header removed.".
-spec send(
    get | post | delete,
    anthropic_client:client(),
    string(),
    #{atom() | binary() => json:encode_value()} | none,
    #{response_descriptor => anthropic_schema:descriptor_id()}
) ->
    {ok, #{binary() => json:decode_value()}} | {error, term()}.
send(Method, Client, Endpoint, Body, Model) ->
    Payload =
        case Body of
            none -> none;
            _ -> #{json => Body}
        end,
    anthropic_client:request(Client, Model#{
        method => Method,
        path => list_to_binary(Endpoint),
        body => Payload,
        max_retries => 0,
        headers => [#{name => <<"accept">>, value => <<"application/json">>}]
    }).

-doc "`results_url` of a batch, or `{error, Reason}` while it is `null`.".
-spec results_url(Batch :: #{binary() => json:decode_value()}) ->
    {ok, binary()} | {error, binary()}.
results_url(#{<<"results_url">> := Url}) when is_binary(Url) ->
    {ok, Url};
results_url(#{<<"processing_status">> := Status}) when is_binary(Status) ->
    {error, <<"No results_url for the given batch; has it finished processing? ", Status/binary>>};
results_url(_) ->
    {error, <<"No results_url for the given batch; has it finished processing?">>}.

-doc "Decodes one JSON value per non-empty LF, CRLF, or CR line, including a final unterminated line.".
-spec decode_jsonl(Body :: binary()) ->
    {ok, [json:decode_value()]} | {error, {invalid_jsonl, term()}}.
decode_jsonl(Body) ->
    try
        Lines = binary:split(Body, [<<"\r\n">>, <<"\n">>, <<"\r">>], [global, trim_all]),
        {ok, [json:decode(Line) || Line <- Lines]}
    catch
        error:Reason -> {error, {invalid_jsonl, Reason}}
    end.

-spec query_string(Query :: [{string(), string()}]) -> string().
query_string([]) ->
    "";
query_string(Query) ->
    "?" ++ uri_string:compose_query(Query).

-spec query_value(Value :: binary() | integer()) -> string().
query_value(Value) when is_integer(Value) ->
    integer_to_list(Value);
query_value(Value) ->
    binary_to_list(Value).

-spec empty_id_error(MessageBatchId :: term()) -> {error, binary()}.
empty_id_error(MessageBatchId) ->
    {error,
        iolist_to_binary(
            io_lib:format(
                "Expected a non-empty binary value for message_batch_id but received ~p", [
                    MessageBatchId
                ]
            )
        )}.

-doc "Create a batch using one shared preparation pass for all nested Messages sources.".
-spec create(anthropic_client:client(), create_params(), batch_create_options()) -> result().
create(Client, #{requests := [_ | _]} = Params, Options) ->
    create_resource(Client, Params, Options, #{
        request => <<"Messages.BatchCreateParams">>, response => <<"MessageBatch">>
    });
create(_, _, _) ->
    {error, {invalid_option, requests}}.

-doc false.
-spec create_resource(
    anthropic_client:client(),
    #{requests := [map(), ...]},
    batch_create_options(),
    #{request := anthropic_schema:descriptor_id(), response := anthropic_schema:descriptor_id()}
) -> result().
create_resource(Client, Params, Options, #{request := Descriptor, response := Response}) ->
    resource(
        Client,
        #{
            method => post,
            path => <<"/v1/messages/batches">>,
            mode => parsed,
            descriptor => Descriptor,
            response_descriptor => Response
        },
        Params,
        Options,
        create
    ).

-doc "Retrieve a batch and optionally return its observed raw response or lazy entity.".
-spec retrieve(anthropic_client:client(), binary(), batch_id_options()) -> result().
retrieve(Client, Id, Options) ->
    member_resource(Client, Id, Options, #{method => get, namespace => stable}).

-doc "Delete a batch using its encoded identifier and explicit resource options.".
-spec delete(anthropic_client:client(), binary(), batch_id_options()) -> result().
delete(Client, Id, Options) ->
    member_resource(Client, Id, Options, #{method => delete, namespace => stable}).

-doc "Cancel a batch without waiting for it to become terminal.".
-spec cancel(anthropic_client:client(), binary(), batch_id_options()) -> result().
cancel(Client, Id, Options) ->
    member_resource(Client, Id, Options, #{method => post, namespace => stable}).

-type batch_namespace() :: stable | beta.
-type member_method() :: get | post | delete.

-doc "Dispatch a member operation with the response model of its declared namespace.".
-spec member_resource(
    anthropic_client:client(),
    binary(),
    batch_id_options(),
    #{method := member_method(), namespace := batch_namespace()}
) -> result().
member_resource(Client, Id, Options, #{method := Method, namespace := Namespace}) ->
    Template =
        case Method of
            post -> <<?BATCH_PATH, "/cancel">>;
            _ -> <<?BATCH_PATH>>
        end,
    expanded(Client, Id, Options, #{
        method => Method,
        path => Template,
        mode => parsed,
        response_descriptor => member_descriptor(Namespace, Method)
    }).

-doc "Select the batch model, using the deletion model only for DELETE.".
-spec member_descriptor(batch_namespace(), member_method()) -> anthropic_schema:descriptor_id().
member_descriptor(stable, delete) -> <<"DeletedMessageBatch">>;
member_descriptor(beta, delete) -> <<"BetaDeletedMessageBatch">>;
member_descriptor(stable, _) -> <<"MessageBatch">>;
member_descriptor(beta, _) -> <<"BetaMessageBatch">>.

-doc "Expand the path template before assembling a resource request.".
-spec expanded(anthropic_client:client(), binary(), options(), anthropic_resource_request:target()) ->
    result().
expanded(Client, Id, Options, #{path := Template} = Target) when
    is_binary(Id), Id =/= <<>>
->
    case batch_target(Template, Id) of
        {ok, Path} ->
            resource(Client, Target#{path := Path}, none, Options, member);
        {error, _} = Error ->
            Error
    end;
expanded(_, Id, _, _) ->
    empty_id_error(Id).

-doc "Fetch one decoded page or opt in to the immutable Batches Page consumer.".
-spec list(anthropic_client:client(), list_params(), batch_list_options()) -> result().
list(Client, Params, Options) when is_map(Params) ->
    list_resource(Client, Params, Options, stable);
list(_, _, _) ->
    {error, {invalid_option, query}}.

-doc "Fetch a list using the declared namespace model in buffered and Page modes.".
-spec list_resource(
    anthropic_client:client(), list_params(), batch_list_options(), batch_namespace()
) -> result().
list_resource(Client, Params, Options, Namespace) ->
    case list_query(Params) of
        {ok, Query} ->
            resource(
                Client,
                #{
                    method => get,
                    path => <<"/v1/messages/batches">>,
                    mode => parsed,
                    query => Query,
                    response_descriptor => list_descriptor(Namespace)
                },
                none,
                Options,
                list
            );
        {error, _} = Error ->
            Error
    end.

-doc "Select the cursor page descriptor with the proper batch item model.".
-spec list_descriptor(batch_namespace()) -> anthropic_schema:descriptor_id().
list_descriptor(stable) -> <<"Messages.BatchPage">>;
list_descriptor(beta) -> <<"Beta.Messages.BatchPage">>.

-doc "Validate declared batch cursor parameters and retain explicit omission.".
-spec list_query(list_params()) -> {ok, anthropic_http:query()} | {error, {invalid_option, query}}.
list_query(Params) ->
    try
        Query = [
            #{name => atom_to_binary(Key, utf8), value => list_value(Key, maps:get(Key, Params))}
         || Key <- [after_id, before_id, limit], is_map_key(Key, Params)
        ],
        {ok, Query}
    catch
        error:function_clause -> {error, {invalid_option, query}}
    end.

-doc "Convert a validated limit to the query representation, leaving cursors opaque.".
-spec list_value(after_id | before_id | limit, binary() | 1..1000 | omit) -> binary() | omit.
list_value(_, omit) ->
    omit;
list_value(limit, Value) when is_integer(Value), Value >= 1, Value =< 1000 ->
    integer_to_binary(Value);
list_value(Key, Value) when (Key =:= after_id orelse Key =:= before_id), is_binary(Value) -> Value.

-type resource_kind() :: create | member | list | results.

-doc "Validate operation-specific options and reuse generic HTTP or Page dispatch.".
-spec resource(
    anthropic_client:client(),
    anthropic_resource_request:target(),
    none | map(),
    options(),
    resource_kind()
) -> result().
resource(Client, Target, Body, Options, Kind) ->
    case resource_mode(Kind, Options) of
        {ok, Mode} ->
            View =
                case Kind of
                    create -> Client;
                    _ -> anthropic_client:without_profile_header(Client)
                end,
            case anthropic_resource_request:build(View, Target#{mode := Mode}, Body, Options) of
                {ok, Request} ->
                    dispatch_resource(
                        View, maps:merge(Request, maps:with([response_descriptor], Target)), Mode
                    );
                {error, _} = Error ->
                    Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Send the prepared batch request with its response model, retaining it on Page continuations.".
-spec dispatch_resource(
    anthropic_client:client(), anthropic_http:api_request(), anthropic_resource_request:mode()
) -> result().
dispatch_resource(Client, Request, page) ->
    anthropic_client:get_api_list(Client, #{kind => cursor, request => Request});
dispatch_resource(Client, Request, _) ->
    anthropic_client:request(Client, Request).

-doc "Accept only overrides used by the selected batch representation.".
-spec resource_mode(resource_kind(), options()) ->
    {ok, anthropic_resource_request:mode()} | {error, {invalid_option, atom()}}.
resource_mode(Kind, Options) when is_map(Options) ->
    Mode = maps:get(mode, Options, parsed),
    Modes =
        [parsed, with_metadata, raw, lazy] ++
            case Kind of
                list -> [page];
                _ -> []
            end,
    Common = [mode, headers, query, extra_json, timeout, max_retries, validation, workspace_id],
    Limit =
        case lists:member(Mode, [raw, lazy]) of
            true -> [limits];
            false -> []
        end,
    Create =
        case Kind of
            create -> [user_profile_id, inline_source_limits];
            _ -> []
        end,
    case {lists:member(Mode, Modes), maps:keys(Options) -- (Common ++ Limit ++ Create)} of
        {false, _} -> {error, {invalid_option, mode}};
        {true, [Key | _]} -> {error, {invalid_option, Key}};
        {true, []} -> {ok, Mode}
    end;
resource_mode(_, _) ->
    {error, {invalid_option, resource_options}}.

-doc "Retrieve then download results within one total deadline, returning only download metadata.".
-spec results(anthropic_client:client(), binary(), batch_results_options()) -> result().
results(Client, Id, Options) ->
    results_resource(Client, Id, Options, stable).

-doc "Download results after a preliminary retrieve in the same batch namespace.".
-spec results_resource(
    anthropic_client:client(), binary(), batch_results_options(), batch_namespace()
) -> result().
results_resource(Client, Id, Options, Namespace) when is_binary(Id), Id =/= <<>> ->
    case resource_mode(results, Options) of
        {ok, Mode} ->
            case maps:get(extra_json, Options, #{}) of
                Empty when Empty =:= #{} ->
                    results_hops(Client, Id, Options#{mode => Mode}, Namespace);
                _ ->
                    {error, {invalid_option, extra_json}}
            end;
        {error, _} = Error ->
            Error
    end;
results_resource(_, Id, _, _) ->
    empty_id_error(Id).

-doc "Apply only Client defaults and the named workspace to the preliminary retrieve.".
-spec results_hops(anthropic_client:client(), binary(), options(), batch_namespace()) -> result().
results_hops(Client, Id, Options, Namespace) ->
    case anthropic_http:valid_timeout(maps:get(timeout, Options, #{})) of
        true ->
            Stop = anthropic_resource_request:deadline(Client, Options),
            case download_request(Client, Stop, Options) of
                {ok, Request} ->
                    First = (maps:with([workspace_id], Options))#{
                        timeout => anthropic_resource_request:remaining(Stop, #{})
                    },
                    case
                        member_resource(Client, Id, First, #{method => get, namespace => Namespace})
                    of
                        {ok, Batch} when is_map(Batch) ->
                            download_batch(Client, Batch, #{
                                id => Id,
                                deadline => Stop,
                                request => Request,
                                mode => maps:get(mode, Options)
                            });
                        {error, _} = Error ->
                            Error
                    end;
                {error, _} = Error ->
                    Error
            end;
        false ->
            {error, {invalid_option, timeout}}
    end.

-doc "Validate the download overrides before the preliminary retrieve can send anything.".
-spec download_request(anthropic_client:client(), integer() | infinity, options()) ->
    {ok, anthropic_http:api_request()} | {error, term()}.
download_request(Client, Stop, #{mode := Mode} = Options) ->
    DownloadMode =
        case Mode of
            lazy -> lazy;
            _ -> raw
        end,
    Target = #{
        method => get,
        path => <<"/">>,
        mode => DownloadMode,
        deadline => Stop,
        headers => [#{name => <<"accept">>, value => <<"application/binary">>}]
    },
    anthropic_resource_request:build(Client, Target, none, Options).

-type download_context() :: #{
    id := binary(),
    deadline := integer() | infinity,
    request := anthropic_http:api_request(),
    mode := anthropic_resource_request:mode()
}.

-doc "Resolve the observed result URL and dispatch within the original remaining budget.".
-spec download_batch(
    anthropic_client:client(), #{binary() => json:decode_value()}, download_context()
) ->
    result().
download_batch(Client, Batch, #{id := Id, deadline := Stop, request := Head, mode := Mode}) ->
    case results_url(Batch) of
        {ok, Template} ->
            case batch_target(Template, Id) of
                {ok, Path} ->
                    Timeout = anthropic_resource_request:remaining(Stop, maps:get(timeout, Head)),
                    download_result(
                        anthropic_client:request(
                            anthropic_client:without_profile_header(Client), Head#{
                                path := Path, timeout := Timeout
                            }
                        ),
                        Mode
                    );
                {error, _} = Error ->
                    Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Decode the default representations and return generic raw and Body handles unchanged.".
-spec download_result(anthropic_http:dispatch_result(), anthropic_resource_request:mode()) ->
    result().
download_result({ok, Response}, Mode) when Mode =:= parsed; Mode =:= with_metadata ->
    decoded_download(Response, Mode);
download_result(Result, _) ->
    Result.

-doc "Decode a bounded results entity while retaining only its own response metadata.".
-spec decoded_download(anthropic_response:response(), parsed | with_metadata) -> result().
decoded_download(Response, Mode) ->
    case decode_jsonl(anthropic_response:body(Response)) of
        {ok, Values} when Mode =:= with_metadata ->
            {ok, #{value => Values, metadata => anthropic_response:metadata(Response)}};
        Result ->
            Result
    end.
