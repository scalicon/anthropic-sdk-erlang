# Limits of the SDK

## Limitations

| Area | Current scope |
|---|---|
| Providers | The Client targets the direct Anthropic API. The portable credential and buffered transport callbacks are extension points. Resource namespaces with provider names can still be Anthropic API resources. |
| HTTP | TLS peer and hostname verification are required for HTTPS. No redirect following, cleartext HTTP/2 or mutual TLS. |
| Local MCP | Integrates with an application-owned, open session through the adapter protocol. Session connection, discovery and teardown belong to the application. |
| Local Bash | Uses the BEAM user's permissions. There is no sandbox. Confirmed close covers the owned Bash process. Descendants can outlive it. |
| Skill archives | ZIP32, TAR and TAR.GZ are supported. TAR.BZ2, TAR.XZ and ZIP64 are unsupported. Existing destinations remain intact on collision. |
| Structured output | Local projection uses built-in descriptors. User JSON Schema can be sent to the API through `output_config`. |

See [cloud platform guides](../cloud-platforms/claude-platform-on-aws.md) for provider-specific boundaries and planned support.

## Related documentation

- [Erlang documentation index](../README.md)
- [Pinned API mapping](../PYTHON-ERLANG-API-MAPPING.md)
