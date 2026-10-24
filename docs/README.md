# Anthropic SDK for Erlang

The Anthropic SDK for Erlang provides access to the
[Claude API](https://platform.claude.com/docs/en/api/overview) from Erlang
applications. Its client configuration follows the official
[Claude SDK for Python](https://platform.claude.com/docs/en/cli-sdks-libraries/sdks/python).

## Usage

`anthropic_client_messages:create/2` is the equivalent of `client.messages.create`
in the [Python SDK](https://platform.claude.com/docs/en/cli-sdks-libraries/sdks/python#usage).

```erlang
%% The key is read from the ANTHROPIC_API_KEY environment variable
%% when `api_key` is not given.
{ok, Client} = anthropic_client:new(#{api_key => "sk-ant-..."}),

{ok, Message} = anthropic_client_messages:create(Client, #{
    model => <<"claude-haiku-4-5-20251001">>,
    max_tokens => 1024,
    messages => [#{role => <<"user">>, content => <<"What is 2+2?">>}]
}),

io:format("~p~n", [maps:get(<<"content">>, Message)]).
%% [#{<<"type">> => <<"text">>, <<"text">> => <<"2 + 2 = 4">>}]
```

Both functions return `{error, Reason}` instead of raising. See the
[API reference](API.md) for the options, the parameters and the errors.

## Documentation

- [API reference](API.md): options, types, defaults, parameters, the response and errors.
- [Python SDK documentation](https://platform.claude.com/docs/en/cli-sdks-libraries/sdks/python)
- [Authentication](https://platform.claude.com/docs/en/manage-claude/authentication)
- [Claude API reference](https://platform.claude.com/docs/en/api/overview)