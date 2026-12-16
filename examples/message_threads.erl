%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(message_threads).

-moduledoc """
Send, fork and stream turns on independent immutable beta Message Thread views.

Use an account with beta Message Threads enabled.

From the project root:

```text
$ export ANTHROPIC_API_KEY='your-api-key'
$ rebar3 shell
1> {ok, _} = application:ensure_all_started(anthropic).
2> c("examples/message_threads.erl").
3> message_threads:run().
```

Copy the Erlang commands into the shell:

```erlang
{ok, _} = application:ensure_all_started(anthropic).
c("examples/message_threads.erl").
message_threads:run().
```

Output excerpt from one run

```erlang
Stop reason: end_turn
[#{<<"text">> =>
       <<"Happy to help! What's your order number, and what would you like to know about it?">>,
   <<"type">> => <<"text">>}]
I don't have Acme's standard shipping times, so I don't want to guess. If you send me the order number, I can look up your order's shipping status.
Stop reason: end_turn
% ...
[#{<<"caller">> => #{<<"type">> => <<"direct">>},
   <<"id">> => <<"toolu_01WnMZK2KuygGVCKVtKP7xEF">>,
   <<"input">> => #{<<"order_id">> => <<"4821">>},
   <<"name">> => <<"lookup_order">>,<<"type">> => <<"tool_use">>}]
Stop reason: tool_use
[#{<<"text">> =>
       <<"Order #4821 shipped two days ago and should arrive tomorrow. Is there anything else I can help with?">>,
   <<"type">> => <<"text">>}]
Stop reason: end_turn
% ...
Stop reason: end_turn
[#{<<"text">> =>
       <<"You're welcome! I hope your order arrives on time tomorrow. Have a great day!">>,
   <<"type">> => <<"text">>}]
% ...
Stop reason: end_turn
ok
```
""".

-export([run/0]).

-define(SYSTEM, <<"You are a support agent for Acme. Keep replies short.">>).

-doc "Continue a support conversation through buffered and streaming turns, runners, a fork and escalation.".
-spec run() -> ok.
run() ->
    {ok, Client} = anthropic_client:new(#{
        api_key => os:getenv("ANTHROPIC_API_KEY") % Default; this option can be omitted.
    }),
    {ok, Lookup} = anthropic_tool:new(
        #{
            name => <<"lookup_order">>,
            description => <<"Look up the shipping status of an order.">>,
            input_schema => #{
                <<"type">> => <<"object">>,
                <<"properties">> => #{<<"order_id">> => #{<<"type">> => <<"string">>}},
                <<"required">> => [<<"order_id">>]
            }
        },
        fun(#{input := #{<<"order_id">> := Id}}, _) ->
            {ok, <<"Order ", Id/binary, " shipped two days ago and arrives tomorrow.">>}
        end
    ),
    Params = #{
        model => <<"claude-sonnet-5-5">>, max_tokens => 1024, system => ?SYSTEM, tools => [Lookup]
    },
    {ok, Thread} = anthropic_client_beta_messages:thread(Client, Params),
    {ok, First, Next} = anthropic_message_thread:send(
        Thread,
        #{messages => [user(<<"Hi! I have a question about an order.">>)]},
        #{}
    ),
    ok = report_stop(First),
    io:format("~p~n", [maps:get(<<"content">>, First)]),
    {ok, #{stream := Stream, finish := Finish}} = anthropic_message_thread:stream(
        Next,
        #{
            messages => [
                user(
                    <<"Before I find the order number: how long does standard shipping usually take?">>
                )
            ]
        },
        #{}
    ),
    {ok, _} = anthropic_message_stream:text_stream(fun print_text/2, ok, Stream),
    {ok, #{message := StreamedMessage}, Streamed} = Finish(Stream),
    ok = anthropic_message_stream:close(Stream),
    io:nl(),
    ok = report_stop(StreamedMessage),

    % A runner owns its continuation. Rebuild the immutable view from the observed history.
    Located = runner_turn(
        Client,
        Params,
        Streamed,
        user(<<"It's order #4821 and it hasn't arrived. Can you check where it is?">>),
        false
    ),
    Continued = runner_turn(
        Client,
        Params,
        Located,
        user(<<"Thanks. What should I do if it isn't here by then?">>),
        true
    ),

    % Continue the cancellation branch and the original branch independently.
    Cancelled = runner_turn(
        Client,
        Params,
        anthropic_message_thread:fork(Continued),
        user(<<"Actually, I'd rather cancel the order and get a refund.">>),
        false
    ),
    {ok, Original, _} = anthropic_message_thread:send(
        Continued,
        #{messages => [user(<<"Great, I'll wait for it. Thanks!">>)]},
        #{}
    ),
    ok = report_stop(Original),
    io:format("~p~n", [maps:get(<<"content">>, Original)]),
    #{messages := History} = anthropic_message_thread:state(Cancelled),
    {ok, Escalation} = anthropic_client_beta_messages:thread(
        Client,
        Params#{model => <<"claude-opus-5-5">>, messages => History}
    ),
    {ok, Decision, _} = anthropic_message_thread:send(
        Escalation,
        #{messages => [user(<<"Can you approve the refund?">>)]},
        #{}
    ),
    io:format("~p~n", [maps:get(<<"content">>, Decision)]),
    ok = anthropic_client:close(Client),
    ok = report_stop(Decision).

-doc "Make a user turn from text.".
-spec user(binary()) -> anthropic_client_messages:message_param().
user(Text) ->
    #{role => <<"user">>, content => Text}.

-doc "Print a text delta and preserve the fold accumulator.".
-spec print_text(binary(), ok) -> ok.
print_text(Text, ok) ->
    io:format("~ts", [Text]).

-doc "Drain a thread runner and retain assistant messages and tool results for the next view.".
-spec runner_turn(
    anthropic_client:client(),
    anthropic_message_thread:empty_params(),
    anthropic_message_thread:thread(),
    anthropic_client_messages:message_param(),
    boolean()
) ->
    anthropic_message_thread:thread().
runner_turn(Client, Params, Thread, Input, Streaming) ->
    Pending = anthropic_message_thread:append(Thread, [Input]),
    #{messages := History} = anthropic_message_thread:state(Pending),
    {ok, Runner} = anthropic_message_thread:tool_runner(
        Pending,
        #{max_iterations => 3, stream => Streaming}
    ),
    NewHistory = replies(Runner, History, Streaming),
    ok = anthropic_tool_runner:close(Runner),
    {ok, Continued} = anthropic_client_beta_messages:thread(Client, Params#{messages => NewHistory}),
    Continued.

-doc "Collect each runner turn and any generated tool result in order.".
-spec replies(
    anthropic_tool_runner:runner(), [anthropic_client_messages:message_param()], boolean()
) ->
    [anthropic_client_messages:message_param()].
replies(Runner, History, Streaming) ->
    case anthropic_tool_runner:next(Runner) of
        {ok, Reply} ->
            Message = show_reply(Reply, Streaming),
            ok = report_stop(Message),
            Assistant = #{role => <<"assistant">>, content => maps:get(<<"content">>, Message)},
            Results =
                case anthropic_tool_runner:generate_tool_call_response(Runner) of
                    {ok, Result} -> [Result];
                    none -> []
                end,
            replies(Runner, History ++ [Assistant] ++ Results, Streaming);
        eof ->
            History
    end.

-doc "Display a buffered reply or consume the text of a streamed reply.".
-spec show_reply(
    anthropic_structured_output:parsed_message() | anthropic_message_stream:stream(),
    boolean()
) -> anthropic_structured_output:message().
show_reply(#{message := Message}, false) ->
    io:format("~p~n", [maps:get(<<"content">>, Message)]),
    Message;
show_reply(Stream, true) ->
    {ok, _} = anthropic_message_stream:text_stream(fun print_text/2, ok, Stream),
    {ok, Message} = anthropic_message_stream:get_final_message(Stream),
    io:nl(),
    Message.

-doc "Report normal stops and intermediate tool calls. A truncated turn cannot advance the conversation.".
-spec report_stop(anthropic_structured_output:message()) -> ok.
report_stop(#{<<"stop_reason">> := Reason}) when Reason =:= <<"end_turn">>; Reason =:= <<"tool_use">> ->
    io:format("Stop reason: ~ts~n", [Reason]).
