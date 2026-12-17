# Memory tool

### Memory tool with application storage

`anthropic_memory_tool:new(Handlers, Options)` returns `{ok, Tool}` for use in beta runner `tools`. The required handler keys are `view`, `create`, `str_replace`, `insert`, `delete` and `rename`. Each callback receives a typed command map and the tool context containing its cancellation reference and monotonic deadline. It returns an ordinary tool result. An invalid command produces an error block without invoking a handler.

`Options` accepts an optional `cache_control` wire map. The constructor does no I/O. The application owns storage, resolves paths and applies its storage limits. `anthropic_memory_tool:clear/2` invokes the optional administrative callback under the supplied tool context. Without that callback it returns `{error, clear_not_supported}`.

`anthropic_local_memory:open(BaseDir, #{max_file_bytes => Max})` provides a filesystem-backed store. `BaseDir` is a trusted existing directory supplied by the application. The store creates its `memories` child when needed. Call `anthropic_local_memory:open(Options)` to explicitly open the default `./memory/memories` relative to the BEAM working directory. Opening creates missing directories and keeps existing contents. Client creation does not open a local memory store. File reads and writes default to a 1 MiB limit per file. Use `anthropic_local_memory:tool/1` in the runner's tool list. Symlinks, special files and traversal components are rejected as command targets. Recursive delete unlinks any symbolic links inside the selected directory without following them. Edits and new files publish completed bytes from temporary siblings. The application coordinates other writers to the same directory. `anthropic_local_memory:clear/2` explicitly removes the store's contents within the supplied tool operation context.

## Run the local memory tool

The store is returned for later turns. Its files intentionally persist. Clear only the store the application owns when it no longer needs that memory.

Add `src/memory_guide.erl` to your application. Its caller owns the Client.

```erlang
-module(memory_guide).
-export([run/1]).

run(Client) ->
    {ok, Store} = anthropic_local_memory:open(#{}),
    {ok, Runner} = anthropic_client_beta_messages:tool_runner(Client, #{
        model => <<"claude-sonnet-5-5">>, max_tokens => 1024,
        messages => [#{role => <<"user">>, content => <<"Remember that I prefer metric units.">>}],
        tools => [anthropic_local_memory:tool(Store)]
    }, #{max_iterations => 4}),
    Outcome = anthropic_tool_runner:until_done(Runner),
    ok = anthropic_tool_runner:close(Runner),
    {Outcome, Store}.
```

## Related documentation

- [Memory tool (Claude documentation)](https://platform.claude.com/docs/en/agents-and-tools/tool-use/memory-tool)
- [Erlang documentation index](../README.md)
- [Tool overview](overview.md)
