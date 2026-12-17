# Multilingual support

Pass prompts and content as UTF-8 binaries and render returned text with Unicode-aware output. If your application receives a Unicode charlist, use `unicode:characters_to_binary/1` and handle conversion errors. Static Client credentials remain visible ASCII Erlang strings. Model language coverage belongs to the service.

## Choose the response language

Name the desired response language in the user message or system prompt. Provide source text in UTF-8 and keep identifiers or quotations in their original language if the task calls for it. Read text blocks in order, allowing for an answer with no text when Claude requests a tool.

## Ask for a specific answer language

Add `src/multilingual_guide.erl` to your application. Its caller owns the Client.

```erlang
-module(multilingual_guide).
-export([run/1]).

run(Client) ->
    {ok, #{<<"content">> := Blocks}} = anthropic_client_messages:create(Client, #{
        model => <<"claude-sonnet-5-5">>, max_tokens => 512,
        messages => [#{role => <<"user">>,
                      content => <<"Expliquez comment fonctionne un panneau solaire, en français."/utf8>>}]
    }),
    lists:foreach(fun(#{<<"type">> := <<"text">>, <<"text">> := Text}) ->
                          io:format("~ts~n", [Text]);
                     (_) -> ok
                  end, Blocks).
```

## Related documentation

- [Multilingual support (Claude documentation)](https://platform.claude.com/docs/en/build-with-claude/multilingual-support)
- [Erlang documentation index](../README.md)
- [Messages request and result](../building-with-claude/messages.md)
