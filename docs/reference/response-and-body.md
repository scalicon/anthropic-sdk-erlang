# Raw Response and Body

Select a buffered Raw Response for repeatable parsing or an owned Body for incremental consumption.

## Generic Raw and Body responses

Use the generic Client methods for HTTP representations. For `anthropic_client:request/2`, supply a request map with `#{method := get | delete | post | put | patch, path := binary()}`. For `anthropic_client:get/2`, `delete/2`, `post/2`, `put/2` and `patch/2`, the method comes from the function and the map requires `path`. With no `body` key the request has no body. Non-GET requests can supply `#{json => Value}`, `#{bytes => Binary}` or [multipart parts](multipart.md#multipart-requests) as the body. Optional `query` and `headers` are ordered name/value maps and inherit Client defaults. `timeout` overrides supplied Client timeout fields. `max_retries` overrides the Client retry count; the SDK default is two. `extra_json` overlays binary-keyed fields on a non-GET JSON object (or creates one with no body supplied). `idempotency_key` is a compatibility option with no wire effect. `follow_redirects` defaults to `false` and rejects `true`.

| Request `mode` | Success |
|---|---|
| `parsed` (default) | `{ok, Value}`, where `Value` is a decoded JSON object. |
| `with_metadata` | `{ok, #{value := Value, metadata := Metadata}}`. |
| `raw` | `{ok, Response}`, an `anthropic_response:response()`. The entity is buffered and the lease released before success. |
| `lazy` | `{ok, Body}`, an `anthropic_body:body()` owned by the calling process. Handoff follows receipt of response headers. |

Request failures return `{error, Reason}`. Invalid options return `{error, {invalid_option, Field}}`; HTTP failures use the [HTTP error shape](errors.md#http-errors). Entity failures can carry a separate failure and cleanup outcome. Raw and lazy accept identity content encoding; other encodings are rejected. The buffered injected transport adapter does not offer lazy mode or multipart uploads. The Messages SSE helpers and resource-level Batches methods keep their own documented modes.

### Raw Response

- `anthropic_response:metadata/1` returns `#{status := Status, headers := Headers}` with optional binary `request_id`, binary `workspace_id` and `protocol => http | http2` when observed. Headers are an ordered list of `#{name := binary(), value := binary()}` maps. Repeated headers remain separate entries.
- `anthropic_response:body/1` returns the original entity binary.
- `anthropic_response:parse/2` returns `{ok, Value, UpdatedResponse}` or `{error, {response_error, #{reason := Reason, metadata := Metadata, body := Bytes}}}`. Targets are `bytes` (unchanged binary), `text` (valid UTF-8 binary), `json` (a decoded JSON value), and `#{descriptor := Id, validation => tolerant | strict}` (an opaque model, default `tolerant`). Reasons include `invalid_utf8`, `invalid_json`, `invalid_target` and `{validation, ModelError}`.

Keep `UpdatedResponse` to reuse the single cached target and value. The cache key includes the validation mode for model targets. If a value exceeds the cache budget, parsing succeeds without caching it. Alternate targets can replace the cache. A failed parse leaves the original Response usable for another target and does not perform I/O.

Use Models list to read actual response metadata and parse the buffered body:

```erlang
-module(models_raw_guide).
-export([run/1]).

run(Client) ->
    {ok, Raw} = anthropic_client_models:list(Client, #{limit => 2}, #{mode => raw}),
    #{status := 200} = anthropic_response:metadata(Raw),
    {ok, Decoded, Updated} = anthropic_response:parse(Raw, json),
    {Decoded, Updated}.
```

### Lazy Body

| Call | Result |
|---|---|
| `anthropic_body:metadata/1` | Observed metadata, in the same shape as for a raw Response. |
| `anthropic_body:read/2` | `{ok, Bytes, NextBody}`, `eof`, or `{error, BodyError}`. Pass `default` or a maximum chunk size of 1–65,536 bytes. |
| `anthropic_body:buffer/1` | `{ok, Response}` or `{error, BodyError}`. Requires an untouched Body and collects it under the buffer and bulk time limits. |
| `anthropic_body:close/1` | `ok` when release is confirmed, or `{error, BodyError}`. Safe after successful EOF or close. |
| `anthropic_body:fold_jsonl/3` | `{ok, Acc}` or `{error, {jsonl_error, Details}}`. Pulls records with `fun(Value, Acc) -> {cont, Acc1} \| {halt, Acc1}`; halt closes the Body. |

Operate from the owner process and pass only `NextBody` to the next read. Older cursors cannot replay bytes. EOF ends consumption; closing early discards unread bytes. Owner death cancels the operation. Request `timeout.total_ms` governs through handoff. Consumption then uses the Body read timeout and, for bulk operations, a separate bulk deadline. There is no automatic retry after handoff.

`BodyError` is `{body_error, #{reason := Reason, partial := Bytes, bytes_consumed := Count, cleanup := Cleanup}}` with optional observed `metadata`. Reasons include `stale_body`, `body_consumed`, `body_closed`, `invalid_body_owner`, `body_limit`, `timeout` and `cleanup_timeout`. A driver's failure can be reported as `{transport, Reason}`. `partial` holds available bytes for the failing operation, such as the collected prefix on buffer failure. The cleanup value is `confirmed`, `pending` or `unconfirmed`. Check it independently of the reason; a failed precondition can leave the Body open. JSONL error details include one-based `line`, `reason`, `partial => #{acc, records_delivered, bytes}` and `cleanup`.

Buffer and parse an untouched Models response without a second request:

```erlang
-module(models_body_guide).
-export([run/1]).

run(Client) ->
    {ok, Body} = anthropic_client_models:list(Client, #{limit => 2}, #{mode => lazy}),
    Buffered = anthropic_body:buffer(Body),
    ok = anthropic_body:close(Body),
    {ok, Raw} = Buffered,
    anthropic_response:parse(Raw, json).
```

To save a download, `anthropic_body:write_to_file/3` takes the Body, a destination and `#{overwrite => boolean(), total_ms => Milliseconds}`. Both options are optional. It writes to a temporary sibling and publishes the completed file after cleanup, refusing an existing destination by default. `overwrite => true` opts into atomic replacement. Success returns `{ok, #{path := Path, bytes_written := Count}}`. `anthropic_body:write_to_sink/2` accepts `#{ownership := owned | borrowed, write := Write, cancel := Cancel, close => Close}` and returns `{ok, #{bytes_written := Count}}`. `Write(Bytes, Context)` and `Cancel(Context)`/ `Close(Context)` return `ok | {error, atom()}`. Context contains `max_bytes`, `deadline_ms` (absolute monotonic milliseconds) and `cancelled` (zero-argument function). An owned sink requires `close`; a borrowed sink remains the caller's responsibility. Both functions can return `{error, {sink_error, #{reason := Reason, partial := #{bytes_written := Count}, cleanup := confirmed | unconfirmed}}}` with optional `partial_path` for a file.

### Body and upload limits

Use `body_limits` in Client options, or `limits` in a raw, lazy or multipart request. Each map is optional and accepts the following integer keys. Unknown keys and out-of-range values are rejected. Per key, request limits override Client limits and SDK defaults. A per-read size changes that pull only. Supplying `limits` with ordinary buffered JSON is invalid. These keys leave the Client pool defaults unchanged.

| Key | Inclusive range | Default | Applies to |
|---|---:|---:|---|
| `chunk_bytes` | 1,024–65,536 | 65,536 (64 KiB) | Default Body pull size. |
| `max_buffer_bytes` | 65,536–33,554,432 | 8,388,608 (8 MiB) | Raw Response collection and Body buffering. |
| `max_cache_bytes` | 0–8,388,608 | 2,097,152 (2 MiB) | One parsed Response value, measured by Erlang external term size; zero disables caching. |
| `max_jsonl_line_bytes` | 1,024–4,194,304 | 1,048,576 (1 MiB) | Each line accumulated by the lazy JSONL reader. |
| `max_multipart_bytes` | 1–134,217,728 | 33,554,432 (32 MiB) | Encoded request, including framing, metadata and data, per attempt. |
| `bulk_total_ms` | 1–4,294,967,295 | 300,000 | Bulk buffering, JSONL and sinks. File sink `total_ms` can override it with the same range. |

The SDK gates pending entity delivery at 256 KiB and 32 entries, separately from the size returned by `read/2`. Transient allocations in Gun, TLS and the kernel fall outside those SDK bounds. A processed Gun command does not establish how much outbound HTTP/2 data the peer has credited or received.

## Related documentation

- [Streaming messages](https://platform.claude.com/docs/en/build-with-claude/streaming)
- [Response, Body and Page example](../../examples/README.md#sdkrepresentationserl)
- [Erlang documentation index](../README.md)
- [Pinned API mapping](../PYTHON-ERLANG-API-MAPPING.md)
