# Search results

A search-result content block carries material the application has already retrieved. It does not run a search. The pinned Messages types distinguish it from the server web search tool and from citations emitted by Claude. Use the service guide for the applicable content placement and citation options. The current SDK has no dedicated retrieval or search-result assembly workflow.

## Provide sources and read the response

The upstream flow accepts search-result blocks either in a tool result or as request content where supported. Keep source URLs and titles attached to the retrieved text and enable citations on the applicable blocks. Start with URL and title data your application can verify, then read generated citation references back against those entries. The SDK does not obtain or verify the cited page.

## Send a retrieved result

Pass text that the application already retrieved. Replace the example source URL and title with the real provenance.

Add `src/search_results_guide.erl` to your application. Its caller owns the Client.

```erlang
-module(search_results_guide).
-export([run/2]).

run(Client, RetrievedText) ->
    Result = #{type => <<"search_result">>, source => <<"https://example.org/research">>,
               title => <<"Application retrieval result">>,
               content => [#{type => <<"text">>, text => RetrievedText}],
               citations => #{enabled => true}},
    {ok, #{<<"content">> := Blocks}} = anthropic_client_messages:create(Client, #{
        model => <<"claude-sonnet-5-5">>, max_tokens => 512,
        messages => [#{role => <<"user">>, content => [
            Result, #{type => <<"text">>, text => <<"Summarize and cite the retrieved material.">>}
        ]}]
    }),
    [{Text, maps:get(<<"citations">>, B, [])} ||
        #{<<"type">> := <<"text">>, <<"text">> := Text} = B <- Blocks].
```

## Related documentation

- [Search results (Claude documentation)](https://platform.claude.com/docs/en/build-with-claude/search-results)
- [Erlang documentation index](../README.md)
- [Messages request and result](../building-with-claude/messages.md)
