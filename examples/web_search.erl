%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(web_search).

-moduledoc """
Use server-side web search and print Claude's content and usage.

Server-side web search must be enabled for your organization. This example permits one search.

From the project root:

```text
$ export ANTHROPIC_API_KEY='your-api-key'
$ rebar3 shell
1> {ok, _} = application:ensure_all_started(anthropic).
2> c("examples/web_search.erl").
3> web_search:run().
```

Copy the Erlang commands into the shell:

```erlang
{ok, _} = application:ensure_all_started(anthropic).
c("examples/web_search.erl").
web_search:run().
```

Output excerpt from one run

```erlang
% ...
Bring a jacket and an umbrella if you're heading out this morning. The wind will make it feel colder than the thermometer says.
Input tokens: 13751
Output tokens: 749
Web search requests: 1
ok
```
""".

-export([run/0]).

-doc "Print the full search response, text and usage.".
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
    {ok, Message} = anthropic_client_messages:create(Client, Params),
    #{<<"content">> := Content, <<"usage">> := Usage} = Message,
    io:format("~nFull response:~n~ts~n", [json:encode(Message)]),
    io:format("Response content:~n"),
    Texts = [Text || #{<<"type">> := <<"text">>, <<"text">> := Text} <- Content,
        string:trim(Text) =/= <<>>],
    lists:foreach(fun(Text) -> io:format("~ts~n", [Text]) end, Texts),
    Search = maps:get(<<"server_tool_use">>, Usage, #{}),
    io:format("Input tokens: ~B~nOutput tokens: ~B~nWeb search requests: ~B~n", [
        maps:get(<<"input_tokens">>, Usage),
        maps:get(<<"output_tokens">>, Usage),
        maps:get(<<"web_search_requests">>, Search, 0)
    ]),
    ok = anthropic_client:close(Client),
    % Require an answer after the server-side search.
    #{<<"stop_reason">> := <<"end_turn">>} = Message,
    true = maps:get(<<"web_search_requests">>, Search, 0) > 0,
    [_ | _] = Texts,
    ok.
