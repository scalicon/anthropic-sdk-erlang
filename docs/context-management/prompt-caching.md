# Prompt caching

Send a `cache_control` marker where supported. Reuse a stable prefix between calls. The service owns the cache and sets eligibility, lifetime and usage counters. The SDK has no local prompt cache.

Erlang Params fragment, with the remaining Messages fields supplied in `Params`:

```erlang
CachedParams = Params#{system => [
    #{type => <<"text">>, text => <<"Use the project glossary.">>,
      cache_control => #{type => <<"ephemeral">>}}
]}.
```

Inspect response `usage` for `cache_creation_input_tokens` and `cache_read_input_tokens` when reported. A short prompt can fall below the model's caching threshold. A transmitted marker is not evidence of a cache hit.

## Tool use with prompt caching

Stable tool definitions can participate in the cached prefix. Put `cache_control` on a supported tool definition or another eligible block. A change to cached tools or preceding content can invalidate reuse. For locally runnable tools, the definition sent to the service and the callback retained by the application are separate.

## Compare creation and reads

Pass a stable system prefix large enough for the model’s cache threshold. Both requests reuse the same prefix. The counters report what the service actually cached.

Add `src/cache_guide.erl` to your application. Its caller owns the Client.

```erlang
-module(cache_guide).
-export([run/2]).

run(Client, SystemText) ->
    Params = #{model => <<"claude-sonnet-5-5">>, max_tokens => 512,
               system => [#{type => <<"text">>, text => SystemText,
                            cache_control => #{type => <<"ephemeral">>}}]},
    [usage(Client, Params, Question) || Question <-
        [<<"Summarize the glossary.">>, <<"Which terms are related?">>]].

usage(Client, Params, Question) ->
    {ok, #{<<"usage">> := Usage}} = anthropic_client_messages:create(Client, Params#{
        messages => [#{role => <<"user">>, content => Question}]
    }),
    #{created => maps:get(<<"cache_creation_input_tokens">>, Usage, 0),
      read => maps:get(<<"cache_read_input_tokens">>, Usage, 0)}.
```

## Related documentation

- [Tool use with prompt caching (Claude documentation)](https://platform.claude.com/docs/en/agents-and-tools/tool-use/tool-use-with-prompt-caching)
- [Prompt caching (Claude documentation)](https://platform.claude.com/docs/en/build-with-claude/prompt-caching)
- [Erlang documentation index](../README.md)
- [Messages parameters](../building-with-claude/messages.md#params)
