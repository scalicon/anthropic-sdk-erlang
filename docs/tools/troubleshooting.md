# Tool troubleshooting

| Symptom | Check |
|---|---|
| No final answer with `max_tokens` | The response may end before tool arguments or final text finish. Inspect the stop reason and completed content blocks. |
| Tool call does not dispatch | Verify the name, registration and whether the definition contains a local callable. |
| Tool returned an ordinary error | Check the `tool_result` block's `is_error` and preserve the matching tool-use ID. |
| Runner stops on timeout or ownership error | Verify the process that owns the runner and check the request and callback deadlines. |
| Cleanup is pending or unconfirmed | Handle it separately from the original tool, transport or validation error. |

## Related documentation

- [Troubleshooting (Claude documentation)](https://platform.claude.com/docs/en/agents-and-tools/tool-use/troubleshooting-tool-use)
- [Erlang documentation index](../README.md)
- [Tool overview](overview.md)
