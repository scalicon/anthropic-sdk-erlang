# SDK tracing

The current Client takes a native callback. An application can record those events in its own tracing system. The SDK has no built-in OpenTelemetry spans, exporter or propagation support.

#### Middleware and tracing

A middleware callback has the form `fun(Request, Next) -> Result end`. `Request` uses [generic request fields](../reference/response-and-body.md#generic-raw-and-body-responses) plus `retries_taken`, and a callback can pass an updated request to `Next`. A callback returns `{error, Reason}` or `{ok, #{status := Status, headers := Headers, body := Body}}`. The body can be a binary, a live `{stream, Stream}` or an owned `{body, BodyHandle}`, as appropriate for the operation.

The `middleware` option is an outermost-first list of two-argument callbacks for buffered requests and SSE opening. The request view includes a zero-based `retries_taken` count. A successful wire SSE opening passes an owned reader in `body => {stream, Stream}`. A short-circuit can supply finite SSE bytes with `content-type: text/event-stream`. Each attempt receives a fresh continuation. Calling it twice returns a middleware callback error on the second call. Rewritten requests are validated before credentials or transport. The continuation applies rewritten timeout phases and can shorten the operation's total deadline within the SDK retry limit. A short-circuit produces an attempt trace with `wire => false`. `tracing` defaults to `disabled` and emits operation and attempt events without authentication values, body or URL. For parsed SSE pulls the same optional hook emits `stream_start` on the first pull, `stream_item` for each delivered event, and one `stream_stop` with outcome `read`, `failed` or `closed`. An explicit close before the first pull emits only the terminal event. Raw pulls do not emit start or item events. Stream hooks use a separate bounded callback after handoff.

The Erlang tracing option accepts `disabled` or a unary event callback. Environment pollers report `work_received`, `work_ack`, `work_processing`, `work_stop` and `work_end` under a single `request_id` per item. Events contain the work and environment IDs and, when available, an outcome. A poller ends the correlation at the next item or on close. Application code is responsible for its own trace context.

To log events, pass a unary callback returning `ok` in Client Options. This is an Erlang shell fragment:

```erlang
Trace = fun(Event) -> logger:debug("Anthropic SDK event: ~p", [Event]), ok end,
TraceOptions = #{tracing => Trace}.
```

The official SDK guide registers a tracer provider and exporter before enabling SDK spans. Here, register the native callback in Client Options and connect its events to application instrumentation if desired. The SDK does not propagate trace context or emit the upstream SDK span schema.

## Observe a request

Start the application once through your OTP dependency or Quickstart Setup. The callback records the SDK event maps in Logger. This does not install an OpenTelemetry exporter.

Add `src/tracing_guide.erl` to your application. This function creates and closes its Client.

```erlang
-module(tracing_guide).
-export([run/0]).

run() ->
    Trace = fun(Event) -> logger:notice("Anthropic SDK event: ~p", [Event]), ok end,
    {ok, Client} = anthropic_client:new(#{tracing => Trace}),
    Models = anthropic_client_models:list(Client, #{limit => 1}),
    ok = anthropic_client:close(Client),
    Models.
```

## Related documentation

- [Get Anthropic SDK spans (Claude documentation)](https://platform.claude.com/docs/en/manage-claude/opentelemetry/sdk)
- [Erlang documentation index](../README.md)
- [Client lifecycle and extensions](../reference/client.md#client-lifetime-and-extensions)
