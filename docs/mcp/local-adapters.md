# Local MCP adapters

Wrap an already connected session for a local tool runner. The application owns discovery and connection teardown.

### Local MCP adapters

`anthropic_mcp:mcp_tool(Definition, #{adapter => Pid}, Options)` validates a tool definition and borrows a local adapter process. `Definition` requires `name` as a binary and `input_schema` as a JSON object. An omitted or `null` description is published as the empty string. An explicit binary description is preserved. Optional tool settings are `cache_control` (a map with binary `type` and optional binary `ttl`), `defer_loading`, `eager_input_streaming` and `strict` (booleans), `input_examples` (a list of JSON objects) and `allowed_callers` (a list of `direct`, `code_execution_20250825`, `code_execution_20260120` or `code_execution_20260521`). A setting of `null` is omitted from the wire definition. Explicit `false` and empty lists are retained. The content conversion helpers also omit an explicit `null` cache setting. `anthropic_mcp:call_tool/3` sends one invocation over the supplied adapter. The application owns discovery, the connected session and its teardown. Conversion helpers also work on supplied values without a session.

Create a runnable tool with an application-supplied adapter PID and pass the resulting `Tool` in the runner's `tools` list:

```erlang
{ok, Tool} = anthropic_mcp:mcp_tool(
    #{name => <<"lookup">>, input_schema => #{<<"type">> => <<"object">>}},
    #{adapter => AdapterPid},
    #{strict => false}
).
```

For a direct invocation, use `anthropic_mcp:call_tool(Tool, Arguments, Options)`. `Arguments` is a JSON object. Options defaults to an empty map, which uses `deadline => infinity` and a fresh cancellation reference. A finite `deadline` is an absolute monotonic millisecond value. Supply `cancel_ref => CancelRef` to request cancellation with `{anthropic_cancel, CancelRef}` sent to the calling process.

| Direction | Message |
|---|---|
| SDK to adapter | `{mcp_call_tool, #{name := Name, arguments := Arguments}, #{ref := Ref, reply_to := RelayPid, deadline := Deadline}}` |
| Adapter to relay | `{mcp_result, Ref, {ok, ToolValue}}` or `{mcp_result, Ref, {error, SessionError}}` |
| SDK to adapter on cancellation, deadline or owner death | `{mcp_cancel, Ref, Reason}` |
| Adapter to relay after local release | `{mcp_cancelled, Ref, confirmed}` or `{mcp_cancelled, Ref, unconfirmed}` |

Correlate each request by `Ref`. `ToolValue` is `#{content := [Content], is_error := boolean(), structured_content => JsonObjectOrNull}`. A session error can be `session_closed`, `session_unavailable`, `deadline`, `{protocol_error, IntegerCode}`, `invalid_result` or `adapter_failed`. Conversion reports `{invalid_mcp_value, Reason}` or `{unsupported_mcp_value, Reason}`. A cancellation report has `#{reason := Reason, cleanup := confirmed | unconfirmed}`. The relay waits for a result according to the invocation deadline, which can be `infinity`. If it sends a cancellation after an explicit cancel, deadline expiry or owner death, it waits up to five seconds for confirmation of local cleanup. Confirmation applies to the invocation. The application still owns the session and determines what its transport can cancel remotely.

| Helper | Input and result |
|---|---|
| `anthropic_mcp:definition/1` | A runnable tool to its wire definition map, without the adapter binding. |
| `anthropic_mcp:mcp_content/1,2` | Text, supported image or embedded resource to `{ok, Block}`. Audio and resource links return an unsupported-value error. |
| `anthropic_mcp:mcp_message/1,2` | `#{role := Role, content := Content}` to `{ok, #{role := Role, content := [Block]}}`. |
| `anthropic_mcp:mcp_resource_to_content/1,2` | `#{contents := Resources}` to the first supported resource's projected block, or a conversion error. A malformed first supported resource fails. |
| `anthropic_mcp:mcp_resource_to_file/1` | The first resource to `{ok, #{bytes := Binary}}` with optional filename and media type. No file is written. |
| `anthropic_mcp:tool_result/1` | Error results return `{error, {tool_error, Blocks}}`. Success gives `{ok, Blocks}` when ordinary content is present, or `{ok, JsonText}` for a structured-only object. |

Content maps use `#{type => text, text => Binary}`, `#{type => image, mime_type => Mime, data => Base64}` or `#{type => resource, resource => Resource}`. A resource has a binary `uri`, optional `mime_type` and one of `text` or `blob` (base64). Content projection accepts JPEG, PNG, GIF and WebP, PDF resources and UTF-8 text resources (`text/*` or unspecified MIME). Image and PDF base64 is passed through. Optional `#{cache_control => #{type := Binary, ttl => Binary}}` applies to projected content. Omit it or use `null` to leave it absent.

## Drive a local adapter without a network session

This fake adapter verifies the invocation shape. In a real application the adapter forwards the call to its own open MCP session. The application maintains a Ref-to-relay table for in-flight calls and owns adapter termination.

Add `src/mcp_adapter_guide.erl` to your application. This direct invocation needs no Anthropic Client.

```erlang
-module(mcp_adapter_guide).
-export([run/0]).

run() ->
    Adapter = spawn(fun adapter/0),
    {ok, Tool} = anthropic_mcp:mcp_tool(
        #{name => <<"lookup">>, input_schema => #{<<"type">> => <<"object">>}},
        #{adapter => Adapter}, #{}
    ),
    Result = anthropic_mcp:call_tool(Tool, #{<<"id">> => 42}, #{
        deadline => erlang:monotonic_time(millisecond) + 1000
    }),
    Adapter ! stop,
    Result.

adapter() ->
    receive
        {mcp_call_tool, #{name := <<"lookup">>, arguments := #{<<"id">> := 42}},
         #{ref := Ref, reply_to := Relay}} ->
            Relay ! {mcp_result, Ref, {ok, #{
                content => [#{type => text, text => <<"Found demo item 42">>}],
                is_error => false
            }}},
            adapter();
        stop -> ok
    end.
```

## Related documentation

- [Tool runner (SDK)](https://platform.claude.com/docs/en/agents-and-tools/tool-use/tool-runner)
- [Erlang documentation index](../README.md)
- [Beta headers and request options](../reference/request-options.md#beta-messages-and-message-batches)
