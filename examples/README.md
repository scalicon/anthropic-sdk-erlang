# Running the examples

From the repository root, start `rebar3 shell` and load the modules:

```erlang
c("examples/stream_example").
c("examples/client_example").
c("examples/representations_example").
c("examples/concurrent_client_example").
```

Each function starts the application if necessary. The streaming examples use
the SDK's environment credential resolution. Set `ANTHROPIC_API_KEY` securely
before starting the shell, or set `ANTHROPIC_AUTH_TOKEN` for token authentication.
`ANTHROPIC_BASE_URL` optionally selects an alternate endpoint. For loopback
use a fake key and an endpoint that returns the Messages SSE format.

| Call | Result |
| --- | --- |
| `stream_example:run().` | Prints text from wire events, then returns `ok` or a request/read error. |
| `stream_example:run_text().` | Prints text using the message stream helper, then returns `ok` or a request/read error. |
| `stream_example:run_final().` | Prints text and the stop reason, then returns the final message map from the same request, or a request/read error. |
| `client_example:lifecycle().` | Uses a fake key and no network. Returns `ok` after confirming that closing a view closes the shared context. |
| `client_example:request("/path/to/fixture-ca.pem").` | Sends a single strict HTTP/2 POST and returns parsed JSON and metadata, or an error. |

The generic request example requires a local TLS fixture with a `POST /echo`
route. Set `ANTHROPIC_EXAMPLE_URL` to its HTTPS origin (default
`https://localhost:8443`) and pass its trusted CA file. The request sends
`?tag=one&tag=two` and `{"sample":true}`. The fixture must negotiate `h2`,
present a certificate valid for that hostname, and return JSON. No real
credentials are used by this example.

All three streaming calls use one short Messages request with `max_tokens`
set to 32 and SDK retries disabled. Stream and Client cleanup run even if
consumption raises. A cleanup failure is surfaced as an exception by these
examples so it is visible in the shell.

## Raw, lazy and paginated responses

Load `examples/representations_example.erl` and call
`representations_example:run(#{base_url => "http://127.0.0.1:PORT"})` in
the SDK shell. Use a loopback fixture. Serve `GET /entity` twice with
the same small nonempty JSON object. Serve `GET /page` with
`{"data":[1],"last_id":"next"}`, then `GET /page?after_id=next` with
`{"data":[2],"has_more":false}`. The result includes the observed status,
decoded JSON, first 16 entity bytes or fewer, and both page items.
For loopback HTTPS, add `cacertfile` pointing to the fixture CA.
The example uses a fake key, explicitly closes the lazy body, and closes
the Client on error as well as success.
See [Response and Body](../docs/API.md#generic-raw-and-body-responses) and
[Page](../docs/API.md#generic-page) for parameter and result shapes.

## Concurrent requests

Load `examples/concurrent_client_example.erl` and run
`concurrent_client_example:run("http://127.0.0.1:PORT")`. Serve JSON at
`GET /work/first` and `GET /work/second`. Two monitored Erlang processes
share the Client and each owns its request. The caller waits for the
tagged result and normal DOWN under a common deadline. It stops any
remaining owner and closes the shared Client before returning.

## Messages and Batches resource modes

Compile `examples/resource_modes_example.erl` and call
`resource_modes_example:run(#{base_url => "http://127.0.0.1:PORT", batch_id => <<"b">>})`.
Use a fixture that serves `POST /v1/messages/count_tokens`, buffered and
streamed `POST /v1/messages` requests, cursor
`GET /v1/messages/batches`, `GET /v1/messages/batches/b` with a same-origin
`results_url`, and the corresponding JSONL download. The example uses a fake key
and inline source bytes. It validates a structured response, consumes the
typed SSE stream, drains the immutable Page and folds the owned JSONL Body.
The stream, Body and Client close even if consumption fails.

## Models and Files

Compile `examples/catalog_and_files_example.erl` and call
`catalog_and_files_example:run(#{base_url => "http://127.0.0.1:PORT", file_id => <<"sample">>})`.
Serve a JSON model listing at `GET /v1/models` and binary bytes at
`GET /v1/files/sample/content`. The example uses a fixture credential and
closes both the file Body and the Client after consumption.

For an Anthropic HTTPS smoke test, use the streaming examples above. The
Models and Files example requires the fixture's downloadable file ID.

For a local computer toolset with no credentials or server, load
`c("examples/local_toolset_example").` and call
`local_toolset_example:run().`. Its fixture driver reports a cursor position
for a single local action. The example also dispatches a lazily acquired
function tool and closes both owned handles.

Compile `examples/local_workspace_example.erl` in the project shell and call
`local_workspace_example:run(ParentDirectory).` with an existing writable
directory as a binary. It registers the native file tools, verifies a
write and a line-range read, and removes its own private example directory.
