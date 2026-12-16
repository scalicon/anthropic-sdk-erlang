%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(basic).

-moduledoc """
Chat with Claude using a persistent local memory tool and explicit history controls.

From the project root, the example creates a local store under memory/memories. Enter a prompt or /quit, /exit, /clear, /memory_view, /memory_clear, or /debug. Memory survives exit. Run /memory_clear only in the dedicated directory you intend to clear.

From the project root:

```text
$ export ANTHROPIC_API_KEY='your-api-key'
$ rebar3 shell
1> {ok, _} = application:ensure_all_started(anthropic).
2> c("examples/memory/basic.erl").
3> basic:run().
```

Copy the Erlang commands into the shell:

```erlang
{ok, _} = application:ensure_all_started(anthropic).
c("examples/memory/basic.erl").
basic:run().
```

At each `You:` prompt, enter the next input and press Enter. The input blocks below are typed by you.

`/memory_clear` removes stored files. Use a dedicated checkout or store before replaying the sequence.

Input

```text
Your favorite color is teal. Please remember it.
```

Output excerpt from one run

```erlang
% ...
Claude: [#{<<"text">> =>
               <<"Got it. My favorite color is teal, and I've saved that to memory.">>,
           <<"type">> => <<"text">>}]
% ...
```

Input

```text
/debug
```

Output excerpt from one run

```erlang
% ...
Last response ID: <<"msg_011Ci6C4e1PJtDj65dzh9Cyy">>
Last API call usage: #{<<"cache_creation">> =>
                           #{<<"ephemeral_1h_input_tokens">> => 0,
                             <<"ephemeral_5m_input_tokens">> => 0},
                       <<"cache_creation_input_tokens">> => 0,
                       <<"cache_read_input_tokens">> => 0,
                       <<"inference_geo">> => <<"global">>,
                       <<"input_tokens">> => 2159,<<"output_tokens">> => 25,
                       <<"output_tokens_details">> =>
                           #{<<"thinking_tokens">> => 0},
                       <<"service_tier">> => <<"standard">>,
                       <<"speed">> => <<"standard">>}
```

Input

```text
/memory_view
```

Output from one run

```erlang
{ok,#{type => tool_result,
      content =>
          <<"Here're the files and directories up to 2 levels deep in /memories, excluding hidden items:\\n4K\\t/memories\\n84B\\t/memories/profile.xml">>,
      tool_use_id => <<"local-view">>}}
```

Input

```text
/clear
```

The terminal prompts again. The next `/debug` shows that the conversation is empty.

Input

```text
/debug
```

Output from one run

```erlang
Conversation history: []
Last response ID: undefined
Last API call usage: #{}
```

Input

```text
/memory_clear
```

Output from one run

```erlang
{ok,<<"All memory cleared">>}
```

Input

```text
/quit
```

Output from one run

```erlang
ok
```
""".

-export([run/0]).

-define(DEFAULT_MEMORY_SYSTEM_PROMPT, <<
    "- Do not just store the conversation history.\n"
    "- No need to mention the memory tool or what you write unless asked.\n"
    "- Store facts about the user and their preferences.\n"
    "- Before responding, check memory to adjust technical depth and response style.\n"
    "- Keep memories up-to-date by removing outdated information and adding new details.\n"
    "- Use an XML format like <xml><name>John Doe</name></user></xml>."
>>).
-define(DEFAULT_CONTEXT_MANAGEMENT, #{
    edits => [
        #{
            type => <<"clear_tool_uses_20250919">>,
            trigger => #{type => <<"input_tokens">>, value => 30000},
            keep => #{type => <<"tool_uses">>, value => 3},
            clear_at_least => #{type => <<"input_tokens">>, value => 5000},
            exclude_tools => [<<"web_search">>]
        }
    ]
}).

-doc "Chat with Claude using a persistent local memory tool and explicit history controls.".
-spec run() -> ok.
run() ->
    {ok, Client} = anthropic_client:new(#{
        api_key => os:getenv("ANTHROPIC_API_KEY") % Default; this option can be omitted.
    }),
    {ok, Store} = anthropic_local_memory:open(#{}),
    ok = chat(#{client => Client, store => Store, history => [], last => #{}}),
    ok = anthropic_client:close(Client).

-type state() :: #{
    client := anthropic_client:client(),
    store := anthropic_local_memory:store(),
    history := [anthropic_client_messages:message_param()],
    last := anthropic_structured_output:message()
}.

-doc "Read one line at a time; EOF and exit commands return normally.".
-spec chat(state()) -> ok.
chat(State) ->
    case io:get_line("You: ") of
        eof -> ok;
        {error, _} -> ok;
        Line -> command(string:trim(Line), State)
    end.

-doc "Apply local chat or memory commands and send any other line as a user turn.".
-spec command(string(), state()) -> ok.
command("/quit", _) ->
    ok;
command("/exit", _) ->
    ok;
command("", State) ->
    chat(State);
command("/clear", State) ->
    chat(State#{history := [], last := #{}});
command("/debug", #{history := History, last := Last} = State) ->
    io:format(
        "Conversation history: ~p~nLast response ID: ~p~nLast API call usage: ~p~n",
        [History, maps:get(<<"id">>, Last, undefined), maps:get(<<"usage">>, Last, #{})]
    ),
    chat(State);
command("/memory_clear", #{store := Store} = State) ->
    io:format("~p~n", [anthropic_local_memory:clear(Store, context())]),
    chat(State);
command("/memory_view", #{store := Store} = State) ->
    {ok, Registry} = anthropic_tool:registry([anthropic_local_memory:tool(Store)]),
    View = #{
        id => <<"local-view">>,
        name => <<"memory">>,
        input => #{<<"command">> => <<"view">>, <<"path">> => <<"/memories">>}
    },
    io:format("~p~n", [anthropic_tool:result(Registry, View, context())]),
    chat(State);
command(Text, State) ->
    chat(turn(unicode:characters_to_binary(Text), State)).

-doc "Create a short-lived deadline for a local memory command.".
-spec context() -> anthropic_tool:context().
context() ->
    #{ref => make_ref(), deadline => erlang:monotonic_time(millisecond) + 3000}.

-doc "Drain one runner, retaining messages and tool results for the next user turn.".
-spec turn(binary(), state()) -> state().
turn(Text, #{client := Client, store := Store, history := History, last := Last} = State) ->
    Messages = History ++ [#{role => <<"user">>, content => Text}],
    {ok, Runner} = anthropic_client_beta_messages:tool_runner(
        Client,
        #{
            model => <<"claude-sonnet-5-5">>,
            max_tokens => 256,
            messages => Messages,
            tools => [anthropic_local_memory:tool(Store)],
            thread => false,
            system => ?DEFAULT_MEMORY_SYSTEM_PROMPT,
            betas => [<<"context-management-2025-06-27">>],
            context_management => ?DEFAULT_CONTEXT_MANAGEMENT
        },
        #{max_iterations => 4}
    ),
    {Updated, NewLast} = replies(Runner, Messages, Last),
    ok = anthropic_tool_runner:close(Runner),
    State#{history := Updated, last := NewLast}.

-doc "Append assistant blocks and each cached tool result in wire order.".
-spec replies(
    anthropic_tool_runner:runner(),
    [anthropic_client_messages:message_param()],
    anthropic_structured_output:message()
) ->
    {[anthropic_client_messages:message_param()], anthropic_structured_output:message()}.
replies(Runner, History, Last) ->
    case anthropic_tool_runner:next(Runner) of
        {ok, #{message := #{<<"content">> := Content} = Message}} ->
            io:format("Claude: ~p~nUsage: ~p~n", [Content, maps:get(<<"usage">>, Message, #{})]),
            show_edits(Message),
            Next = History ++ [#{role => <<"assistant">>, content => Content}],
            replies(Runner, Next ++ tool_result(Runner), Message);
        eof ->
            {History, Last};
        {error, Reason} ->
            io:format("Request failed: ~p~n", [Reason]),
            {History, Last}
    end.

-doc "Print context edits if the service reports that it applied any.".
-spec show_edits(anthropic_structured_output:message()) -> ok.
show_edits(#{<<"context_management">> := #{<<"applied_edits">> := [_ | _] = Edits}}) ->
    io:format("Applied context edits: ~p~n", [Edits]);
show_edits(_) ->
    ok.

-doc "Return the observed tool result message if this turn made local calls.".
-spec tool_result(anthropic_tool_runner:runner()) -> [anthropic_client_messages:message_param()].
tool_result(Runner) ->
    case anthropic_tool_runner:generate_tool_call_response(Runner) of
        {ok, Message} -> [Message];
        none -> [];
        {error, Reason} -> error(Reason)
    end.
