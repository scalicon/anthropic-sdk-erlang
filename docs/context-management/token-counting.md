# Token counting

Call `anthropic_client_messages:count_tokens(Client, #{model => Model, messages => Messages})`. Use the same prompt, system content and tool definitions that affect the intended generation. Omit `max_tokens`. The default result is a decoded map with `<<"input_tokens">>`. Add Options in arity 3 for `with_metadata`, `raw` or `lazy` where needed.

An output descriptor can change the wire schema used for counting. Counting does not run the local output parser. Close a lazy Body explicitly and close the Client when finished.

## Count a candidate request

Call basic/1, with_tool/1 or with_image/1. Each takes an open Client and supplies the complete input for the corresponding count. Token counts are observed results and depend on the model and content.

Add `src/token_count_guide.erl` to your project. Pass an open Client. Its caller closes the Client when finished.

```erlang
-module(token_count_guide).
-export([basic/1, with_tool/1, with_image/1]).

basic(Client) ->
    count(Client, #{system => <<"You are a scientist">>,
                    messages => [#{role => <<"user">>, content => <<"Hello, Claude">>}]}).

with_tool(Client) ->
    Weather = #{name => <<"get_weather">>, description => <<"Get the weather in a location">>,
        input_schema => #{<<"type">> => <<"object">>,
            <<"properties">> => #{<<"location">> => #{<<"type">> => <<"string">>}},
            <<"required">> => [<<"location">>]}},
    count(Client, #{
        tools => [Weather],
        messages => [#{role => <<"user">>, content => <<"What's the weather in San Francisco?">>}]
    }).

with_image(Client) ->
    Image = #{type => <<"image">>, source => #{type => <<"url">>,
        url => <<"https://platform.claude.com/docs/images/vision-example.jpg">>}},
    count(Client, #{messages => [#{role => <<"user">>, content => [
        Image, #{type => <<"text">>, text => <<"Describe this image.">>}
    ]}]}).

count(Client, Params) ->
    {ok, #{<<"input_tokens">> := Count}} =
        anthropic_client_messages:count_tokens(Client, Params#{model => <<"claude-opus-5-5">>}),
    Count.
```

## Related documentation

- [Token counting (Claude documentation)](https://platform.claude.com/docs/en/build-with-claude/token-counting)
- [Erlang documentation index](../README.md)
- [Messages parameters](../building-with-claude/messages.md#params)
