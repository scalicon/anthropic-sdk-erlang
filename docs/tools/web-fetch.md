# Web fetch

Web fetch reads a specific URL through the service. For example, the pinned `web_fetch_20250910` definition uses name `web_fetch`. Add that definition to a compatible Messages request and consult the service guide before selecting the beta header, version and model. Inspect tool result blocks for fetch failures, separately from the HTTP status. The SDK does not fetch the URL locally. Live web fetch was not run for this guide.



## Read the fetch result

Use a model and workspace that support basic web fetch. Inspect tool-specific errors inside web_fetch_tool_result.

Add `src/web_fetch_guide.erl` to your application. Its caller owns the Client.

```erlang
-module(web_fetch_guide).
-export([run/1]).

run(Client) ->
    {ok, #{<<"content">> := Blocks, <<"stop_reason">> := Stop}} =
        anthropic_client_messages:create(Client, #{
            model => <<"claude-sonnet-5-5">>, max_tokens => 1024,
            tools => [#{type => <<"web_fetch_20250910">>, name => <<"web_fetch">>, max_uses => 5}],
            messages => [#{role => <<"user">>, content => <<"Summarize https://www.anthropic.com/engineering">>}]
        }),
    Fetch = [B || #{<<"type">> := <<"web_fetch_tool_result">>} = B <- Blocks],
    {Stop, Fetch, [T || #{<<"type">> := <<"text">>, <<"text">> := T} <- Blocks]}.
```

## Related documentation

- [Web fetch tool (Claude documentation)](https://platform.claude.com/docs/en/agents-and-tools/tool-use/web-fetch-tool)
- [Erlang documentation index](../README.md)
- [Tool overview](overview.md)
