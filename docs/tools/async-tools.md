# Async tools

The service's async tools protocol has its own dispatch and continuation semantics. The current Erlang SDK does not provide a dedicated binding for that protocol. Application processes can call the SDK concurrently, and a runner can expose streamed turns. Neither mechanism implements the service async tools contract.

In the documented service flow, a tool can return a running result to keep its call open, then submit a final result under the same ID. A service wait tool can coordinate that conversation. Check model capability and platform availability before relying on it. The Erlang Messages runner has no corresponding running-result or wait-tool lifecycle.

## Related documentation

- [Async tools (Claude documentation)](https://platform.claude.com/docs/en/agents-and-tools/tool-use/async-tools)
- [Erlang documentation index](../README.md)
- [Tool overview](overview.md)
