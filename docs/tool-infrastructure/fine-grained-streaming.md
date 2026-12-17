# Fine-grained tool streaming

Tool input can arrive in incomplete JSON fragments. On a typed stream, read the binary `snapshot` or use its separate partial projection where supplied. Execute tools only after receiving a completed `tool_use` block with decoded input and applying your validation. Use the [tool streaming example](../../examples/README.md#tools_streamerl) and close the stream in its owner.

## Enable fine-grained input

Set the per-tool eager_input_streaming field and enable streaming. This prints partial tool inputs without writing a file. The per-tool setting avoids depending on the legacy beta header.

Add `src/fine_grained_guide.erl` to your project. Pass an open Client. Its caller closes the Client when finished.

```erlang
-module(fine_grained_guide).
-export([run/1]).

run(Client) ->
    Tool = #{name => <<"make_file">>, description => <<"Write text to a file">>,
             eager_input_streaming => true, input_schema => #{
                 <<"type">> => <<"object">>,
                 <<"properties">> => #{
                     <<"filename">> => #{<<"type">> => <<"string">>},
                     <<"lines_of_text">> => #{
                         <<"type">> => <<"array">>, <<"items">> => #{<<"type">> => <<"string">>}
                     }
                 },
                 <<"required">> => [<<"filename">>, <<"lines_of_text">>]
             }},
    {ok, Stream} = anthropic_client_messages:stream(Client, #{
        model => <<"claude-opus-5-5">>, max_tokens => 65536, tools => [Tool],
        tool_choice => #{type => <<"tool">>, name => <<"make_file">>},
        messages => [#{role => <<"user">>, content => <<"Can you write a long poem and make a file called poem.txt?">>}]
    }),
    Outcome = pull(Stream),
    ok = anthropic_message_stream:close(Stream),
    Outcome.

pull(Stream) ->
    case anthropic_message_stream:next(Stream) of
        {ok, #{type := input_json, partial_json := Delta}, Next} ->
            io:format("~ts", [Delta]),
            pull(Next);
        {ok, #{type := content_block_stop, content_block :=
                #{<<"type">> := <<"tool_use">>, <<"input">> := #{<<"filename">> := Filename, <<"lines_of_text">> := Lines}}}, Next} ->
            io:format("~nComplete ~ts with ~B lines~n", [Filename, length(Lines)]),
            pull(Next);
        {ok, _, Next} -> pull(Next);
        eos -> ok;
        {error, _} = Error -> Error
    end.
```

## Related documentation

- [Fine-grained tool streaming (Claude documentation)](https://platform.claude.com/docs/en/agents-and-tools/tool-use/fine-grained-tool-streaming)
- [Erlang documentation index](../README.md)
- [Messages runner](../tools/tool-runner.md)
