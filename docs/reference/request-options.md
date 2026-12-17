# Request options

Use resource-specific options or the generic request map to select wire overrides and response representations.

### Buffered generic requests

`anthropic_client:request/2` accepts a map with `method` and a binary `path`. `get/2`, `delete/2`, `post/2`, `put/2` and `patch/2` set the method and take the same options. Use `body => #{json => Value}` for JSON or `body => #{bytes => Bytes}` for raw request bytes. `copy_request/2` returns an independent descriptor with the supplied fields replaced.

Query entries are maps with a binary `name` and a binary `value` or `omit`. The URL query is the lowest layer, followed by client `default_query` and the request query. Each layer replaces all preceding values for the keys it mentions. Unmentioned values retain their order. Repeated new entries retain their order, and `omit` removes values for its key up to that point. Headers use the same replacement rule with case-insensitive names.

The default `mode => parsed` returns `{ok, Value}`. With `mode => with_metadata`, success is `{ok, #{value => Value, metadata => #{status => Code, headers => Headers}}}`; `request_id` is present when observed. Repeated response header entries are retained. For raw and lazy results, see [generic representations](response-and-body.md#generic-raw-and-body-responses).

Buffered requests accept a typed `timeout` map with `connect_ms`, `receive_ms`, and `total_ms`, all integer milliseconds. An omitted setting inherits its lower layer. Use `total_ms => undefined` to clear an inherited deadline, or `total_ms => 0` to fail before sending. A total deadline covers SDK attempts and backoff. The existing streaming consumption timeout remains a separate read contract.

<a name="beta-messages-and-message-batches"></a>

## Beta Messages options

`anthropic_client_beta_messages` exposes `create`, `count_tokens`, `parse` and `stream` in arities 2 and 3. Use the same Client for stable and beta requests. Pass `betas => [Flag, ...]` in Params, where each flag is a binary. The SDK joins flags with commas in the `anthropic-beta` header and leaves `betas` out of the JSON body. Omitting the field or using `omit` adds no caller flags; an explicit `[]` sends an empty flag value when the operation has no required flag. An operation can append its required flag. An explicit `anthropic-beta` header in Options overrides the generated value. This applies to buffered create, `create` with `stream => true`, and the `stream` helper. Options `workspace_id` and `user_profile_id` set their respective headers.

```erlang
{ok, Message} = anthropic_client_beta_messages:create(Client, #{
    model => <<"claude-haiku-4-5-20251001">>,
    max_tokens => 64,
    messages => [#{role => <<"user">>, content => <<"Say hello.">>}],
    betas => [<<"context-management-2025-06-27">>]
}).
```

## Stable resource options

Messages and Message Batches accept an optional last options map on the documented three-argument calls. The original calls retain the operation-specific buffered defaults and the existing SSE result when named `stream => true` is passed to Messages create.

| Operation | Additional representation support |
|---|---|
| `anthropic_client_messages:create/3`, `anthropic_client_messages:count_tokens/3` | `mode => raw\|lazy\|with_metadata`; named SSE create uses its raw stream handle in parsed mode. Named SSE cannot use with_metadata. |
| `anthropic_client_messages:parse/2`, `anthropic_client_messages:parse/3` | Structured parsed result, optionally with metadata. |
| `anthropic_client_messages:stream/3` | Owned message stream, opened eagerly. |
| `anthropic_client_messages_batches:create/3`, `retrieve/3`, `cancel/3`, `delete/3` | Resource raw Response, lazy Body or buffered result with metadata. |
| `anthropic_client_messages_batches:list/3` | Raw, lazy, with_metadata or `mode => page` for an immutable cursor Page. |
| `anthropic_client_messages_batches:results/3` | Raw/lazy/with_metadata for the download hop, or a decoded JSONL list in parsed mode. Fold lazy JSONL with `anthropic_body:fold_jsonl/3`. |

Pass ordered `headers` and `query` maps in lists; explicit resource options override Client and named resource settings. Operation-supported `workspace_id` and `user_profile_id` go to headers. `timeout` uses milliseconds and `max_retries` overrides the Client default on the new calls. `validation => strict` opts into the operation's wire descriptor where present. `mode => raw` returns a bounded Response and `mode => lazy` returns an owned Body. Handle errors and always close a Body after use. These representations expose bytes; parsing them does not implicitly create the Python SSE/JSONL wrapper. Raw/lazy `limits` retain the ranges in [body limits](response-and-body.md#body-and-upload-limits).

The Batches results caller retrieves the batch before downloading `results_url`. Only workspace selection and Client defaults apply to the retrieve. Call headers/query and connect/read/retry overrides apply to the download; a total deadline covers both. A caller may override the download's `Accept: application/binary` header. Download metadata refers only to the observed second response. Origin and redirect restrictions still apply.

## Override a named filter and retain metadata

An explicit ordered query list overrides the named limit for this request.

Add `src/resource_options_guide.erl` to your application. Its caller owns the Client.

```erlang
-module(resource_options_guide).
-export([run/1]).

run(Client) ->
    {ok, #{value := Value, metadata := Metadata}} = anthropic_client_models:list(
        Client, #{limit => 10}, #{mode => with_metadata,
            query => [#{name => <<"limit">>, value => <<"2">>}],
            timeout => #{total_ms => 5000}}
    ),
    {Value, maps:get(status, Metadata)}.
```

## Related documentation

- [Using the Messages API](https://platform.claude.com/docs/en/build-with-claude/working-with-messages)
- [Resource modes example](../../examples/README.md#sdkresource_modeserl)
- [Erlang documentation index](../README.md)
- [Pinned API mapping](../PYTHON-ERLANG-API-MAPPING.md)
