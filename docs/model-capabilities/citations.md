# Citations

Enable citations on a supported document block. Keep the response's `citations` entries attached to their text block so the application can resolve the cited document and source location. Citation locations vary with source type.



## Read cited locations

Inspect citation type and location with the text that introduced it. Plain text can refer to character ranges, PDFs to pages, and custom document content to block ranges. Preserve document order through follow-up turns. The current service constraints for combining citations with other output modes are described in the upstream feature compatibility notes.

## Send the source and read the answer

Add `src/citation_guide.erl` to your project. Pass an open Client. Its caller closes the Client when finished.

```erlang
-module(citation_guide).
-export([run/2]).

run(Client, Input) ->
    Block = #{type => <<"document">>, source => #{type => <<"text">>, media_type => <<"text/plain">>, data => Input}, citations => #{enabled => true}},
    {ok, #{<<"content">> := Blocks}} = anthropic_client_messages:create(Client, #{
        model => <<"claude-sonnet-5-5">>, max_tokens => 512,
        messages => [#{role => <<"user">>, content => [
            Block, #{type => <<"text">>, text => <<"Summarize and cite this document.">>}
        ]}]
    }),
    [{Answer, maps:get(<<"citations">>, Item, [])} || #{<<"type">> := <<"text">>, <<"text">> := Answer} = Item <- Blocks].
```

## Related documentation

- [Citations (Claude documentation)](https://platform.claude.com/docs/en/build-with-claude/citations)
- [Erlang documentation index](../README.md)
- [Messages request and result](../building-with-claude/messages.md)
