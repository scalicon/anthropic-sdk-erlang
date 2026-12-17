# Advisor tool

The advisor is a service-side tool with model and version constraints. The SDK does not expose a dedicated advisor runner or tested end-to-end invocation for this flow. A schema entry alone does not establish the supported nested tool configuration. Use the official guide to determine what the service currently accepts.

## Request an advisor

Use an eligible workspace and model pair. The service owns the advisor call. Inspect advisor result blocks separately from the final text.

Add `src/advisor_guide.erl` to your application. Its caller owns the Client.

```erlang
-module(advisor_guide).
-export([run/2]).

run(Client, Prompt) ->
    {ok, #{<<"content">> := Content, <<"stop_reason">> := Stop}} =
        anthropic_client_beta_messages:create(Client, #{
            model => <<"claude-sonnet-5">>, max_tokens => 16000,
            betas => [<<"advisor-tool-2026-03-01">>],
            tools => [#{type => <<"advisor_20260301">>, name => <<"advisor">>, model => <<"claude-opus-5-5">>}],
            messages => [#{role => <<"user">>, content => Prompt}]
        }),
    {Stop, Content}.
```

## Related documentation

- [Advisor tool (Claude documentation)](https://platform.claude.com/docs/en/agents-and-tools/tool-use/advisor-tool)
- [Erlang documentation index](../README.md)
- [Tool overview](overview.md)
