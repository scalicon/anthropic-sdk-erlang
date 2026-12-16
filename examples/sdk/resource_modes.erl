%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(resource_modes).

-moduledoc """
Count tokens, parse and stream Messages, then read a Batches Page and JSONL result.

Supply a completed Batch ID and use a model with structured outputs enabled.

From the project root:

```text
$ export ANTHROPIC_API_KEY='your-api-key'
$ rebar3 shell
1> {ok, _} = application:ensure_all_started(anthropic).
2> c("examples/sdk/resource_modes.erl").
3> resource_modes:run(<<"msgbatch_replace_me">>).
```

Copy the Erlang commands into the shell:

```erlang
{ok, _} = application:ensure_all_started(anthropic).
c("examples/sdk/resource_modes.erl").
resource_modes:run(<<"msgbatch_replace_me">>).
```

Output from one run

```erlang
13 input tokens; Message msg_011Ci6CG8xEYqupLZRZpju8X; parsed [#{index => 0,
                                                                 value =>
                                                                     #{<<"text">> =>
                                                                           <<"Hello, it's nice to meet you!">>,
                                                                       <<"type">> =>
                                                                           <<"text">>}}]; streamed Hello! It's nice to meet you.; 1 batches; 1 records
ok
```
""".

-export([run/1]).

-doc "Count tokens, parse and stream Messages, then read a Batches Page and JSONL result.".
-spec run(binary()) -> ok.
run(BatchId) ->
    {ok, Client} = anthropic_client:new(#{
        api_key => os:getenv("ANTHROPIC_API_KEY") % Default; this option can be omitted.
    }),
    Messages = [#{role => <<"user">>, content => <<"Say hello in one sentence.">>}],
    Params = #{model => <<"claude-haiku-4-5-20251001">>, messages => Messages},
    {ok, #{<<"input_tokens">> := Tokens}} = anthropic_client_messages:count_tokens(Client, Params),
    MessageParams = Params#{max_tokens => 192},
    {ok, #{<<"id">> := MessageId}} = anthropic_client_messages:create(Client, MessageParams),
    {ok, #{parsed_output := Parsed}} = anthropic_client_messages:parse(
        Client,
        MessageParams,
        #{output_format => #{descriptor => <<"TextBlock">>}}
    ),
    {ok, Stream} = anthropic_client_messages:stream(Client, MessageParams),
    {ok, Text} = anthropic_message_stream:get_final_text(Stream),
    ok = anthropic_message_stream:close(Stream),
    {ok, Page} = anthropic_client_messages_batches:list(Client, #{limit => 1}, #{mode => page}),
    {ok, Body} = anthropic_client_messages_batches:results(Client, BatchId, #{mode => lazy}),
    {ok, Count} = anthropic_body:fold_jsonl(Body, fun(_, Acc) -> {cont, Acc + 1} end, 0),
    ok = anthropic_body:close(Body),
    io:format(
        "~B input tokens; Message ~s; parsed ~p; streamed ~ts; ~B batches; ~B records~n",
        [Tokens, MessageId, Parsed, Text, length(anthropic_page:items(Page)), Count]
    ),
    ok = anthropic_client:close(Client).
