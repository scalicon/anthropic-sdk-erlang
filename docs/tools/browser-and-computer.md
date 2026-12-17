# Browser and computer tools

### Browser and computer toolsets

`anthropic_beta_toolsets:browser(Driver, Options)` and `anthropic_beta_toolsets:computer(Driver, Options)` construct borrowed-driver toolsets for beta Messages. Drivers declare the member names they implement and a function `execute(Action, Context)`. Browser drivers also provide `state(Context)` for current tabs and state changes. The SDK never opens a browser or desktop on the application's behalf.

| Option | Purpose |
|---|---|
| `configs` | Per-member definitions. |
| `confirm` | Application approval, returning `true`, `false` or `{error, Text}`. |
| `url_policy`, `file_policy` | Browser policy callbacks for URLs, uploads and download path disclosure. |
| `tool_configs => #{cache_control => Value}` | Toolset wire cache settings. Omission leaves the field absent. Explicit `null` sends JSON null. |

The input descriptor is selected by family and member. The SDK validates it and applies the policies before invoking the driver. Invalid input reports the first field problem without repeating the rejected value. The action exposes the validated `input` and the original `raw_input` separately. A call from a Messages runner also includes its observed `tool_use` block, including caller metadata when present. Drivers use `input` for execution, including normalized history commands and approved upload paths. For local execution the driver determines coordinate-list lengths and supported durations and scroll amounts. The OpenAPI bounds still apply to strict validation of API payloads.

Screenshot driver results require binary `data`. Omit `media_type` for `image/png`, or supply `image/jpeg`, `image/gif` or `image/webp`. The driver supplies the base64 data. The SDK forwards that binary unchanged.

Browser upload paths and document IDs require an explicit file policy. URL and upload policies receive the validated input's named `tab_id`, or `undefined` when absent or empty. Browser confirmation receives `tab_id` and `tab_url` from the last validated state report. If the input names no tab, confirmation uses the active tab. A named tab absent from the report keeps its ID and has `undefined` for the URL. Browser state is read after a refused action as well as after a successful one. Download paths are disclosed only when the file policy approves them.

`anthropic_browser_file_policy:new/1` builds a default-deny policy for application-owned Unix directories. Pass its `callbacks/1` result as the Browser `file_policy` option. Configure existing absolute `upload_roots`, an `upload_document_ids` allowlist and a separate existing `download_dir`. Download path disclosure requires `expose_download_paths => true`. The constructor rejects overlap in either direction. Upload and disclosure checks refuse symlinks and traversal. Relative paths are refused. The driver still owns the browser and decides where downloads are written.

Pass the handle in a Messages runner's `tools` list or call `anthropic_beta_toolset:execute/3` directly. The runner routes a member by `toolset_name` without shadowing a named custom tool. A call naming a tab is passed to the driver even if the current tab report omits it. The driver can return `{error, Text}` for a missing tab, and the runner publishes that text as an ordinary tool failure. A driver may also return `{error, Blocks}` with ordered text or media blocks. Error results sent to Messages contain only text. Decoder and driver contract errors such as `{toolset_usage, invalid_browser_state}` terminate the runner without sending a fabricated tool result. Close the SDK handle with `anthropic_beta_toolset:close/1`. It cancels an active local callback and waits for its termination, returning `{error, cleanup_timeout}` if the barrier does not complete. A close from the callback itself returns `{ok, pending}` once the toolset stops admission. It gives the callback time to return and discards its result. An external close can wait for confirmed termination within the same budget. Driver session cleanup remains with the application.

## Computer use tool

A computer tool definition describes supported actions. Supply an application-owned desktop driver to execute them. The [local toolset example](../../examples/README.md#sdklocal_toolseterl) uses a synthetic driver.

## Browser use tool

Supply the browser driver, tab state and application file policy. The SDK can release its callback work, while the browser session remains application-owned.

For the upstream execution loop, inspect each requested action, enforce application policy, then return the approved action's result or refusal under the tool-use ID. Browser tab actions and computer screenshots require different driver capabilities. Keep an isolated application-controlled session, especially when content is untrusted.

## Exercise a synthetic driver

This driver returns a fixed position and never touches a desktop. Real screenshots, input and desktop lifecycle belong to the application driver.

Add `src/synthetic_computer_guide.erl` to your application. The synthetic driver runs without a Client.

```erlang
-module(synthetic_computer_guide).
-export([run/0]).

run() ->
    Driver = #{members => [<<"cursor_position">>],
               execute => fun(#{member := <<"cursor_position">>}, _) ->
                   {ok, #{<<"x">> => 12, <<"y">> => 34}}
               end},
    {ok, Computer} = anthropic_beta_toolsets:computer(Driver, #{}),
    Context = #{ref => make_ref(), deadline => erlang:monotonic_time(millisecond) + 1000},
    Call = #{id => <<"local">>, name => <<"cursor_position">>, input => #{}},
    Position = anthropic_beta_toolset:execute(Computer, Call, Context),
    {Position, anthropic_beta_toolset:close(Computer)}.
```

## Related documentation

- [Browser and computer use (SDK) (Claude documentation)](https://platform.claude.com/docs/en/agents-and-tools/tool-use/browser-use-sdk)
- [Computer use tool (Claude documentation)](https://platform.claude.com/docs/en/agents-and-tools/tool-use/computer-use-tool)
- [Browser use tool (Claude documentation)](https://platform.claude.com/docs/en/agents-and-tools/tool-use/browser-use-tool)
- [Erlang documentation index](../README.md)
- [Tool overview](overview.md)
