%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(structured_outputs_streaming).

-moduledoc """
Read partial JSON snapshots and validate the final Order.

Requires structured outputs on Claude Sonnet 5.5. This example supplies its Order schema through output_config and validates the result locally.

From the project root:

```text
$ export ANTHROPIC_API_KEY='your-api-key'
$ rebar3 shell
1> {ok, _} = application:ensure_all_started(anthropic).
2> c("examples/structured_outputs_streaming.erl").
3> structured_outputs_streaming:run().
```

Copy the Erlang commands into the shell:

```erlang
{ok, _} = application:ensure_all_started(anthropic).
c("examples/structured_outputs_streaming.erl").
structured_outputs_streaming:run().
```

Output from one run

```erlang
{ok,#{}}
{ok,#{<<"price">> => 5.5}}
{ok,#{<<"price">> => 5.5,<<"product_name">> => <<"Green T">>}}
{ok,#{<<"price">> => 5.5,<<"product_name">> => <<"Green Tea">>,
      <<"quantity">> => 2}}
Final parsed order: #{product_name => <<"Green Tea">>,price => 5.5,
                      quantity => 2}
ok
```
""".

-export([run/0]).

-define(PROMPT, <<
    "Extract the product name, price, and quantity from this customer message: "
    "Hi, I'd like to order 2 packs of Green Tea for 5.50 dollars each."
>>).

-type order() :: #{product_name := binary(), price := number(), quantity := integer()}.

-doc "Stream partial JSON and validate the final Order.".
-spec run() -> ok.
run() ->
    {ok, Client} = anthropic_client:new(#{
        api_key => os:getenv("ANTHROPIC_API_KEY") % Default; this option can be omitted.
    }),
    % Pass the application schema on the wire and validate the JSON locally.
    Params = #{
        model => <<"claude-sonnet-5-5">>,
        max_tokens => 256,
        messages => [#{role => <<"user">>, content => ?PROMPT}],
        output_config => #{
            format => #{
                type => <<"json_schema">>,
                schema => #{
                    type => <<"object">>,
                    properties => #{
                        product_name => #{type => <<"string">>},
                        price => #{type => <<"number">>},
                        quantity => #{type => <<"integer">>}
                    },
                    required => [<<"product_name">>, <<"price">>, <<"quantity">>],
                    additionalProperties => false
                }
            }
        }
    },
    {ok, Stream} = anthropic_client_messages:stream(Client, Params),
    {ok, Message} = show_snapshots(Stream),
    ok = anthropic_message_stream:close(Stream),
    #{<<"content">> := [#{<<"type">> := <<"text">>, <<"text">> := Text}]} = Message,
    io:format("Final parsed order: ~p~n", [order(json:decode(Text))]),
    ok = anthropic_client:close(Client).

-doc "Validate required Order properties and reject unexpected fields with a mismatch.".
-spec order(json:decode_value()) -> order().
order(
    #{<<"product_name">> := Product, <<"price">> := Price, <<"quantity">> := Quantity} = Order
) when
    is_binary(Product), is_number(Price), is_integer(Quantity), map_size(Order) =:= 3
->
    #{product_name => Product, price => Price, quantity => Quantity}.

-doc "Print partial JSON values and return the final observed Message.".
-spec show_snapshots(anthropic_message_stream:stream()) ->
    {ok, anthropic_structured_output:message()} | {error, term()}.
show_snapshots(Stream) ->
    case anthropic_message_stream:next(Stream) of
        {ok, #{type := text} = Event, Next} ->
            io:format("~p~n", [anthropic_message_stream:parsed_snapshot(Event)]),
            show_snapshots(Next);
        {ok, _, Next} ->
            show_snapshots(Next);
        eos ->
            anthropic_message_stream:get_final_message(Stream);
        {error, _} = Error ->
            Error
    end.
