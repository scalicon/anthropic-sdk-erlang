%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(stream_example).

-moduledoc """
Prints the answer of Claude while it is written.

`run/0` reads the wire events with `anthropic_client_messages:create/2` and
`stream => true`; `run_text/0` does the same with
`anthropic_client_messages:stream/2`, which picks out the text by itself;
`run_final/0` prints the text too and then returns the complete message from
the same stream, without a second request.

See examples/README.md for launch commands and environment settings.
""".

-export([run/0, run_text/0, run_final/0]).

-doc "Print text deltas from raw Messages events, returning ok or the request/read error.".
-spec run() -> ok | {error, term()}.
run() ->
    with_client(fun(Client) ->
        case anthropic_client_messages:create(Client, (params())#{stream => true}) of
            {ok, Stream} ->
                try
                    print(Stream)
                after
                    ok = anthropic_stream:close(Stream)
                end;
            {error, _} = Error ->
                Error
        end
    end).

-doc "Print text with the message stream helper, returning ok or the request/read error.".
-spec run_text() -> ok | {error, term()}.
run_text() ->
    with_message_stream(fun(Stream) ->
        Print = fun(Text, ok) -> io:format("~ts", [Text]) end,
        case anthropic_message_stream:text_stream(Print, ok, Stream) of
            {ok, ok} -> io:format("~n");
            {error, _} = Error -> Error
        end
    end).

-doc "Print text while retaining and returning the final message, or return the request/read error.".
-spec run_final() -> #{binary() => term()} | {error, term()}.
run_final() ->
    with_message_stream(fun(Stream) ->
        case print_and_keep(Stream) of
            {ok, Message} ->
                io:format("stop reason: ~ts~n", [maps:get(<<"stop_reason">>, Message)]),
                Message;
            {error, _} = Error ->
                Error
        end
    end).

-doc "Start the application, open a Client, and close its context even when the example raises.".
-spec with_client(fun((anthropic_client:client()) -> Result)) -> Result | {error, term()}.
with_client(Run) ->
    case application:ensure_all_started(anthropic) of
        {ok, _} ->
            case anthropic_client:new(#{max_retries => 0}) of
                {ok, Client} ->
                    try
                        Run(Client)
                    after
                        ok = anthropic_client:close(Client)
                    end;
                {error, _} = Error ->
                    Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Open and close a message stream in its owning process and propagate opening errors.".
-spec with_message_stream(fun((anthropic_message_stream:stream()) -> Result)) ->
    Result | {error, term()}.
with_message_stream(Run) ->
    with_client(fun(Client) ->
        case anthropic_client_messages:stream(Client, params()) of
            {ok, Stream} ->
                try
                    Run(Stream)
                after
                    ok = anthropic_message_stream:close(Stream)
                end;
            {error, _} = Error ->
                Error
        end
    end).

-doc "Use the same short prompt and output budget for all three examples.".
-spec params() -> anthropic_client_messages:message_params().
params() ->
    #{
        model => <<"claude-haiku-4-5-20251001">>,
        max_tokens => 32,
        messages => [#{role => <<"user">>, content => <<"What is 2+2?">>}]
    }.

-doc "Consume text events and return the completed message snapshot.".
-spec print_and_keep(anthropic_message_stream:stream()) ->
    {ok, #{binary() => term()}} | {error, term()}.
print_and_keep(Stream) ->
    case anthropic_message_stream:next(Stream) of
        {ok, #{type := text, text := Text}, Next} ->
            io:format("~ts", [Text]),
            print_and_keep(Next);
        {ok, _, Next} ->
            print_and_keep(Next);
        %% At the end, the snapshot of the stream is the complete message.
        eos ->
            io:format("~n"),
            {ok, anthropic_message_stream:current_message_snapshot(Stream)};
        {error, Reason} ->
            {error, Reason}
    end.

-doc "Print text deltas and propagate premature stream errors.".
-spec print(anthropic_stream:stream()) -> ok | {error, term()}.
print(Stream) ->
    case anthropic_stream:next(Stream) of
        %% A piece of the text of the answer.
        {ok,
            #{
                <<"type">> := <<"content_block_delta">>,
                <<"delta">> := #{<<"type">> := <<"text_delta">>, <<"text">> := Text}
            },
            Next} ->
            io:format("~ts", [Text]),
            print(Next);
        %% Any other event: the start of the message, the end of a block, ...
        {ok, _, Next} ->
            print(Next);
        %% 4. The answer is complete.
        eos ->
            io:format("~n");
        %% 5. Something went wrong in the middle of the answer.
        {error, Reason} ->
            {error, Reason}
    end.
