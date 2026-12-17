# Cache diagnostics

In Messages Params, pass `diagnostics => #{previous_message_id => PreviousId}` to request diagnostics relative to an earlier Message ID. Inspect the returned `<<"diagnostics">>` field when present. Service eligibility and which differences it reports are upstream concerns.



Carry each returned Message ID forward to the next request if diagnosing a conversation. A missing diagnostics field is different from a reported cache miss. For streams, wait for the final Message and release the stream after reading diagnostics.

## Compare consecutive requests

Pass a complete Messages Params map. An absent diagnostics field returns error from maps:find/2. It does not prove a cache miss.

Add `src/cache_diagnostics_guide.erl` to your application. Its caller owns the Client.

```erlang
-module(cache_diagnostics_guide).
-export([run/2]).

run(Client, Params) ->
    {ok, #{<<"id">> := PreviousId}} = anthropic_client_messages:create(Client, Params),
    {ok, Reply} = anthropic_client_messages:create(Client, Params#{
        diagnostics => #{previous_message_id => PreviousId}
    }),
    maps:find(<<"diagnostics">>, Reply).
```

## Related documentation

- [Cache diagnostics (Claude documentation)](https://platform.claude.com/docs/en/build-with-claude/cache-diagnostics)
- [Erlang documentation index](../README.md)
- [Messages parameters](../building-with-claude/messages.md#params)
