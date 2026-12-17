# Pagination

Use an immutable Page for service continuations. Fold explicitly when you need multiple pages.

## Generic Page

`anthropic_client:get_api_list/2` fetches the first page and returns `{ok, Page}` or `{error, PageError}`. Its second argument is `#{request := Request, kind := Kind, items => ItemMode}`. `Request` is a generic GET or POST request map with `method` and `path`; omit `body` or use a JSON object with POST. Omit `mode` or use `parsed` or `with_metadata`. The SDK captures metadata for both. The response must have a JSON `data` list. `ItemMode` defaults to `parsed` (native JSON), or use `#{descriptor := Id, validation => tolerant | strict}` for per-item projections (default `tolerant`).

| `kind` | Continuation | Additional stop conditions |
|---|---|---|
| `cursor` | `last_id` → `after_id`; with a nonempty `before_id` in the current target, `first_id` → `before_id`. | `has_more: false` |
| `token` | `next_page` → `page_token`. | `has_more: false` or empty `data` |
| `page_cursor` | `next_page` → `page`. | No additional condition. |
| `bidirectional` | `next_page` → `page`; direction is encoded by the cursor. | No additional condition. |
| `report` | `next_page` → `page`. | `has_more: false` |

A missing, null or empty cursor has no continuation. Reuse the same Client view and request options; continuation replaces its query keys and preserves unrelated entries. Built-in policies emit query continuations.

- `anthropic_page:items/1` and `anthropic_page:metadata/1` return the observed items and metadata. `has_next_page/1` returns a boolean; `next_page_info/1` returns `{ok, #{query := OrderedPairs}}` or `none`. Info can be present on a terminal page. These accessors perform no I/O.
- `anthropic_page:next/1` returns `{ok, NextPage}`, `eos` for terminal (without a request, including after Client close), or `{error, PageError}`. It performs one explicit fetch. Calling it again on the same immutable snapshot makes another request.
- `anthropic_page:fold_pages/3` takes the initial Page, a map `#{'fun' := Fun, acc := Initial}` and `#{max_pages => N, max_items => M}`. `Fun(Page, Acc)` returns `{cont, Acc1}` or `{halt, Acc1}`. The default budgets are 1,000 pages (including the first) and 100,000 items; either accepts an explicit integer in 1–4,294,967,295. The fold checks budgets and repeated continuations and returns `{ok, Acc}` or `{error, {page_fold_error, #{reason := Reason, pages := N, items := M, acc := Partial}}}`. The reason is a `PageError` or `callback_failed`.

`PageError` is `{page_error, #{reason := Reason}}` with optional observed `metadata`. Reasons include `invalid_page`, `invalid_continuation`, `client_closed`, `{dispatch, Reason}`, and the fold's `cycle`, `page_limit` and `item_limit`. `Batches.list` still returns one decoded map.

## Count models across pages

```erlang
-module(models_page_guide).
-export([run/1]).

run(Client) ->
    {ok, First} = anthropic_client_models:list(Client, #{limit => 2}, #{mode => page}),
    Count = fun(Page, Acc) -> {cont, Acc + length(anthropic_page:items(Page))} end,
    anthropic_page:fold_pages(First, #{'fun' => Count, acc => 0}, #{max_pages => 10}).
```

## Related documentation

- [Batch processing](https://platform.claude.com/docs/en/build-with-claude/batch-processing)
- [Erlang documentation index](../README.md)
- [Pinned API mapping](../PYTHON-ERLANG-API-MAPPING.md)
