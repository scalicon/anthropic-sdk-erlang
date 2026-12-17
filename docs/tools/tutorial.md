# Build a tool-using agent

Use a simulated calendar to request a tool action, execute it locally, send its result back under the original call ID, and read the answer. The example does not write to a real calendar.

Use `run/1` for a manual turn or `run_with_runner/1` for automated tool dispatch.

Add `src/calendar_guide.erl` to your project. Pass an open Client. Its caller closes the Client when finished.

```erlang
-module(calendar_guide).
-export([run/1, run_with_runner/1]).

run(Client) ->
    Params = params(definitions()),
    {ok, #{<<"content">> := Content}} =
        anthropic_client_messages:create(Client, Params#{tool_choice => #{type => <<"any">>}}),
    ToolResults = [result(Call) || #{<<"type">> := <<"tool_use">>} = Call <- Content],
    [_ | _] = ToolResults,
    History = maps:get(messages, Params) ++ [
        #{role => <<"assistant">>, content => Content},
        #{role => <<"user">>, content => ToolResults}
    ],
    {ok, #{<<"content">> := Answer}} =
        anthropic_client_messages:create(Client, Params#{messages => History, tool_choice => #{type => <<"none">>}}),
    print_text(Answer).

result(#{<<"id">> := Id, <<"name">> := Name, <<"input">> := Input}) ->
    case execute(Name, Input) of
        {ok, Text} -> #{type => <<"tool_result">>, tool_use_id => Id, content => Text};
        {error, Text} ->
            #{type => <<"tool_result">>, tool_use_id => Id, is_error => true, content => Text}
    end.

run_with_runner(Client) ->
    Tools = [begin
                 {ok, Tool} = anthropic_tool:new(Definition, fun callback/2),
                 Tool
             end || Definition <- definitions()],
    {ok, Runner} = anthropic_client_beta_messages:tool_runner(
        Client, params(Tools), #{max_iterations => 4}
    ),
    Outcome = anthropic_tool_runner:until_done(Runner),
    ok = anthropic_tool_runner:close(Runner),
    case Outcome of
        {ok, #{message := #{<<"content">> := Content}}} -> print_text(Content);
        {error, _} = Error -> Error
    end.

callback(#{name := Name, input := Input}, _Context) ->
    case execute(Name, Input) of
        {ok, _} = Success -> Success;
        {error, Text} -> {error, {tool_error, Text}}
    end.

definitions() ->
    [definition(<<"create_calendar_event">>, <<"Create a calendar event with attendees and optional recurrence">>),
     definition(<<"list_calendar_events">>, <<"List events in the demo calendar">>)].

definition(<<"create_calendar_event">> = Name, Description) ->
    String = #{<<"type">> => <<"string">>},
    DateTime = String#{<<"format">> => <<"date-time">>},
    #{name => Name, description => Description, input_schema => #{
        <<"type">> => <<"object">>,
        <<"properties">> => #{
            <<"title">> => String,
            <<"start">> => DateTime,
            <<"end">> => DateTime,
            <<"attendees">> => #{
                <<"type">> => <<"array">>, <<"items">> => String#{<<"format">> => <<"email">>}
            },
            <<"recurrence">> => #{
                <<"type">> => <<"object">>,
                <<"properties">> => #{
                    <<"frequency">> => #{<<"enum">> => [<<"daily">>, <<"weekly">>, <<"monthly">>]},
                    <<"count">> => #{<<"type">> => <<"integer">>, <<"minimum">> => 1}
                }
            }
        },
        <<"required">> => [<<"title">>, <<"start">>, <<"end">>]
    }};
definition(<<"list_calendar_events">> = Name, Description) ->
    #{name => Name, description => Description, input_schema => #{
        <<"type">> => <<"object">>,
        <<"properties">> => #{<<"date">> => #{<<"type">> => <<"string">>, <<"format">> => <<"date">>}},
        <<"required">> => [<<"date">>]
    }}.

params(Tools) ->
    #{model => <<"claude-opus-5-5">>, max_tokens => 1024, tools => Tools,
      messages => [#{role => <<"user">>,
          content => <<"Schedule a 30-minute sync with alice@example.com and bob@example.com on Monday, March 30, 2026 at 10am.">>}]}.

execute(<<"create_calendar_event">>, #{
    <<"title">> := Title, <<"start">> := Start, <<"end">> := End
} = Input) when is_binary(Title), is_binary(Start), is_binary(End) ->
    Event = #{
        title => Title, start => Start, 'end' => End,
        attendees => maps:get(<<"attendees">>, Input, []),
        recurrence => maps:get(<<"recurrence">>, Input, null)
    },
    {ok, iolist_to_binary(json:encode(#{status => <<"demo_created">>, event => Event}))};
execute(<<"list_calendar_events">>, #{<<"date">> := Date}) when is_binary(Date) ->
    {ok, iolist_to_binary(json:encode(#{date => Date, events => []}))};
execute(_, _) ->
    {error, <<"Unknown calendar tool or invalid event fields.">>}.

print_text(Content) ->
    lists:foreach(
        fun(#{<<"type">> := <<"text">>, <<"text">> := Text}) -> io:format("~ts~n", [Text]);
           (_) -> ok
        end, Content).
```

## Related documentation

- [Tutorial: Build a tool-using agent (Claude documentation)](https://platform.claude.com/docs/en/agents-and-tools/tool-use/build-a-tool-using-agent)
- [Erlang documentation index](../README.md)
- [Tool overview](overview.md)
