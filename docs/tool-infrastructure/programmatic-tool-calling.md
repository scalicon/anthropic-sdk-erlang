# Programmatic tool calling

Supported tool definitions can carry `allowed_callers`. This is a wire setting for the service's code execution flow, separate from dispatch by a Messages runner. Check the required server tool version, model and permitted caller names in the service guide. The current Erlang SDK has no dedicated programmatic calling workflow.

## Declare the permitted caller

The service can return a tool call with caller metadata and a container ID. Execute only the client tool your application owns. Send its tool result under the observed call ID and keep the container identifier when continuing.

Add `src/programmatic_tool_guide.erl` to your application. Its caller owns the Client.

```erlang
-module(programmatic_tool_guide).
-export([run/1]).

run(Client) ->
    Query = #{name => <<"query_database">>, description => <<"Look up a sample department budget">>,
              allowed_callers => [<<"code_execution_20260120">>],
              input_schema => #{<<"type">> => <<"object">>,
                  <<"properties">> => #{<<"department">> => #{<<"type">> => <<"string">>}},
                  <<"required">> => [<<"department">>]}},
    anthropic_client_messages:create(Client, #{
        model => <<"claude-sonnet-5-5">>, max_tokens => 2048,
        tools => [#{type => <<"code_execution_20260120">>, name => <<"code_execution">>}, Query],
        messages => [#{role => <<"user">>,
            content => <<"Use the database tool from code execution to compare engineering and operations.">>}]
    }).
```

## Related documentation

- [Programmatic tool calling (Claude documentation)](https://platform.claude.com/docs/en/agents-and-tools/tool-use/programmatic-tool-calling)
- [Erlang documentation index](../README.md)
- [Messages runner](../tools/tool-runner.md)
