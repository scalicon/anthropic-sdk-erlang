%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(messages_stream).

-moduledoc """
Print streamed text, completed blocks and the final Message from the same request.

Call run_text/0 for the derived text stream or run_final/0 for its final Message.

From the project root:

```text
$ export ANTHROPIC_API_KEY='your-api-key'
$ rebar3 shell
1> {ok, _} = application:ensure_all_started(anthropic).
2> c("examples/messages_stream.erl").
3> messages_stream:run().
```

Copy the Erlang commands into the shell:

```erlang
{ok, _} = application:ensure_all_started(anthropic).
c("examples/messages_stream.erl").
messages_stream:run().
```

Output excerpt from one run

```erlang
Hello there! \\x{1F44B} How can I help you today?

content block finished accumulating: #{<<"text">> =>
                                           <<72,101,108,108,111,32,116,104,101,
                                             114,101,33,32,240,159,145,139,32,
                                             72,111,119,32,99,97,110,32,73,32,
                                             104,101,108,112,32,121,111,117,32,
                                             116,111,100,97,121,63>>,
                                       <<"type">> => <<"text">>}

accumulated message: {"container":null,"content":[{"text":"Hello there! \\x{1F44B} How can I help you today?","type":"text"}],"diagnostics":null,"id":"msg_011Ci6BgMQPU9T8cKd4qKn6P","model":"claude-sonnet-5-5","role":"assistant","stop_details":null,"stop_reason":"end_turn","stop_sequence":null,"type":"message","usage":{"cache_creation":{"ephemeral_1h_input_tokens":0,"ephemeral_5m_input_tokens":0},"cache_creation_input_tokens":0,"cache_read_input_tokens":0,"inference_geo":"global","input_tokens":14,"output_tokens":18,"output_tokens_details":{"thinking_tokens":0},"service_tier":"standard","speed":"standard"}}
ok
```
""".

-export([run/0, run_text/0, run_final/0]).

-doc "Print typed text and completed blocks, then display the same stream's final Message.".
-spec run() -> ok | {error, term()}.
run() ->
    {ok, Client} = anthropic_client:new(#{
        api_key => os:getenv("ANTHROPIC_API_KEY") % Default; this option can be omitted.
    }),
    {ok, Stream} = anthropic_client_messages:stream(Client, params()),
    Result = show_blocks(Stream),
    ok = anthropic_message_stream:close(Stream),
    ok = anthropic_client:close(Client),
    Result.

-doc "Print text with the derived streaming helper.".
-spec run_text() -> ok | {error, term()}.
run_text() ->
    {ok, Client} = anthropic_client:new(#{
        api_key => os:getenv("ANTHROPIC_API_KEY") % Default; this option can be omitted.
    }),
    {ok, Stream} = anthropic_client_messages:stream(Client, params()),
    Result = anthropic_message_stream:text_stream(
        fun(Text, ok) -> io:format("~ts", [Text]) end, ok, Stream
    ),
    ok = anthropic_message_stream:close(Stream),
    ok = anthropic_client:close(Client),
    case Result of
        {ok, ok} -> io:nl();
        {error, _} = Error -> Error
    end.

-doc "Return the complete Message from one streamed request.".
-spec run_final() -> {ok, anthropic_structured_output:message()} | {error, term()}.
run_final() ->
    {ok, Client} = anthropic_client:new(#{
        api_key => os:getenv("ANTHROPIC_API_KEY") % Default; this option can be omitted.
    }),
    {ok, Stream} = anthropic_client_messages:stream(Client, params()),
    Result = anthropic_message_stream:get_final_message(Stream),
    ok = anthropic_message_stream:close(Stream),
    ok = anthropic_client:close(Client),
    Result.

-doc "Use the same small prompt for each streaming representation.".
-spec params() -> anthropic_client_messages:message_params().
params() ->
    #{
        model => <<"claude-sonnet-5-5">>,
        max_tokens => 96,
        messages => [#{role => <<"user">>, content => <<"Say hello there!">>}]
    }.

-doc "Show block boundaries and fetch the accumulated Message after consuming the stream.".
-spec show_blocks(anthropic_message_stream:stream()) -> ok | {error, term()}.
show_blocks(Stream) ->
    case anthropic_message_stream:next(Stream) of
        {ok, #{type := text, text := Text}, Next} ->
            io:format("~ts", [Text]),
            show_blocks(Next);
        {ok, #{type := content_block_stop, content_block := Block}, Next} ->
            io:format("~n~ncontent block finished accumulating: ~p~n", [Block]),
            show_blocks(Next);
        {ok, _, Next} ->
            show_blocks(Next);
        eos ->
            {ok, Message} = anthropic_message_stream:get_final_message(Stream),
            io:format("~naccumulated message: ~ts~n", [json:encode(Message)]);
        {error, _} = Error ->
            Error
    end.
