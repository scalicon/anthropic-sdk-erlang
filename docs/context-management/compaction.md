# Compaction

Service-side compaction and runner-scheduled summarization have separate controls. Select service support by model and beta before passing a compaction configuration.

### Scheduled conversation compaction

`anthropic_tool_runner:compact_before_next_turn(Runner, Config)` schedules one summary request. Pass `null` for the default configuration or `#{type => <<"summarize">>, instructions => Text}` to supply instructions. A second call replaces the pending configuration. A conflicting server-side compaction edit returns `{error, conflicting_compaction_edit}`. Invalid instructions or a different type return `{error, invalid_compaction}`.

The call performs no I/O. Supply the compaction beta in the runner's Messages parameters as required by the API. The runner resumes unfinished turns before summarizing and includes completed tool results in the history. The summary is yielded through the runner's selected buffered or streaming mode. A summary with no content preserves the original history.

Use `anthropic_message_thread:tool_runner(Thread, Options)` to start a runner from an existing thread view. The options are `stream` (default `false`), `max_iterations` (default `infinity`) and `request` for turn options. The runner uses the existing continuation without changing the original Erlang view. It borrows the Client. Close the runner with `anthropic_tool_runner:close/1`.

When the service records a `fallback_message` iteration, the next Thread turn starts a fresh server thread with the recorded history. A returned container ID is reused if no ID was selected. When the request supplies a container map, the SDK fills an absent, null or empty ID and preserves the other fields, including skills.

## Choose a compaction method

Use service-side compaction when supported and appropriate for the model. Retain the relevant returned content when continuing. If the application owns history, retain its original data separately and decide when to summarize or discard older turns. The scheduler described above stages a runner action for a later turn and does not increase a model's context limit.

## Compare service compaction and runner scheduling

Supply a history long enough for compaction and a model eligible for the service beta. Retain returned compaction blocks for continuation. An accepted request can return ordinary text without compacting. For an existing Messages runner, stage compaction separately.

Add `src/compaction_guide.erl` to your application. Its caller owns the Client.

```erlang
-module(compaction_guide).
-export([run/3, schedule/1]).

run(Client, Model, History) ->
    {ok, Reply} = anthropic_client_beta_messages:create(Client, #{
        model => Model, max_tokens => 1024, messages => History,
        betas => [<<"compact-2026-01-12">>],
        context_management => #{edits => [#{type => <<"compact_20260112">>}]}
    }),
    {maps:get(<<"stop_reason">>, Reply), maps:get(<<"content">>, Reply)}.

schedule(Runner) ->
    anthropic_tool_runner:compact_before_next_turn(Runner, #{type => <<"summarize">>}).
```

## Related documentation

- [Compaction (Claude documentation)](https://platform.claude.com/docs/en/build-with-claude/compaction)
- [Erlang documentation index](../README.md)
- [Messages parameters](../building-with-claude/messages.md#params)
