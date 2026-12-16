%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(batch_results).

-moduledoc """
Read the JSONL result records of an existing completed Message Batch.

Supply a completed Batch ID in your workspace. The example does not create or delete the Batch.

From the project root:

```text
$ export ANTHROPIC_API_KEY='your-api-key'
$ rebar3 shell
1> {ok, _} = application:ensure_all_started(anthropic).
2> c("examples/batch_results.erl").
3> batch_results:run(<<"msgbatch_replace_me">>).
```

Copy the Erlang commands into the shell:

```erlang
{ok, _} = application:ensure_all_started(anthropic).
c("examples/batch_results.erl").
batch_results:run(<<"msgbatch_replace_me">>).
```

Output excerpt from one run

```erlang
#{<<"custom_id">> => <<"erlang-example">>,
  <<"result">> =>
      #{<<"message">> =>
% ...
        <<"type">> => <<"succeeded">>}}
Records: 1
ok
```
""".

-export([run/1]).

-doc "Read the JSONL result records of an existing completed Message Batch.".
-spec run(binary()) -> ok.
run(BatchId) ->
    {ok, Client} = anthropic_client:new(#{
        api_key => os:getenv("ANTHROPIC_API_KEY") % Default; this option can be omitted.
    }),
    {ok, Body} = anthropic_client_messages_batches:results(Client, BatchId, #{mode => lazy}),
    {ok, Count} = anthropic_body:fold_jsonl(
        Body,
        fun(Record, Total) ->
            io:format("~p~n", [Record]),
            {cont, Total + 1}
        end,
        0
    ),
    ok = anthropic_body:close(Body),
    io:format("Records: ~B~n", [Count]),
    ok = anthropic_client:close(Client).
