# Strict tool use

Set `strict => true` on a supported tool definition whose `input_schema` describes the arguments. This requests service-side constraints on generated tool inputs. It does not replace application checks for permissions or side effects. SDK request option `validation => strict` and Client option `strict_response_validation` validate different parts of the exchange.

## Request schema-constrained input

Add `src/strict_tools_guide.erl` to your application. Its caller owns the Client.

```erlang
-module(strict_tools_guide).
-export([run/1]).

run(Client) ->
    Definition = #{name => <<"check_calendar">>, description => <<"Check availability on a date">>,
        strict => true, input_schema => #{<<"type">> => <<"object">>,
            <<"properties">> => #{<<"date">> => #{<<"type">> => <<"string">>}},
            <<"required">> => [<<"date">>], <<"additionalProperties">> => false}},
    {ok, #{<<"content">> := Content}} = anthropic_client_messages:create(Client, #{
        model => <<"claude-sonnet-5-5">>, max_tokens => 512, tools => [Definition],
        tool_choice => #{type => <<"tool">>, name => <<"check_calendar">>},
        messages => [#{role => <<"user">>, content => <<"Check availability for 2027-01-05.">>}]
    }),
    [{Id, Input} || #{<<"type">> := <<"tool_use">>, <<"id">> := Id, <<"input">> := Input} <- Content].
```

## Related documentation

- [Strict tool use (Claude documentation)](https://platform.claude.com/docs/en/agents-and-tools/tool-use/strict-tool-use)
- [Erlang documentation index](../README.md)
- [Tool overview](overview.md)
