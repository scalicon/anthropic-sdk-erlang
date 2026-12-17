# Parallel tool use

A response can request more than one tool. Preserve each call ID and match it to the corresponding result. Several requests in one Message do not imply that the Messages runner executes all callbacks concurrently. The managed Session runner has its own `max_concurrent_calls` setting and defaults to one. Applications implementing manual concurrency own their processes, cancellation and result ordering.

## Correlate calls and results

Pass the assistant content list and a dispatch function taking a name and input. This module runs the dispatches serially. Put all returned tool results into the next user message.

Add `src/parallel_calls_guide.erl` to your application. This helper does not send an HTTP request.

```erlang
-module(parallel_calls_guide).
-export([run/2]).

run(Content, Dispatch) ->
    [tool_result(Id, Dispatch(Name, Input)) ||
        #{<<"type">> := <<"tool_use">>, <<"id">> := Id, <<"name">> := Name,
          <<"input">> := Input} <- Content].

tool_result(Id, {ok, Text}) ->
    #{type => <<"tool_result">>, tool_use_id => Id, content => Text};
tool_result(Id, {error, Text}) ->
    #{type => <<"tool_result">>, tool_use_id => Id, is_error => true, content => Text}.
```

## Related documentation

- [Parallel tool use (Claude documentation)](https://platform.claude.com/docs/en/agents-and-tools/tool-use/parallel-tool-use)
- [Erlang documentation index](../README.md)
- [Tool overview](overview.md)
