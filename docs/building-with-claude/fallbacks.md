# Refusals and fallback

## Refusals and fallback

Inspect the Message stop reason and any service-provided stop details. A transport retry and a fallback to another model are separate decisions. The pinned Python beta wire contract accepts a list of fallback model definitions or the string `"default"`. The Erlang named option is currently narrower. A complete fallback policy must follow the supported service model and handle the returned outcome. The local SDK does not implement the complete refusal-detection and fallback-middleware workflow.

## Fallback credit

The pinned beta contract has a bare string token and an object form with binary `token` and optional `mode` (`strict` or `best_effort`). The Erlang named option describes the object form. For that form, include `<<"fallback-credit-2026-07-01">>` in `betas` where supported. Service redemption, pricing and eligibility are handled by Claude. No live redemption was run for this guide.

## Streaming refusals

Inspect the final Message from the typed stream and close the handle afterwards. Text already delivered to a caller remains delivered. The SDK supplies no automatic buffering, refusal redaction or replay policy. A new live refusal/fallback workflow was not run for this guide.

## SDK fallback middleware

Support is planned for a future release. It is not available in the current version.

The planned middleware scope covers refusal and capacity handling, credit-token propagation and sticky fallback state. Generic SDK transport retries do not provide this workflow.

## Related documentation

- [Refusals and fallback (Claude documentation)](https://platform.claude.com/docs/en/build-with-claude/refusals-and-fallback)
- [Fallback credit (Claude documentation)](https://platform.claude.com/docs/en/build-with-claude/fallback-credit)
- [Streaming refusals (Claude documentation)](https://platform.claude.com/docs/en/test-and-evaluate/strengthen-guardrails/handle-streaming-refusals)
- [Erlang documentation index](../README.md)
- [Messages request options](../reference/request-options.md)
