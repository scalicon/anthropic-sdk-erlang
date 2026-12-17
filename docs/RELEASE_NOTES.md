# Release notes

## 0.1.0

Anthropic SDK for Erlang is a library from Scalicon for Erlang/OTP applications using the Claude API.

### Main features

- **Client and transport.** Create an independent Client or derive immutable views with shared connection pooling. Configure API keys, Bearer tokens or application credential callbacks and profiles, with explicit legacy API-key header support. The Client supports HTTP/1.1 and TLS HTTP/2, configurable retries, connect and receive timeouts, and an optional total request deadline. [Client configuration and lifecycle](reference/client.md)
- **Messages and structured outputs.** Send stable and beta Messages requests, count tokens and consume SSE events through explicit stream handles. Use tool definitions and the beta Messages runner for application tool calls. Send JSON Schema through structured output configuration and use supported beta parse and stream helpers for local projections. [Messages](building-with-claude/messages.md) · [Streaming](model-capabilities/streaming.md) · [Structured outputs](model-capabilities/structured-outputs.md) · [Tool runner](tools/tool-runner.md)
- **Resources.** Create and manage Message Batches and read JSONL results. Use stable and beta Files operations for uploads, metadata and downloads. Manage Skills and versions and install supported Session Skill archives in an application workspace. Models, User Profiles and Organization administration are available through their documented stable and beta modules. [Message Batches](model-capabilities/batch-processing.md) · [Files](working-with-files/files-api.md) · [Skills](skills/api.md) · [Resource directory](reference/resources.md)
- **Managed Agents.** Manage Agents and versions, Sessions and their events, and Environments. Session runners dispatch application tools and publish results. Environment pollers and workers claim and acknowledge work, track leases and handle cancellation and cleanup. [Managed Agents](managed-agents/overview.md) · [Sessions](managed-agents/sessions.md) · [Environment workers](managed-agents/workers.md)
- **Local tools and MCP.** Use local memory, workspace file tools and a limited Bash session for trusted commands. Adapt MCP tools from an already-open, application-owned session for use with supported runners. [Workspace tools](tools/workspace.md) · [Bash](tools/bash.md) · [Local MCP adapters](mcp/local-adapters.md)
- **Response handling and validation.** Supported operations can return response metadata, an immutable raw Response or an owner-bound lazy Body. List operations can expose immutable Pages with bounded iteration. Model descriptors support construction, serialization and optional strict validation of modeled responses. [Response and Body](reference/response-and-body.md) · [Pagination](reference/pagination.md) · [Models and serialization](reference/models-and-serialization.md)

### Installation and compatibility

The Hex package is `anthropic_sdk_erlang` and the OTP application is `anthropic`. Erlang/OTP **27 or later** is required. The configured CI matrix covers OTP **27, 28 and 29**. [Installation](../README.md#installation)

Anthropic Python SDK **v2.18.0** is the behavioral reference. Erlang APIs use native maps, tagged results and process-owned handles. The mapping documents corresponding APIs and differences. Service access depends on credentials, scopes and resource availability. Local coverage and positive live coverage are documented separately. [Python to Erlang mapping](PYTHON-ERLANG-API-MAPPING.md) · [Runnable examples](../examples/README.md)

### Known limitations

- **Transport and providers.** The built-in Client targets the direct Claude API. Dedicated cloud-provider clients, HTTP redirects, cleartext HTTP/2 and mutual TLS are outside this release. [SDK limitations](reference/limitations.md)
- **Ownership.** Closing a Client view closes its shared context. Close unconsumed Body and Stream handles from their owning process. Response modes and validation apply per operation. [Client lifecycle](reference/client.md#client-lifetime-and-extensions) · [Response and Body](reference/response-and-body.md)
- **Local MCP and Bash.** The application opens, discovers tools on and closes its MCP session. Bash runs with the BEAM user's permissions without sandboxing. Confirmed close covers the owned Bash process, and descendants can outlive it. [Local MCP adapters](mcp/local-adapters.md) · [Bash](tools/bash.md)
- **Archives and Files.** Session Skill installation supports ZIP32, TAR and TAR.GZ. TAR.BZ2, TAR.XZ and ZIP64 are unsupported. Downloads require a service-marked downloadable object and workspace credentials. Positive live Files download remains unverified. [Session Skills](skills/api.md#session-skill-installation) · [Download prerequisites](working-with-files/files-api.md#download-prerequisites)
- **Structured output validation.** Local projections use built-in descriptors. Applications can supply JSON Schema to the service through `output_config`. [Structured outputs](model-capabilities/structured-outputs.md)

### Documentation and contributions

Start with the [Quickstart](first-steps/quickstart.md) or [runnable examples](../examples/README.md). See the [documentation contents](README.md), [SDK API reference](API.md) and [contribution guide](../CONTRIBUTING.md) for usage and development.
