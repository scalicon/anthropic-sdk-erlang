# Structured outputs

## Request JSON from Claude

Use a model that supports structured outputs. Handle refusal and truncation before decoding in production.

Add `src/structured_guide.erl` to your project. Pass an open Client. Its caller closes the Client when finished.

```erlang
-module(structured_guide).
-export([run/1]).

run(Client) ->
    String = #{<<"type">> => <<"string">>},
    Schema = #{
        <<"type">> => <<"object">>,
        <<"properties">> => #{
            <<"name">> => String, <<"email">> => String, <<"plan_interest">> => String,
            <<"demo_requested">> => #{<<"type">> => <<"boolean">>}
        },
        <<"required">> => [<<"name">>, <<"email">>, <<"plan_interest">>, <<"demo_requested">>],
        <<"additionalProperties">> => false
    },
    Prompt = <<"Extract the key information from this email: "
               "John Smith (john@example.com) is interested in our Enterprise plan "
               "and wants to schedule a demo for next Tuesday at 2pm.">>,
    {ok, #{<<"stop_reason">> := <<"end_turn">>, <<"content">> := Blocks}} =
        anthropic_client_messages:create(Client, #{
            model => <<"claude-opus-5-5">>, max_tokens => 1024,
            output_config => #{format => #{type => <<"json_schema">>, schema => Schema}},
            messages => [#{role => <<"user">>, content => Prompt}]
        }),
    [Json] = [Text || #{<<"type">> := <<"text">>, <<"text">> := Text} <- Blocks],
    #{<<"name">> := _, <<"email">> := _, <<"plan_interest">> := _,
      <<"demo_requested">> := _} = ContactInfo = json:decode(Json),
    ContactInfo.
```

Choose a service JSON Schema or a registered SDK descriptor for a local projection.

## Beta projection

For beta `parse` and `stream`, a descriptor in `output_format` conflicts with a non-null `output_config.format` in named Params. `extra_json` is applied afterwards and can replace the entire wire config. Validation of the response still uses the locally selected descriptor.

Pass `#{mode => raw, output_format => #{descriptor => Id}}` to beta `parse/3` to obtain a buffered Response before local projection. The original body and metadata are available immediately. Call `anthropic_response:parse(Response, structured_output)` to return `{ok, ParsedMessage, UpdatedResponse}` or a structured output error with the original Message, failing block index and successful earlier projections. This target uses the descriptor selected for the request. The `json` target continues to decode the original bytes without applying that projection.

### Structured Messages and snapshots

`anthropic_client_messages:count_tokens/2` and `count_tokens/3` take `model` and `messages`. The output descriptor is selected by `output_format => #{descriptor => Id}` on count_tokens, parse and stream. A descriptor replaces `output_config.format` while keeping its other keys. Then `extra_json` replaces top-level values, including the entire `output_config`; `omit` removes a key. The selected local parser remains in force for parse and stream. Counts have no local parser. For a user-defined wire JSON Schema, pass the format in Params. For example, add this to a Messages create request:

```erlang
WireParams = Params#{output_config => #{
    format => #{type => <<"json_schema">>, schema => #{
        <<"type">> => <<"object">>,
        <<"properties">> => #{<<"answer">> => #{<<"type">> => <<"string">>}},
        <<"required">> => [<<"answer">>],
        <<"additionalProperties">> => false
    }}
}}.
```

For local projection call `anthropic_client_messages:parse(Client, Params, #{output_format => #{descriptor => Id}})` with an existing descriptor ID. Wire JSON Schema sets the service output format. Local projection validates against a built-in descriptor and has no public runtime descriptor registration API.

A structured result is `#{message := Message, parsed_output := Projections}`. Each projection is `#{index := Index, value := Value}`, where `Index` is the zero-based position in the original content list. A structured_output_error includes that same index, response metadata, cleanup status and an immutable partial result with the original message or observed snapshot and earlier successful projections. No retry follows a local parse failure. On the stream helper, explicit null selects JSON null validation at text block stop; other valid JSON values or non-JSON text then fail. Omitting the option selects no local parser.

## Related documentation

- [Structured outputs (Claude documentation)](https://platform.claude.com/docs/en/build-with-claude/structured-outputs)
- [Erlang documentation index](../README.md)
- [Messages request and result](../building-with-claude/messages.md)
