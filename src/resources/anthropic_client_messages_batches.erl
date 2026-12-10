%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT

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

-export_type([batch_request/0, create_params/0, list_params/0]).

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
    send(post, Client, "/v1/messages/batches", Params);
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
    request(get, Client, "/v1/messages/batches" ++ query_string(Query), none).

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
        {ok, Target} -> request(Method, Client, binary_to_list(Target), Body);
        {error, _} = Error -> Error
    end.

-doc "Translate path helper failures to the existing public request path error.".
-spec batch_target(binary(), binary()) -> {ok, binary()} | {error, {invalid_option, path}}.
batch_target(Template, MessageBatchId) ->
    case anthropic_path:path_template(Template, #{message_batch_id => MessageBatchId}) of
        {ok, _} = Target -> Target;
        {error, _} -> {error, {invalid_option, path}}
    end.

-doc """
Sends a request built from the client settings; `Body` is `none` for `get` and `delete`.

As in the Python SDK, `anthropic-user-profile-id` is a header of `create/2`
only, so it is left out here.
""".
-spec request(
    Method :: get | post | delete,
    Client :: anthropic_client:client(),
    Endpoint :: string(),
    Body :: map() | none
) -> {ok, map()} | {error, term()}.
request(Method, Client, Endpoint, Body) ->
    send(Method, anthropic_client:without_profile_header(Client), Endpoint, Body).

-doc "Validate the target before sending a buffered batch request.".
-spec send(
    get | post | delete,
    anthropic_client:client(),
    string(),
    #{atom() | binary() => json:encode_value()} | none
) ->
    {ok, #{binary() => json:decode_value()}} | {error, term()}.
send(Method, Client, Endpoint, Body) ->
    Payload =
        case Body of
            none -> none;
            _ -> #{json => Body}
        end,
    anthropic_client:request(Client, #{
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
