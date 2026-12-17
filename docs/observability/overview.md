# Observability

Use the [tracing callback](tracing.md) for SDK-side attempts and streams. [Telemetry destinations](api-spans.md) manage service-side export configuration. Neither makes the application an OpenTelemetry collector.

| Where events originate | What to configure | How to verify |
|---|---|---|
| Erlang SDK | A unary tracing callback on the Client | Inspect operation, retry and stream events in your application's logs. |
| Claude API | An authorized organization telemetry destination and workspace filter | Test delivery, then check the collector for service spans. |
| Application | Your instrumentation and any collector used by your system | Correlate application operations separately. The SDK callback does not propagate trace context. |

## Related documentation

- [Overview (Claude documentation)](https://platform.claude.com/docs/en/manage-claude/opentelemetry)
- [Erlang documentation index](../README.md)
- [Client lifecycle and extensions](../reference/client.md#client-lifetime-and-extensions)
