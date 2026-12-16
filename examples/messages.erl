%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(messages).

-moduledoc """
Send a buffered message and continue the conversation with a second turn.

From the project root:

```text
$ export ANTHROPIC_API_KEY='your-api-key'
$ rebar3 shell
1> {ok, _} = application:ensure_all_started(anthropic).
2> c("examples/messages.erl").
3> messages:run().
```

Copy the Erlang commands into the shell:

```erlang
{ok, _} = application:ensure_all_started(anthropic).
c("examples/messages.erl").
messages:run().
```

Output excerpt from one run

```erlang
#{<<"container">> => null,
  <<"content">> =>
      [#{<<"text">> => <<"Hello! How can I help you today?">>,
         <<"type">> => <<"text">>}],
% ...
        <<"service_tier">> => <<"standard">>,<<"speed">> => <<"standard">>}}
#{<<"container">> => null,
% ...
       #{<<"text">> =>
             <<"I'm doing well, thanks for asking! How about you? Is there anything on your mind today, or did you just want to chat?">>,
         <<"type">> => <<"text">>}],
% ...
        <<"service_tier">> => <<"standard">>,<<"speed">> => <<"standard">>}}
ok
```
""".

-export([run/0]).

-doc "Print two buffered Messages, retaining the first reply in the second request.".
-spec run() -> ok.
run() ->
    {ok, Client} = anthropic_client:new(#{
        api_key => os:getenv("ANTHROPIC_API_KEY") % Default; this option can be omitted.
    }),
    Hello = #{role => <<"user">>, content => <<"Hello!">>},
    Params = #{model => <<"claude-sonnet-5-5">>, max_tokens => 256, messages => [Hello]},
    {ok, First} = anthropic_client_messages:create(Client, Params),
    io:format("~p~n", [First]),
    % Preserve the first reply in the next request.
    History = [
        Hello,
        #{role => maps:get(<<"role">>, First), content => maps:get(<<"content">>, First)},
        #{role => <<"user">>, content => <<"How are you?">>}
    ],
    {ok, Second} = anthropic_client_messages:create(Client, Params#{messages => History}),
    io:format("~p~n", [Second]),
    ok = anthropic_client:close(Client).
