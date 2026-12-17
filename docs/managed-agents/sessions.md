# Managed Sessions and tools

A Session runner consumes service events and dispatches tools using an application-owned Client.

### Session tools and work leases

`anthropic_client_beta_sessions_events:tool_runner/2,3` takes `#{session_id => Id, tools => Tools}`. It opens the event stream when first advanced, reads status and history, and dispatches recognized calls. The default `max_idle` is 60000 milliseconds and the default `max_concurrent_calls` is 1. Idle expiry triggers a fresh status and history check on the borrowed Client. A newer live event supersedes that check. Refreshed active status clears an older idle observation. The native runner keeps its SSE reader during the check. An optional `environment_key` scopes its requests. Each `anthropic_session_tool_runner:next/1` returns `{ok, Dispatch}`, `eof` or `{error, Reason}`. `Dispatch` includes the observed event, tool-use ID, confirmation, result and posted flag. A denied call yields an observation without invoking a tool. `anthropic_session_tool_runner:until_done/1` drives the same runner to completion or confirmed idle, discards per-call observations, and returns `ok` or the first runner error. Use `close/1` to release the handle.

When an idle subagent stops accepting a running tool, the runner cancels its callback and reports a stopped-tool error after confirming callback cleanup. It can publish that error to an idle thread, while a terminated thread gets only the local observation. Other active threads can still publish.

Transient publication failures can be retried without running the tool again. While the runner is active, backoff is bounded and each send has its own timeout, additionally capped by an explicit `timeout.total_ms`. Each send inherits the Client's `max_retries`, while the runner independently retries transient publication failures. When stopping, the standalone send window is 300 seconds from the first attempt. A worker uses the current lease TTL. Graceful shutdown allows up to 30 seconds for already started publications to drain before cancelling outstanding work. Owner death and lease replacement cancel publication. A Session name shared by several callables dispatches to the last declared callable. An Erlang function tool can explicitly supply `on_close => fun(Context) -> ok end` in its definition. This local callback is omitted from the wire definition. Session runners invoke registered hooks in declaration order during close, with a cleanup deadline and cancellation reference in the callback context. A raised hook is logged without its payload, and later hooks can still run. Only register a hook when the runner has permission to release that resource. Messages runners and borrowed MCP sessions keep their existing ownership.

If the service rejects a tool result with HTTP 400 or 413, the runner can submit one replacement error event for the same tool-use ID within the same retry sequence. It returns that event if accepted, or the original result with `posted => false` if the replacement fails. The error text uses the observed native response body and JSON representation. Python appends its exception metadata, such as the request path.

To display a preview while reading a Session or Bedrock Session stream, pass each observed event to `anthropic_session_event:accumulate_managed_agents_event(Snapshot, Event)`. Start with `undefined`. The function returns `{ok, SnapshotOrUndefined}` or a tagged error for an out-of-order delta. The buffered `agent.message` replaces the preview, including its temporary epoch timestamp.

For leasing, mounted memory and worker shutdown, see [Environment workers](workers.md).

## Run tools or read Session events

Use an authorized Session ID. Pass registered runnable tools to the runner. For direct event reads, stay in the process that opened the stream.

Add `src/session_guide.erl` to your application. Its caller owns the Client.

```erlang
-module(session_guide).
-export([run/3, read_one/2]).

run(Client, SessionId, Tools) ->
    {ok, Runner} = anthropic_client_beta_sessions_events:tool_runner(
        Client, #{session_id => SessionId, tools => Tools}, #{max_idle => 60000}
    ),
    Outcome = anthropic_session_tool_runner:until_done(Runner),
    {Outcome, anthropic_session_tool_runner:close(Runner)}.

read_one(Client, SessionId) ->
    {ok, Stream} = anthropic_client_beta_sessions_events:stream(
        Client, #{session_id => SessionId}
    ),
    Event = anthropic_stream:next(Stream),
    {Event, anthropic_stream:close(Stream)}.
```

## Related documentation

- [Claude Managed Agents overview](https://platform.claude.com/docs/en/managed-agents/overview)
- [Erlang documentation index](../README.md)
- [Beta managed resources](../reference/resources.md#beta-managed-resources)
