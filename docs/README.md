# Anthropic SDK for Erlang documentation

Start with the [Quickstart](first-steps/quickstart.md). Use the [API reference](API.md) for native SDK contracts, the [Python mapping](PYTHON-ERLANG-API-MAPPING.md) for pinned source definitions, and the [runnable examples](../examples/README.md) for complete scenarios.

[HexDocs](https://hexdocs.pm/anthropic_sdk_erlang/) provides the generated module, function and type reference. [Guides](https://scalicon.github.io/anthropic-erlang/sdk/latest/) contains the topic guides. See [Release notes](RELEASE_NOTES.md) for the 0.1.0 release.

## First steps

- [Quickstart](first-steps/quickstart.md)
- [Connect to the API](first-steps/authentication.md)

## Building with Claude

- [Features overview](building-with-claude/overview.md)
- [Using the Messages API](building-with-claude/messages.md)
- [Stop reasons and fallback](building-with-claude/stop-reasons.md)
- [Refusals and fallback](building-with-claude/fallbacks.md#refusals-and-fallback)
- [Fallback credit](building-with-claude/fallbacks.md#fallback-credit)
- [Text watermark](building-with-claude/text-watermark.md)

## Model capabilities

- [Task budgets (beta)](model-capabilities/task-budgets.md)
- [Fast mode](model-capabilities/fast-mode.md)
- [Structured outputs](model-capabilities/structured-outputs.md)
- [Citations](model-capabilities/citations.md)
- [Streaming Messages](model-capabilities/streaming.md)
- [Batch processing](model-capabilities/batch-processing.md)
- [Search results](model-capabilities/search-results.md)
- [Streaming refusals](building-with-claude/fallbacks.md#streaming-refusals)
- [Multilingual support](model-capabilities/multilingual.md)
- [Embeddings](model-capabilities/embeddings.md)
- [Effort](model-capabilities/thinking.md#effort)
- [Thinking](model-capabilities/thinking.md#extended-thinking)

## Tools

- [Overview](tools/overview.md#overview)
- [How tool use works](tools/overview.md#how-tool-use-works)
- [Tutorial: Build a tool-using agent](tools/tutorial.md)
- [Define tools](tools/function-tools.md#define-tools)
- [Handle tool calls](tools/function-tools.md#handle-tool-calls)
- [Parallel tool use](tools/parallel-tool-use.md)
- [Tool runner (SDK)](tools/tool-runner.md)
- [Strict tool use](tools/strict-tool-use.md)
- [Server tools](tools/server-tools.md)
- [Web search tool](tools/web-search.md)
- [Web fetch tool](tools/web-fetch.md)
- [Code execution tool](tools/code-execution.md)
- [Advisor tool](tools/advisor.md)
- [Tool search tool](tools/tool-search.md)
- [Memory tool](tools/memory.md)
- [Bash tool](tools/bash.md)
- [Text editor tool](tools/workspace.md)
- [Browser and computer use (SDK)](tools/browser-and-computer.md#browser-and-computer-toolsets)
- [Computer use tool](tools/browser-and-computer.md#computer-use-tool)
- [Browser use tool](tools/browser-and-computer.md#browser-use-tool)
- [Troubleshooting](tools/troubleshooting.md)
- [Async tools](tools/async-tools.md)

## Tool infrastructure

- [Tool reference](tools/reference.md)
- [Manage tool context](tool-infrastructure/context.md)
- [Tool combinations](tool-infrastructure/combinations.md)
- [Tool use with prompt caching](context-management/prompt-caching.md#tool-use-with-prompt-caching)
- [Programmatic tool calling](tool-infrastructure/programmatic-tool-calling.md)
- [Fine-grained tool streaming](tool-infrastructure/fine-grained-streaming.md)

## Context management

- [Context windows](context-management/overview.md)
- [Context editing](context-management/context-editing.md)
- [Prompt caching](context-management/prompt-caching.md)
- [Message threads](context-management/message-threads.md)
- [Mid-conversation messages](context-management/mid-conversation-messages.md)
- [Build an orchestration mode](context-management/orchestration.md)
- [Cache diagnostics](context-management/cache-diagnostics.md)
- [Token counting](context-management/token-counting.md)
- [Compaction](context-management/compaction.md)

## Working with files

- [Files API](working-with-files/files-api.md)
- [PDF support](working-with-files/pdf.md)
- [Images and vision](working-with-files/images.md)

## Skills

- [Overview](skills/overview.md#overview)
- [Quickstart](skills/getting-started.md)
- [Best practices](skills/overview.md#best-practices)
- [Skills for enterprise](skills/overview.md#skills-for-enterprise)
- [Skills in the API](skills/api.md)

## MCP

- [Remote MCP servers](mcp/remote-servers.md#remote-mcp-servers)
- [MCP connector](mcp/remote-servers.md#mcp-connector)

## MCP tunnels

- [Overview](mcp/tunnels.md#overview)
- [Claude Platform](mcp/tunnels.md#claude-platform)
- [Claude Enterprise](mcp/tunnels.md#claude-enterprise)

## OpenTelemetry

- [Overview](observability/overview.md)
- [Get Anthropic SDK spans](observability/tracing.md)
- [Get Claude API spans](observability/api-spans.md)

## Claude on cloud platforms

- [Amazon Bedrock (mantle)](cloud-platforms/bedrock.md#amazon-bedrock-mantle)
- [Amazon Bedrock (runtime)](cloud-platforms/bedrock.md#amazon-bedrock-runtime)
- [Claude Platform on AWS](cloud-platforms/claude-platform-on-aws.md)
- [Microsoft Foundry](cloud-platforms/foundry.md)
- [Google Cloud](cloud-platforms/google-cloud.md)

## Native SDK reference

- [Client configuration and lifecycle](reference/client.md)
- [Concurrent requests](reference/concurrency.md)
- [Errors and retries](reference/errors.md)
- [Limits of the SDK](reference/limitations.md)
- [Models and serialization](reference/models-and-serialization.md)
- [Multipart requests](reference/multipart.md)
- [Pagination](reference/pagination.md)
- [Request options](reference/request-options.md)
- [Resource directory](reference/resources.md)
- [Raw Response and Body](reference/response-and-body.md)
- [Streaming reference](reference/streaming.md)
- [Webhooks](reference/webhooks.md)

## Managed Agents

- [Managed Agents](managed-agents/overview.md)
- [Managed Sessions and tools](managed-agents/sessions.md)
- [Environment workers](managed-agents/workers.md)

## Application helpers

- [Local MCP adapters](mcp/local-adapters.md)

## Related documentation

- [Claude documentation](https://platform.claude.com/docs/en/get-started)
- [API reference](API.md)
- [Runnable examples](../examples/README.md)
