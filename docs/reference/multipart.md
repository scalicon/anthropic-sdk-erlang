# Multipart requests

Upload bytes, files and producer parts through generic requests or a resource with upload support.

## Multipart requests

The generic Client sends a nonempty ordered list of `anthropic_multipart:part()` values as `body => #{multipart => Parts}` on a non-GET request. Each part requires binary `name` and exactly one `source` variant:

| Source | Meaning |
|---|---|
| `#{bytes => Binary}` | In-memory binary, replayable. |
| `#{file => Path}` | Open a file path (binary or filename string). The SDK owns the descriptor, checks its identity and resets it for replay. It does not reopen a replaced pathname. |
| `#{producer => Producer}` | Use explicit read and lifecycle callbacks. |

Optional part fields are binary basename `filename`, binary `content_type` and `headers => [#{name := binary(), value := binary()}]`. Omit fields you do not need. The SDK generates the boundary and top-level Content-Type. Part metadata rejects unsafe path/control characters and reserved framing headers; the encoded head is limited to 8,192 bytes.

`Producer` requires `ownership => owned | borrowed`, `replay => never | rewind`, `read => Read`, and `cancel => Cancel`. Optional `size` is a non-negative byte count checked against actual output. `rewind => Rewind` is required with `replay => rewind`; `close => Close` is required for `owned`. `Read(Context)` returns `{ok, Bytes}` (nonempty, at most `max_bytes`), `eof`, or `{error, atom()}`. The control callbacks take the same map and return `ok | {error, atom()}`.

The callback context carries zero-based `attempt`, `max_bytes` (up to 65,536, zero for control callbacks), `deadline_ms` (absolute monotonic milliseconds) and a zero-argument `cancelled` predicate for the callback deadline. Callbacks run under monitored cancellation and can execute in different processes. An interrupted attempt calls `cancel`; the SDK closes owned producers on release and never closes borrowed ones. An upload containing a `never` producer disables retries. A replayable producer rewinds before a subsequent attempt; unconfirmed cleanup prevents replay. Producer failures return `{error, {producer_error, #{phase := Phase, reason := Reason, partial := #{bytes_sent := Count}, cleanup := Cleanup}}}`. An early HTTP error can retain its status/body with `upload_cleanup` recorded separately.

Use Files upload when writing to Anthropic. The resource selects the endpoint and builds the multipart body:

```erlang
-module(upload_guide).
-export([run/2]).

run(Client, Path) ->
    anthropic_client_files:upload(Client, #{
        file => #{filename => <<"sample.pdf">>, content_type => <<"application/pdf">>,
                  source => #{file => Path}}
    }).
```

To use generic multipart with a custom API, configure a Client for its origin and choose an endpoint that accepts the documented part names.

## Related documentation

- [Files API](https://platform.claude.com/docs/en/build-with-claude/files)
- [Erlang documentation index](../README.md)
- [Pinned API mapping](../PYTHON-ERLANG-API-MAPPING.md)
