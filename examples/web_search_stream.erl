%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(web_search_stream).

-moduledoc """
Watch a beta web search stream and inspect its final Message and usage.

Server-side web search must be enabled for your organization. This example permits one search.

From the project root:

```text
$ export ANTHROPIC_API_KEY='your-api-key'
$ rebar3 shell
1> {ok, _} = application:ensure_all_started(anthropic).
2> c("examples/web_search_stream.erl").
3> web_search_stream:run().
```

Copy the Erlang commands into the shell:

```erlang
{ok, _} = application:ensure_all_started(anthropic).
c("examples/web_search_stream.erl").
web_search_stream:run().
```

Output excerpt from one run

```erlang
[Web search started...][Web search completed]
% ...
New York City is cloudy, cool and windy today (Wednesday, Dec 16), with some rain.
% ...
Input tokens: 13751
Output tokens: 861
Web search requests: 1
ok
```
""".

-export([run/0]).

-doc "Track search progress and print final Message usage and content.".
-spec run() -> ok.
run() ->
    {ok, Client} = anthropic_client:new(#{
        api_key => os:getenv("ANTHROPIC_API_KEY") % Default; this option can be omitted.
    }),
    Params = #{
        model => <<"claude-sonnet-5-5">>,
        max_tokens => 3072,
        messages => [#{role => <<"user">>, content => <<"What's the weather in New York?">>}],
        % Limit this runnable example to a single server-side search.
        tools => [#{name => <<"web_search">>, type => <<"web_search_20250305">>, max_uses => 1}]
    },
    {ok, Stream} = anthropic_client_beta_messages:stream(Client, Params),
    {ok, Message} = print_events(Stream),
    ok = anthropic_message_stream:close(Stream),
    #{<<"content">> := Content, <<"usage">> := Usage} = Message,
    io:format("~nComplete message structure (JSON):~n~ts~n", [json:encode(Message)]),
    io:format("Message Content Types: ~p~n", [[Type || #{<<"type">> := Type} <- Content]]),
    Search = maps:get(<<"server_tool_use">>, Usage, #{}),
    io:format("Input tokens: ~B~nOutput tokens: ~B~nWeb search requests: ~B~n", [
        maps:get(<<"input_tokens">>, Usage),
        maps:get(<<"output_tokens">>, Usage),
        maps:get(<<"web_search_requests">>, Search, 0)
    ]),
    ok = anthropic_client:close(Client),
    % A completed stream can still end before Claude answers.
    #{<<"stop_reason">> := <<"end_turn">>} = Message,
    true = maps:get(<<"web_search_requests">>, Search, 0) > 0,
    true = lists:any(
        fun(#{<<"type">> := <<"text">>, <<"text">> := Text}) -> string:trim(Text) =/= <<>>;
           (_) -> false
        end,
        Content
    ),
    ok.

-doc "Print text and search boundaries, then return the final Message from the stream.".
-spec print_events(anthropic_message_stream:stream()) ->
    {ok, anthropic_structured_output:message()} | {error, term()}.
print_events(Stream) ->
    case anthropic_message_stream:next(Stream) of
        {ok, #{type := text, text := Text}, Next} ->
            io:format("~ts", [Text]),
            print_events(Next);
        {ok,
            #{
                <<"type">> := <<"content_block_start">>,
                <<"content_block">> := #{<<"type">> := <<"web_search_tool_result">>}
            },
            Next} ->
            io:format("~n[Web search started...]"),
            print_events(Next);
        {ok,
            #{
                type := content_block_stop,
                content_block := #{<<"type">> := <<"web_search_tool_result">>}
            },
            Next} ->
            io:format("[Web search completed]~n~n"),
            print_events(Next);
        {ok, _, Next} ->
            print_events(Next);
        eos ->
            anthropic_message_stream:get_final_message(Stream);
        {error, _} = Error ->
            Error
    end.
