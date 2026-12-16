%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(tools_stream).

-moduledoc """
Compare weather tool input fragments with the accumulated JSON snapshot.

From the project root:

```text
$ export ANTHROPIC_API_KEY='your-api-key'
$ rebar3 shell
1> {ok, _} = application:ensure_all_started(anthropic).
2> c("examples/tools_stream.erl").
3> tools_stream:run().
```

Copy the Erlang commands into the shell:

```erlang
{ok, _} = application:ensure_all_started(anthropic).
c("examples/tools_stream.erl").
tools_stream:run().
```

Output excerpt from one run

```erlang
% ...
delta: <<"{\\"locat">>
snapshot: {"locat
delta: <<"ion\\": \\"">>
snapshot: {"location": "
delta: <<"San Fra">>
snapshot: {"location": "San Fra
delta: <<"ncisco,">>
snapshot: {"location": "San Francisco,
delta: <<" CA\\"}">>
snapshot: {"location": "San Francisco, CA"}

ok
```
""".

-export([run/0]).

-doc "Print each weather tool input fragment and its accumulated JSON snapshot.".
-spec run() -> ok.
run() ->
    {ok, Client} = anthropic_client:new(#{
        api_key => os:getenv("ANTHROPIC_API_KEY") % Default; this option can be omitted.
    }),
    {ok, Stream} = anthropic_client_messages:stream(Client, #{
        model => <<"claude-sonnet-5-5">>,
        max_tokens => 256,
        messages => [#{role => <<"user">>, content => <<"What is the weather in SF?">>}],
        tools => [
            #{
                name => <<"get_weather">>,
                description => <<"Get the weather at a specific location">>,
                input_schema => #{
                    <<"type">> => <<"object">>,
                    <<"properties">> => #{
                        <<"location">> => #{
                            <<"type">> => <<"string">>,
                            <<"description">> => <<"City and state, e.g. San Francisco, CA">>
                        },
                        <<"unit">> => #{
                            <<"type">> => <<"string">>,
                            <<"enum">> => [<<"celsius">>, <<"fahrenheit">>]
                        }
                    },
                    <<"required">> => [<<"location">>]
                }
            }
        ]
    }),
    ok = print_inputs(Stream),
    ok = anthropic_message_stream:close(Stream),
    ok = anthropic_client:close(Client).

-doc "Read through EOF while printing incremental tool input.".
-spec print_inputs(anthropic_message_stream:stream()) -> ok | {error, term()}.
print_inputs(Stream) ->
    case anthropic_message_stream:next(Stream) of
        {ok, #{type := input_json, partial_json := Delta, snapshot := Snapshot}, Next} ->
            io:format("delta: ~p~nsnapshot: ~ts~n", [Delta, Snapshot]),
            print_inputs(Next);
        {ok, _, Next} ->
            print_inputs(Next);
        eos ->
            io:nl();
        {error, _} = Error ->
            Error
    end.
