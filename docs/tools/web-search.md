# Web search

Use the [buffered web search example](../../examples/README.md#web_searcherl) or the [streamed web search example](../../examples/README.md#web_search_streamerl) with a workspace and model that permit search. The server executes search. Inspect the search tool result, citations and final text. A search result followed by `max_tokens` can leave the final answer incomplete. Close the typed stream and the owning Client.

## Search and inspect citations

Add `src/web_search_guide.erl` to your application. Its caller owns the Client.

```erlang
-module(web_search_guide).
-export([run/1]).

run(Client) ->
    {ok, #{<<"content">> := Blocks, <<"stop_reason">> := Stop}} =
        anthropic_client_messages:create(Client, #{
            model => <<"claude-sonnet-5-5">>, max_tokens => 4096,
            tools => [#{type => <<"web_search_20250305">>, name => <<"web_search">>, max_uses => 3}],
            messages => [#{role => <<"user">>, content => <<"Find recent renewable energy research and cite the sources.">>}]
        }),
    Search = [Result || #{<<"type">> := <<"web_search_tool_result">>} = Result <- Blocks],
    Text = [{Answer, maps:get(<<"citations">>, Block, [])} ||
        #{<<"type">> := <<"text">>, <<"text">> := Answer} = Block <- Blocks],
    #{stop_reason => Stop, search_results => Search, answer => Text}.
```

## Related documentation

- [Web search tool (Claude documentation)](https://platform.claude.com/docs/en/agents-and-tools/tool-use/web-search-tool)
- [Erlang documentation index](../README.md)
- [Tool overview](overview.md)
