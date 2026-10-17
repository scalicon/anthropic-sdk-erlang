# API reference

## `client:new/1`

```erlang
-spec new(Opts :: map()) -> {ok, map()} | {error, binary()}.
```

Creates a client configuration for the Anthropic API. The client is a map with
atom keys that holds the credentials, the API URL, the API version and the
timeout and retry settings.

`Opts` is merged over the defaults, so every key you pass wins. Keys that are
not listed below are kept in the result unchanged.

```erlang
1> client:new(#{api_key => <<"sk-ant-...">>}).
{ok, #{api_key => <<"sk-ant-...">>,
       base_url => <<"https://api.anthropic.com">>,
       version => <<"2023-06-01">>,
       connect_timeout => 5000,
       recv_timeout => 60000,
       max_retries => 2}}
```

### Options

| Key | Type | Default | Description |
|-----|------|---------|-------------|
| `api_key` | `binary()`, non-empty | `ANTHROPIC_API_KEY` environment variable | API key. See [API key resolution](#api-key-resolution). |
| `base_url` | `binary()` | `<<"https://api.anthropic.com">>` | Base URL of the API. |
| `version` | `binary()` | `<<"2023-06-01">>` | Value of the `anthropic-version` header. |
| `connect_timeout` | `non_neg_integer()`, milliseconds | `5000` | Time allowed to establish a connection. |
| `recv_timeout` | `non_neg_integer()`, milliseconds | `60000` | Time allowed to receive a response. |
| `max_retries` | `non_neg_integer()` | `2` | Maximum number of retries for transient errors. |

`api_key` is checked by `client:new/1`. The other options are used as given.

### API key resolution

The first match wins:

1. `api_key` in `Opts`. It must be a non-empty binary, otherwise
   `{error, _}` is returned and the environment is not consulted.
2. The `ANTHROPIC_API_KEY` environment variable.

### Return values

| Result | When |
|--------|------|
| `{ok, Client}` | A key was found. `Client` is a map with atom keys. |
| `{error, <<"api_key must be a non-empty binary">>}` | `api_key` is in `Opts` but is not a non-empty binary, for example `1`, a string or `<<>>`. |
| `{error, <<"ANTHROPIC_API_KEY is not set in config, app env, or environment">>}` | `Opts` has no `api_key` and the `ANTHROPIC_API_KEY` environment variable is not set. |

`client:new/1` does not raise for a missing or invalid key. It returns
`{error, Reason}`, where `Reason` is a binary.

### Examples

Read the key from the environment:

```erlang
ok = os:putenv("ANTHROPIC_API_KEY", "sk-ant-..."),
{ok, Client} = client:new(#{}).
```

Override defaults:

```erlang
{ok, Client} = client:new(#{
    api_key => <<"sk-ant-...">>,
    recv_timeout => 600000,
    max_retries => 5
}).
```
