# Orchestration

Use Messages threads for continuation and the [Messages runner](../tools/tool-runner.md) for local tool calls. [Managed Session runners](../managed-agents/sessions.md) and [environment workers](../managed-agents/workers.md) handle their own service events and lifecycle. The application owns orchestration policy and composes these pieces. This SDK does not supply a dedicated orchestration mode for changing effort during a turn.

The upstream scenario enters and leaves a mode using mid-conversation reminders, invokes a bounded subtask and journals progress so a rerun can resume. In an Erlang application, keep mode and journal state with the application and pass only the required turn data. Track subtask completion and cancellation separately. This guide does not treat the upstream per-message effort controls, Bash execution or standing tool approval as built-in SDK orchestration.

## Related documentation

- [Build an orchestration mode (Claude documentation)](https://platform.claude.com/docs/en/build-with-claude/mid-conversation-effort-example)
- [Erlang documentation index](../README.md)
- [Messages parameters](../building-with-claude/messages.md#params)
