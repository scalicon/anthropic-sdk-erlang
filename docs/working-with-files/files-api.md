# Files API and inline sources

<a name="files-and-skills"></a>

## Files operations

`anthropic_client_files:list/2,3` accepts `ids`, `limit` and `page`. Select `mode => page` for the service's opaque cursor. The `retrieve_metadata/2,3`, `download/2,3` and `delete/2,3` functions take `#{file_id := FileId}`. Download returns the original binary bytes. Explicit `raw` and `lazy` modes return Response and Body respectively.

Use `anthropic_client_files:upload/2,3` with `#{file => #{source => #{bytes => Bytes}, filename => <<"upload.bin">>}}`. File and producer sources use the same ownership and replay rules as [multipart requests](../reference/multipart.md#multipart-requests). Optional `expires_in_seconds` sets the file's lifetime. Extra form fields override the named expiration.

`anthropic_client_beta_files` provides the same operations and response modes. Its list parameters accept `scope_id`. Every operation accepts an optional `betas` list of binary flags. Explicit `anthropic-beta` headers take precedence over these flags. The `workspace_id` option sets the workspace header.

### Inline base64 sources

Create, count_tokens, parse and stream, including nested Messages in a batch, accept explicit inline data in a base64 source object:

```text
#{type => <<"base64">>, media_type => <<"image/png">>, data => #{file => Path}}
#{type => <<"base64">>, media_type => <<"image/png">>, data => #{bytes => RawBytes}}
```

A binary directly in `data` is already encoded. File paths are used only inside an explicit file source. Source preparation happens once after merging body extras, before credentials and network sends. Query options do no file I/O. Only regular files are read. With a file source the SDK owns its read descriptor. Errors expose a field path, budget or I/O reason and cleanup status.

The optional `inline_source_limits` map can be set on the Client, a Client view or a supported resource call, with per-key overrides in that order. `max_source_raw_bytes` and `max_total_raw_bytes` default to 6 MiB each. `max_source_base64_bytes` and `max_total_base64_bytes` default to 8 MiB each. Raw and padded base64 totals are each counted across all explicit sources in one request. Each occurrence charges `4 * ceil(raw_bytes / 3)` base64 bytes. The range is 0–4,294,967,295 bytes per key. Missing or undefined inherits; zero permits empty inputs under that budget. These configurable SDK defaults apply to explicit sources. Ready strings, other JSON and multipart limits are independent.

## Download prerequisites

A successful download requires a file the service marks downloadable and credentials for its workspace. A successful list or upload does not establish that condition. Positive download remains NOT RUN in the example ledger.

## Upload and reference a PDF

Pass bytes from a PDF you own. The function returns the Message and deletion outcomes separately. Uploading input does not make it downloadable.

Add `src/files_guide.erl` to your project. Pass an open Client. Its caller closes the Client when finished.

```erlang
-module(files_guide).
-export([run/2]).

run(Client, PdfBytes) ->
    {ok, #{<<"id">> := FileId}} = anthropic_client_files:upload(Client, #{
        file => #{filename => <<"document.pdf">>, content_type => <<"application/pdf">>,
                  source => #{bytes => PdfBytes}}
    }),
    Outcome = anthropic_client_messages:create(Client, #{
        model => <<"claude-sonnet-5-5">>, max_tokens => 512,
        messages => [#{role => <<"user">>, content => [
            #{type => <<"document">>, source => #{type => <<"file">>, file_id => FileId}},
            #{type => <<"text">>, text => <<"Summarize this PDF.">>}
        ]}]
    }),
    Cleanup = anthropic_client_files:delete(Client, #{file_id => FileId}),
    {Outcome, Cleanup}.
```

## Related documentation

- [Files API (Claude documentation)](https://platform.claude.com/docs/en/build-with-claude/files)
- [Runnable Files example and prerequisites](../../examples/README.md#sdkcatalog_and_fileserl)
- [Erlang documentation index](../README.md)
- [Multipart requests](../reference/multipart.md)
