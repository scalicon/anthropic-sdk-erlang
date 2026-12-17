# Agent Skills

## Overview

The Skills API manages skills and their versions. Upload files to a custom skill using relative multipart filenames. Attaching the skill to an eligible request or session is separate from uploading it. For local Session Skills installation, see the [API and cleanup contract](api.md).

## Best practices

Keep the instructions in `SKILL.md` and package referenced files within the skill directory. Use the upstream authoring guide for versioning and validation.

## Skills for enterprise

Workspace or enterprise settings determine which skills are available and who can use or update them. The SDK forwards credentials and provides no entitlement or distribution controls of its own.

## Related documentation

- [Overview (Claude documentation)](https://platform.claude.com/docs/en/agents-and-tools/agent-skills/overview)
- [Best practices (Claude documentation)](https://platform.claude.com/docs/en/agents-and-tools/agent-skills/best-practices)
- [Skills for enterprise (Claude documentation)](https://platform.claude.com/docs/en/agents-and-tools/agent-skills/enterprise)
- [Erlang documentation index](../README.md)
- [Files and upload ownership](../working-with-files/files-api.md)
