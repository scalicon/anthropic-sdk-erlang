# Local workspace tools

### Local workspace file tools

`anthropic_agent_toolset:new(#{root => Root}, Options)` returns `{ok, Workspace}` or `{error, invalid_workspace}`. The required binary `Root` names an existing application-owned directory. An optional binary `workdir` defaults to the root. Relative file paths start at the workdir. Absolute paths must resolve within the root or a directory explicitly listed in `allowed_roots`. Relative paths start at the workdir. The SDK follows symbolic links for explicitly named file paths and checks the final target against the permitted roots before opening or creating it. Directory searches do not recurse into symlinks. Special files and link cycles are rejected. The application coordinates other writers to the workspace.

Pass `anthropic_agent_toolset:tools(Workspace)` to a Messages or Session runner. The returned tools are `read`, `write`, `edit`, `glob` and `grep`. To prepare Session Skills first, call `anthropic_agent_toolset:setup_skills(Workspace, #{client => Client, session => Session})`. It returns `{ok, Prepared, Findings}` or `{error, Reason}`. The Session snapshot takes precedence over an optional `session_id`, which otherwise requires a lookup. Missing Client or Session information leaves the workspace as-is. Repeated setup of the returned prepared view reuses its installation. Skill setup supports ZIP, TAR and TAR.GZ archives. TAR.BZ2 and TAR.XZ produce a per-skill finding with `reason => unsupported_archive`. Setup preserves existing directories it does not own. Call `anthropic_agent_toolset:close(Prepared)` to confirm cleanup of owned Skill directories. The Client and original workspace remain application-owned.

`read` returns UTF-8 text or a base64 image or document block from a recognized file signature. A text `view_range` selects inclusive one-based line numbers. Omitting it, passing `null` or passing `[]` reads the whole file. A nonempty range requires two integers. A nonpositive end reads through EOF. If a selected range exceeds the text budget, the error distinguishes one line that cannot be narrowed from a multi-line range. Writes create missing parents and publish through an atomic temporary file. Writes and edits preserve existing regular-file read, write and execute permissions. New workspace files use private permissions. Edits require one exact occurrence unless `replace_all` is true. An omitted or `null` value uses the single-occurrence rule.

Glob patterns are relative to the selected directory. A leading `./` is optional. A trailing slash selects directories, and a terminal `**` selects directories recursively, including the matching starting directory.

`Options` accepts positive byte limits up to 4294967295. Without `max_file_bytes`, reads default to 110,000 bytes and writes and edits to 256 KiB. A supplied limit also caps the raw media bytes. The separate `max_image_base64_bytes` and `max_pdf_bytes` default to 5 MiB of encoded image data and 20 MiB of raw PDF data.

`glob` and `grep` default an omitted or `null` search path to the working directory. `glob` accepts relative patterns with `*`, `?`, bracket classes and whole-component `**`. It returns up to 200 paths, newest first. `grep` uses the OTP regular-expression engine, returns path and line number, and skips binary files and lines over 2000 bytes. Searches visit up to 50000 entries. Grep returns a truncation marker when output would exceed 100 KiB. The runnable tools borrow the workspace. They do not open a shell or own a network session. Requests use their runner's cancellation reference and deadline.

The upstream editor scenario separates viewing a file from replacing text using a specific edit. Use local `read` and `edit` for those operations in an application-owned workspace. Preserve the original when an edit fails, and respect each workspace's file policy. Wire text-editor versions can define additional operations and argument names.

## Write and read in a local workspace

Pass a private test directory with no existing notes.txt. Handle closing and removing the application-owned directory separately.

Add `src/workspace_guide.erl` to your application. The workspace uses local files and needs no Client.

```erlang
-module(workspace_guide).
-export([run/1]).

run(Root) ->
    {ok, Workspace} = anthropic_agent_toolset:new(#{root => Root}, #{max_file_bytes => 1024}),
    {ok, Registry} = anthropic_tool:registry(anthropic_agent_toolset:tools(Workspace)),
    Context = #{ref => make_ref(), deadline => erlang:monotonic_time(millisecond) + 5000},
    Path = #{<<"file_path">> => <<"notes.txt">>},
    {ok, _} = anthropic_tool:result(Registry, #{
        id => <<"1">>, name => <<"write">>, input => Path#{<<"content">> => <<"one\ntwo\n">>}
    }, Context),
    Read = anthropic_tool:result(Registry, #{
        id => <<"2">>, name => <<"read">>, input => Path#{<<"view_range">> => [2, 2]}
    }, Context),
    {Read, anthropic_agent_toolset:close(Workspace)}.
```

## Related documentation

- [Text editor tool (Claude documentation)](https://platform.claude.com/docs/en/agents-and-tools/tool-use/text-editor-tool)
- [Erlang documentation index](../README.md)
- [Tool overview](overview.md)
