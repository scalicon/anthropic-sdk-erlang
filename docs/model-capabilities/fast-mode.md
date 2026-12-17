# Fast mode

For a supported model and workspace, set `speed => <<"fast">>` in the Messages Params map. Omit it for service defaults, or use `<<"standard">>` to request standard speed explicitly. The client forwards the selected speed. It does not grant access or switch models when fast mode is refused.



## Check effective speed

Some eligible models require `fast-mode-2026-02-01`. In that case use beta Messages and include the flag in its `betas` list. Check `usage.speed` rather than assuming the selected service tier from the request. Account limits and model support can affect the result. SDK transient retry behavior is separate from any application decision to submit a standard-speed request.

## Request and check speed

Pass a model whose service contract requires the fast-mode beta shown here. For stable support omit the flag and use stable Messages. Eligibility and reported speed are decided by the service.

Add `src/fast_mode_guide.erl` to your application. Its caller owns the Client.

```erlang
-module(fast_mode_guide).
-export([run/2]).

run(Client, Model) ->
    {ok, #{<<"usage">> := Usage} = Message} =
        anthropic_client_beta_messages:create(Client, #{
            model => Model, max_tokens => 512, speed => <<"fast">>,
            betas => [<<"fast-mode-2026-02-01">>],
            messages => [#{role => <<"user">>, content => <<"Explain how solar panels work.">>}]
        }),
    {maps:find(<<"speed">>, Usage), Message}.
```

## Related documentation

- [Fast mode (Claude documentation)](https://platform.claude.com/docs/en/build-with-claude/fast-mode)
- [Erlang documentation index](../README.md)
- [Messages request and result](../building-with-claude/messages.md)
