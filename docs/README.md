# Anthropic SDK for Erlang

The Anthropic SDK for Erlang provides access to the
[Claude API](https://platform.claude.com/docs/en/api/overview) from Erlang
applications. Its client configuration follows the official
[Claude SDK for Python](https://platform.claude.com/docs/en/cli-sdks-libraries/sdks/python).

## Usage

```erlang
%% With an explicit key
{ok, Client} = client:new(#{api_key => <<"sk-ant-...">>}).

%% With the key from the environment
%% export ANTHROPIC_API_KEY=sk-ant-...
{ok, Client} = client:new(#{}).
```

`Client` is a map with atom keys: `api_key`, `base_url`, `version`,
`connect_timeout`, `recv_timeout` and `max_retries`. Every option you pass
overrides its default.

When the key is missing or invalid, the result is `{error, Reason}`, where
`Reason` is a binary.

## Documentation

- [API reference](API.md): options, types, defaults and errors.
- [Python SDK documentation](https://platform.claude.com/docs/en/cli-sdks-libraries/sdks/python)
- [Authentication](https://platform.claude.com/docs/en/manage-claude/authentication)
- [Claude API reference](https://platform.claude.com/docs/en/api/overview)