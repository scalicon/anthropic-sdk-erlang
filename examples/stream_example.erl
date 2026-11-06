%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT
%%
%% Licensed under the MIT License. See LICENSE in the project root.

-module(stream_example).

-moduledoc """
Prints the answer of Claude while it is written.

`run/0` reads the raw events with `anthropic_client_messages:create/2` and
`stream => true`; `run_text/0` does the same with
`anthropic_client_messages:stream/2`, which picks out the text by itself.

Run it from the root of the project, with `ANTHROPIC_API_KEY` set:

```erlang
$ rebar3 shell
1> c("examples/stream_example").
2> stream_example:run().
```
""".

-export([run/0, run_text/0]).

run() ->
    %% 1. Create a client. The API key is read from ANTHROPIC_API_KEY.
    {ok, Client} = anthropic_client:new(#{}),

    %% 2. Send the request with `stream => true`.
    {ok, Stream} = anthropic_client_messages:create(Client, #{
        model => <<"claude-haiku-4-5-20251001">>,
        max_tokens => 1024,
        messages => [#{role => <<"user">>, content => <<"Write a haiku about Erlang.">>}],
        stream => true
    }),

    %% 3. Read the events until the answer is complete.
    print(Stream).

run_text() ->
    {ok, Client} = anthropic_client:new(#{}),
    {ok, Stream} = anthropic_client_messages:stream(Client, #{
        model => <<"claude-haiku-4-5-20251001">>,
        max_tokens => 1024,
        messages => [#{role => <<"user">>, content => <<"Write a haiku about Erlang.">>}]
    }),
    Print = fun(Text, ok) -> io:format("~ts", [Text]), ok end,
    {ok, ok} = anthropic_message_stream:text_stream(Print, ok, Stream),
    io:format("~n").

print(Stream) ->
    case anthropic_stream:next(Stream) of
        %% A piece of the text of the answer.
        {ok, #{<<"type">> := <<"content_block_delta">>,
               <<"delta">> := #{<<"type">> := <<"text_delta">>, <<"text">> := Text}}, Next} ->
            io:format("~ts", [Text]),
            print(Next);
        %% Any other event: the start of the message, the end of a block, ...
        {ok, _Event, Next} ->
            print(Next);
        %% 4. The answer is complete.
        eos ->
            io:format("~n");
        %% 5. Something went wrong in the middle of the answer.
        {error, Reason} ->
            {error, Reason}
    end.
