# Tool use

## Overview

Choose a client tool when the application should perform the action and a server tool when Claude should run an Anthropic-managed capability. Remote MCP connects the service to a separately configured server. A local MCP adapter instead borrows an application-owned session.

## How tool use works

Send definitions with Messages. For a client `tool_use` block, dispatch by name, validate input and send an associated `tool_result` with the original tool-use ID. Keep the assistant turn in the conversation. The SDK can drive this loop through its beta Messages runner, or the application can implement it explicitly.

## Related documentation

- [Overview (Claude documentation)](https://platform.claude.com/docs/en/agents-and-tools/tool-use/overview)
- [How tool use works (Claude documentation)](https://platform.claude.com/docs/en/agents-and-tools/tool-use/how-tool-use-works)
- [Erlang documentation index](../README.md)
- [Messages tool runner](tool-runner.md)
