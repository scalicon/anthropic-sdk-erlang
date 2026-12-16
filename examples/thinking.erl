%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(thinking).

-moduledoc """
Request extended thinking and print the observed thinking and answer blocks.

From the project root:

```text
$ export ANTHROPIC_API_KEY='your-api-key'
$ rebar3 shell
1> {ok, _} = application:ensure_all_started(anthropic).
2> c("examples/thinking.erl").
3> thinking:run().
```

Copy the Erlang commands into the shell:

```erlang
{ok, _} = application:ensure_all_started(anthropic).
c("examples/thinking.erl").
thinking:run().
```

Output excerpt from one run

```erlang
% ...
Text: **Careful minds at work**
**Building AI to be safe**
**Helpful, honest, kind**

Syllable check:
- Line 1: Care-ful (2) minds (1) at (1) work (1) = 5
- Line 2: Build-ing (2) A-I (2) to (1) be (1) safe (1) = 7
- Line 3: Help-ful (2) hon-est (2) kind (1) = 5
ok
```
""".

-export([run/0]).

-define(PROMPT,
    <<"Create a haiku about Anthropic. Think carefully about syllable counts before answering.">>
).

-doc "Print adaptive thinking and the haiku from the buffered Message.".
-spec run() -> ok.
run() ->
    {ok, Client} = anthropic_client:new(#{
        api_key => os:getenv("ANTHROPIC_API_KEY") % Default; this option can be omitted.
    }),
    {ok, Message} = anthropic_client_messages:create(Client, #{
        model => <<"claude-sonnet-5-5">>,
        max_tokens => 2048,
        thinking => #{type => <<"adaptive">>, display => <<"summarized">>},
        output_config => #{effort => <<"high">>},
        messages => [#{role => <<"user">>, content => ?PROMPT}]
    }),
    #{<<"content">> := Blocks} = Message,
    lists:foreach(fun print_block/1, Blocks),
    ok = anthropic_client:close(Client).

-doc "Print model summaries and answer text, omitting wire-only metadata.".
-spec print_block(json:decode_value()) -> ok.
print_block(#{<<"type">> := <<"thinking">>, <<"thinking">> := Summary}) ->
    io:format("Thinking: ~ts~n", [Summary]);
print_block(#{<<"type">> := <<"text">>, <<"text">> := Text}) ->
    io:format("Text: ~ts~n", [Text]);
print_block(_) ->
    ok.
