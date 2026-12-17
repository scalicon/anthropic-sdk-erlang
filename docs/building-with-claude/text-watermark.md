# Text watermark

Text watermarking is a service capability. The current SDK has no dedicated watermark detection, verification or removal helper. Check the official guide for eligible requests and models. Receiving a normal Message does not establish whether its text has a watermark.

## Sampling settings

If your workflow relies on the watermark, omit `temperature`, `top_p` and `top_k` from the effective request, including body extras. The service guide explains why overriding sampling can affect whether the watermark is present.

## Related documentation

- [Text watermark (Claude documentation)](https://platform.claude.com/docs/en/build-with-claude/text-watermark)
- [Erlang documentation index](../README.md)
- [Messages request options](../reference/request-options.md)
