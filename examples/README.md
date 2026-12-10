# Running the examples

From the repository root, start `rebar3 shell` and load the modules:

```erlang
c("examples/stream_example").
c("examples/client_example").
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
