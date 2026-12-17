# Code execution

The service code execution tool runs in a Claude-managed container. Versioned definitions and container fields are part of Messages payloads. The Erlang SDK has no local container execution backend for that service. Review supported model, tool version, files and reuse rules before sending requests. The optional local Bash helper is a separate application-side tool.

For the upstream file workflow, use a supported versioned code-execution definition, provide eligible file identifiers, and read output in the server tool result. If that result includes a generated file identifier, download it using the Files API only when eligible. The [Skills quickstart](../skills/getting-started.md) applies that sequence to a presentation. It was not run live.

## Run code on the service

Use a model and workspace eligible for the versioned tool. The service owns the execution container.

Add `src/code_execution_guide.erl` to your application. Its caller owns the Client.

```erlang
-module(code_execution_guide).
-export([run/1]).

run(Client) ->
    {ok, #{<<"content">> := Blocks, <<"stop_reason">> := Stop}} =
        anthropic_client_messages:create(Client, #{
            model => <<"claude-sonnet-5-5">>, max_tokens => 1024,
            tools => [#{type => <<"code_execution_20260521">>, name => <<"code_execution">>}],
            messages => [#{role => <<"user">>, content => <<"Use code execution to compute the sum of the integers 1 through 100.">>}]
        }),
    Results = [B || #{<<"type">> := <<"bash_code_execution_tool_result">>} = B <- Blocks],
    #{stop_reason => Stop, results => Results, content => Blocks}.
```

## Related documentation

- [Code execution tool (Claude documentation)](https://platform.claude.com/docs/en/agents-and-tools/tool-use/code-execution-tool)
- [Erlang documentation index](../README.md)
- [Tool overview](overview.md)
