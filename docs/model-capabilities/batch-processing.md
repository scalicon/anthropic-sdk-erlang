# Message Batches

## Message batches

The `anthropic_client_messages_batches` module sends many Messages requests at once for asynchronous processing. It is the equivalent of `client.messages.batches` in the [Python SDK](../PYTHON-ERLANG-API-MAPPING.md#message-batches). See the [batch processing guide](https://platform.claude.com/docs/en/build-with-claude/batch-processing).

The flow is create, poll, collect:

1. `create/2` sends the requests. Processing begins immediately.
2. `retrieve/2` returns the batch. Poll it until `processing_status` is `<<"ended">>`.
3. `results/2` returns one result per request.

This module borrows an open Client. Polling stops at the deadline and returns the batch ID so you can retrieve it later. It never cancels a batch on a local polling timeout.

```erlang
-module(batch_guide).
-export([run/2]).

run(Client, PollBudgetMs) ->
    Prompts = [{<<"first">>, <<"Hello, world">>}, {<<"second">>, <<"Hi again">>}],
    Requests = [#{custom_id => Id, params => #{
        model => <<"claude-haiku-4-5-20251001">>, max_tokens => 256,
        messages => [#{role => <<"user">>, content => Prompt}]
    }} || {Id, Prompt} <- Prompts],
    {ok, #{<<"id">> := BatchId}} =
        anthropic_client_messages_batches:create(Client, #{requests => Requests}),
    Deadline = erlang:monotonic_time(millisecond) + PollBudgetMs,
    collect(Client, BatchId, Deadline).

collect(Client, BatchId, Deadline) ->
    case Deadline - erlang:monotonic_time(millisecond) of
        Remaining when Remaining =< 0 -> {error, {poll_timeout, BatchId}};
        Remaining ->
            case anthropic_client_messages_batches:retrieve(Client, BatchId,
                #{timeout => #{total_ms => Remaining}}) of
                {ok, #{<<"processing_status">> := <<"ended">>}} ->
                    anthropic_client_messages_batches:results(Client, BatchId);
                {ok, _} ->
                    timer:sleep(min(5000, Remaining)),
                    collect(Client, BatchId, Deadline);
                {error, _} = Error -> Error
            end
    end.
```

### Stable and beta Batch arguments

| Operation | `anthropic_client_messages_batches` | `anthropic_client_beta_messages_batches` |
|---|---|---|
| `create/2,3` and `list/2,3` | Params map, optional final Options map. Stable also has `list/1`. | Params map, optional final Options map. |
| `retrieve/2,3`, `cancel/2,3`, `delete/2,3`, `results/2,3` | Binary batch ID, optional final Options map. | `#{message_batch_id := BinaryId}` with optional named fields, then optional Options map. |

### Limits

| Limit | Value |
|-------|-------|
| Requests per batch | 100,000, or 256 MB, whichever is reached first. |
| Processing time | A batch ends when every request is done, or after 24 hours. Requests not done by then are `expired`. |
| Results | Available for 29 days after the batch was created. |
| `max_tokens` | At least `1` in every request. |

### Requests

Batch operations inherit the Client credentials, timeouts and TLS settings. Only Batch creation sends the configured `anthropic-user-profile-id`. A results request uses same-origin validation before sending credentials.

| Function | Method and URL |
|----------|----------------|
| `create/2` | `POST` `base_url` + `/v1/messages/batches` |
| `retrieve/2` | `GET` `base_url` + `/v1/messages/batches/{message_batch_id}` |
| `list/1`, `list/2` | `GET` `base_url` + `/v1/messages/batches`, with the query of [`list/2`](#anthropic_client_messages_batcheslist2) |
| `cancel/2` | `POST` `base_url` + `/v1/messages/batches/{message_batch_id}/cancel`, body `{}` |
| `delete/2` | `DELETE` `base_url` + `/v1/messages/batches/{message_batch_id}` |
| `results/2` | Retrieve the batch, then `GET` its expanded, same-origin `results_url` |

`message_batch_id` is a nonempty UTF-8 binary. The SDK percent-encodes slash and literal percent so the ID occupies one URI segment. Dot segments, escaped dot segments and semicolon-prefixed segments return `{error, {invalid_option, path}}` before sending the affected request. Empty IDs keep the existing ID validation error.

`anthropic_path:path_template/2` takes a binary template and atom-keyed bindings with nonempty UTF-8 binary values. Path and query placeholders use different RFC 3986 encoding rules. In the query, values encode ampersand and equals so each binding stays within one value. The helper returns `{ok, Target}` or `{error, invalid_template | invalid_bindings | invalid_segment | {missing_binding, Name}}`, where `Name` is a binary. The helper rejects URI fragments, user info, network-path references and placeholders in the authority. The transport still checks the target origin.

### Common return values

| Result | When |
|--------|------|
| `{error, {http_error, Error}}` | The API answered with a status that is not 2xx. See [HTTP errors](../reference/errors.md#http-errors). |
| `{error, Reason}` | The request did not get an answer, for example a refused connection or a timeout. `Reason` is the transport error. |
| `{error, <<"Expected a non-empty binary value for message_batch_id but received ...">>}` | `MessageBatchId` is not a non-empty binary. No request is sent. |

The functions return these results and do not raise for them.

### Batch object

`create/2`, `retrieve/2` and `cancel/2` return a batch, and `list/2` returns `{ok, PageMap}` with the batches in `<<"data">>`. A batch is a map with binary keys:

| Key | Type | Description |
|-----|------|-------------|
| `id` | `binary()` | Batch ID, for example `<<"msgbatch_01Q7rXk2WmNa9TfBv3LcYpHd">>`. |
| `type` | `binary()` | Always `<<"message_batch">>`. |
| `processing_status` | `binary()` | `<<"in_progress">>`, `<<"canceling">>` or `<<"ended">>`. |
| `request_counts` | `map()` | Number of requests in each state: `processing`, `succeeded`, `errored`, `canceled`, `expired`. Requests stay in `processing` until the whole batch ends. The sum is the number of requests in the batch. |
| `created_at` | `binary()` | RFC 3339 time the batch was created. |
| `expires_at` | `binary()` | RFC 3339 time processing stops, 24 hours after creation. |
| `ended_at` | `binary()` \| `null` | RFC 3339 time processing ended. |
| `cancel_initiated_at` | `binary()` \| `null` | RFC 3339 time `cancel/2` was called. |
| `archived_at` | `binary()` \| `null` | RFC 3339 time the results became unavailable. |
| `results_url` | `binary()` \| `null` | URL of the `.jsonl` results file. Set only once processing has ended. |

Example of a batch that has ended:

Illustrative Erlang result.

```erlang
#{<<"id">> => <<"msgbatch_01Q7rXk2WmNa9TfBv3LcYpHd">>,
  <<"type">> => <<"message_batch">>,
  <<"processing_status">> => <<"ended">>,
  <<"request_counts">> => #{<<"processing">> => 0, <<"succeeded">> => 1,
                            <<"errored">> => 1, <<"canceled">> => 0,
                            <<"expired">> => 0},
  <<"created_at">> => <<"2026-11-15T11:19:00.212387+00:00">>,
  <<"expires_at">> => <<"2026-11-16T11:19:00.212387+00:00">>,
  <<"ended_at">> => <<"2026-11-15T11:20:56.807110+00:00">>,
  <<"cancel_initiated_at">> => null,
  <<"archived_at">> => null,
  <<"results_url">> => <<"https://api.anthropic.com/v1/messages/batches/msgbatch_01Q7rXk2WmNa9TfBv3LcYpHd/results">>}
```

## `anthropic_client_messages_batches:create/2`

Erlang specification.

```erlang
-spec create(Client :: anthropic_client:client(), Params :: create_params()) ->
    {ok, #{binary() => json:decode_value()}} | {error, term()}.
```

Creates a batch. It sends `POST /v1/messages/batches` with `Params` as the JSON body and returns the new batch, with `processing_status` `<<"in_progress">>`.

The Python SDK equivalent is `client.messages.batches.create`.

<a name="params-1"></a>

### Params

| Key | Type | Required | Description |
|-----|------|----------|-------------|
| `requests` | `[batch_request()]`, non-empty | yes | The requests of the batch. |

Each `batch_request()` is a map:

| Key | Type | Required | Description |
|-----|------|----------|-------------|
| `custom_id` | `binary()` | yes | 1 to 64 letters, digits, `-` or `_`, unique within the batch. It identifies the request in the results. |
| `params` | `message_params()` | yes | The same params as [`anthropic_client_messages:create/2`](../building-with-claude/messages.md#params). |

`params` are checked by the API only while the batch is processed: a request the Messages API would refuse is accepted here and ends as `errored` in the results.

`create/2` sets `max_retries => 0`. Use `create/3` to inherit the Client retry count or override it for this operation. A retry may create another batch if the first request reached the service.

<a name="return-values-2"></a>

### Return values

| Result | When |
|--------|------|
| `{ok, Batch}` | The batch was created. See [Batch object](#batch-object). |
| `{error, <<"Missed required field for message batches API. Please provide non-empty requests.">>}` | `Params` has no `requests` key, or it is `[]`. No request is sent. |

See also [Common return values](#common-return-values).

## `anthropic_client_messages_batches:retrieve/2`

Erlang specification.

```erlang
-spec retrieve(Client :: anthropic_client:client(), MessageBatchId :: binary()) ->
    {ok, #{binary() => json:decode_value()}} | {error, term()}.
```

Returns the batch. The request is idempotent, so it is the one to poll for completion. The Python SDK equivalent is `client.messages.batches.retrieve`.

```erlang
wait(Client, BatchId) ->
    case anthropic_client_messages_batches:retrieve(Client, BatchId) of
        {ok, #{<<"processing_status">> := <<"ended">>} = Batch} ->
            {ok, Batch};
        {ok, _} ->
            timer:sleep(60000),
            wait(Client, BatchId);
        Error ->
            Error
    end.
```

`{ok, Batch}` is a [Batch object](#batch-object). See also [Common return values](#common-return-values).

## `anthropic_client_messages_batches:list/2`

Erlang specification.

```erlang
-spec list(Client :: anthropic_client:client()) ->
    {ok, #{binary() => json:decode_value()}} | {error, term()}.
-spec list(Client :: anthropic_client:client(), Params :: list_params()) ->
    {ok, #{binary() => json:decode_value()}} | {error, term()}.
```

Returns one page of batches, the most recently created first. `list/1` is `list(Client, #{})`. The Python SDK equivalent is `client.messages.batches.list`; it returns one page and does not fetch the next ones by itself.

<a name="params-2"></a>

### List parameters

All keys are optional and are sent as the query of the URL.

| Key | Type | Description |
|-----|------|-------------|
| `limit` | `1..1000` | Number of batches per page. The API default is `20`. |
| `after_id` | `binary()` | Returns the page right after this batch. |
| `before_id` | `binary()` | Returns the page right before this batch. |

<a name="response-1"></a>

### Response

`Page` is a map with binary keys:

| Key | Type | Description |
|-----|------|-------------|
| `data` | `[Batch]` | The batches, see [Batch object](#batch-object). |
| `has_more` | `boolean()` | `true` when there are more batches after this page. |
| `first_id` | `binary()` \| `null` | ID of the first batch, the `before_id` of the previous page. |
| `last_id` | `binary()` \| `null` | ID of the last batch, the `after_id` of the next page. |

Read every page:

```erlang
all(Client, Params, Acc) ->
    case anthropic_client_messages_batches:list(Client, Params) of
        {ok, #{<<"data">> := Data, <<"has_more">> := true, <<"last_id">> := LastId}} ->
            all(Client, Params#{after_id => LastId}, Acc ++ Data);
        {ok, #{<<"data">> := Data}} ->
            {ok, Acc ++ Data};
        Error ->
            Error
    end.
```

See also [Common return values](#common-return-values).

## `anthropic_client_messages_batches:cancel/2`

Erlang specification.

```erlang
-spec cancel(Client :: anthropic_client:client(), MessageBatchId :: binary()) ->
    {ok, #{binary() => json:decode_value()}} | {error, term()}.
```

Cancels a batch that has not ended. The Python SDK equivalent is `client.messages.batches.cancel`.

The batch moves to `processing_status` `<<"canceling">>` and `cancel_initiated_at` is set. Requests already in progress may still complete, so the results can mix `canceled` and `succeeded` requests. The batch then ends like any other.

`{ok, Batch}` is a [Batch object](#batch-object). See also [Common return values](#common-return-values).

## `anthropic_client_messages_batches:delete/2`

Erlang specification.

```erlang
-spec delete(Client :: anthropic_client:client(), MessageBatchId :: binary()) ->
    {ok, #{binary() => json:decode_value()}} | {error, term()}.
```

Deletes a batch and its results. Only a batch that has ended can be deleted; cancel an in-progress batch first. The Python SDK equivalent is `client.messages.batches.delete`.

Illustrative Erlang result.

```erlang
{ok, #{<<"id">> => <<"msgbatch_01Q7rXk2WmNa9TfBv3LcYpHd">>,
       <<"type">> => <<"message_batch_deleted">>}} =
    anthropic_client_messages_batches:delete(Client, <<"msgbatch_01Q7rXk2WmNa9TfBv3LcYpHd">>).
```

A batch that was deleted gives a 404 `not_found_error` afterwards. See also [Common return values](#common-return-values).

## `anthropic_client_messages_batches:results/2`

Erlang specification.

```erlang
-spec results(Client :: anthropic_client:client(), MessageBatchId :: binary()) ->
    {ok, [#{binary() => json:decode_value()}]} | {error, term()}.
```

Returns the results of a batch that has ended. The Python SDK equivalent is `client.messages.batches.results`.

The SDK retrieves the batch first, expands any `{message_batch_id}` in `results_url`, then downloads the JSONL. A relative URL resolves under the Client base path. An absolute URL must match the Client scheme, host and effective port. Cross-origin URLs are rejected before the second GET. Redirects are not followed. The response is held in memory and each JSONL record becomes a map.

Results are not in the order of the requests; match them by `custom_id`.

<a name="response-2"></a>

### Results response

Each result is a map with binary keys:

| Key | Type | Description |
|-----|------|-------------|
| `custom_id` | `binary()` | The `custom_id` of the request. |
| `result` | `map()` | The outcome, by its `type`, see below. |

| `type` of `result` | Other keys | Description |
|--------------------|------------|-------------|
| `<<"succeeded">>` | `message` | The request succeeded. `message` is the same map as the [Response](../building-with-claude/messages.md#response) of `anthropic_client_messages:create/2`. |
| `<<"errored">>` | `error` | The request failed and is not billed. `error` is the error body, as `body` in [HTTP errors](../reference/errors.md#http-errors). An `invalid_request_error` needs a fixed request; other types can be retried. |
| `<<"canceled">>` | | The batch was canceled before the request ran. Not billed. |
| `<<"expired">>` | | The batch reached its 24-hour limit before the request ran. Not billed. |

Illustrative results for a successful request and a request missing `max_tokens`. The ellipsis marks omitted fields:

```text
{ok, [#{<<"custom_id">> => <<"my-first-request">>,
        <<"result">> => #{<<"type">> => <<"succeeded">>,
                          <<"message">> => #{<<"id">> => <<"msg_011CaB7xQ9mKp2LrT5vWnYhE">>,
                                             <<"type">> => <<"message">>,
                                             <<"role">> => <<"assistant">>,
                                             <<"content">> => [#{<<"type">> => <<"text">>,
                                                                 <<"text">> => <<"Hello! How can I help you today?">>}],
                                             <<"stop_reason">> => <<"end_turn">>,
                                             ...}}},
      #{<<"custom_id">> => <<"my-second-request">>,
        <<"result">> => #{<<"type">> => <<"errored">>,
                          <<"error">> => #{<<"type">> => <<"error">>,
                                           <<"error">> => #{<<"type">> => <<"invalid_request_error">>,
                                                            <<"message">> => <<"max_tokens: Field required">>,
                                                            <<"details">> => null},
                                           <<"request_id">> => null}}}]}
```

<a name="return-values-3"></a>

### Return values

| Result | When |
|--------|------|
| `{ok, Results}` | The batch has ended. `Results` is the list described in [Response](#response-2). |
| `{error, <<"No results_url for the given batch; has it finished processing? in_progress">>}` | The batch has not ended, its `results_url` is `null`. The status is at the end of the message. The file is not requested. |
| `{error, {invalid_jsonl, Reason}}` | A line of the file is not JSON. |

See also [Common return values](#common-return-values).

## Beta Batch results

`anthropic_client_beta_messages_batches` exposes `create`, `retrieve`, `list`, `cancel`, `delete` and `results` in arities 2 and 3. Member calls take a Params map containing `message_batch_id`. For `results`, the preliminary lookup uses Client defaults and the named workspace. Per-call beta headers and query overrides apply to the download. Both hops share the same total deadline and only the download supplies returned metadata.

## Related documentation

- [Batch processing (Claude documentation)](https://platform.claude.com/docs/en/build-with-claude/batch-processing)
- [Erlang documentation index](../README.md)
- [Messages request and result](../building-with-claude/messages.md)
