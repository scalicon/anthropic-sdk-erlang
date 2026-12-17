# Function tools

## Define tools

Pass a JSON Schema object in `input_schema` and binary `name` and `description` fields in the tool definition. For manual dispatch, include the definition in Messages `tools`. For a local runner, call `anthropic_tool:new(Definition, Callback)`. It returns `{ok, Tool}` or `{error, invalid_tool}`. The callback takes the normalized call and a context containing `ref` and `deadline`.

## Handle tool calls

Manual callers send a `tool_result` that carries `tool_use_id` and the text or supported content. Mark ordinary failures with `is_error`. Runner callbacks return `{ok, TextOrBlocks}` or `{error, {tool_error, TextOrBlocks}}`. The runner publishes the tool result and advances the conversation. Treat callback resources as application-owned unless covered by an explicit ownership contract.

<a name="resource-backed-function-tools"></a>

## Resource-backed tools

`anthropic_tool:factory(Definition, Callbacks)` accepts `acquire/1`, `execute/3` and `release/2` functions in the callback map. Acquire receives a tool context and returns `{ok, Resource}` or `{error, Reason}`. Execute receives the resource, the observed call and its context. Release receives the resource and its cleanup context. The default `acquisition => lazy` shares one resource across calls to the tool instance. Use `eager` to acquire during construction. Call `anthropic_tool:close/1` for an application-owned tool. It returns `{error, busy}` while a call uses the resource. Owner termination stops new calls and waits for existing users to release their checkout. By default a Session runner has permission to release a registered factory tool. Set `ownership => borrowed` to leave explicit close to the application. Ordinary tools and MCP sessions remain borrowed.

## Define and execute a calendar tool

Add `src/function_tools_guide.erl` to your project. Pass an open Client. Its caller closes the Client when finished.

```erlang
-module(function_tools_guide).
-export([run/1]).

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

## Acquire a resource on first use

```erlang
-module(factory_guide).
-export([run_factory/0]).

run_factory() ->
{ok, Tool} = anthropic_tool:factory(#{name => <<"status">>, input_schema => #{}}, #{
        acquire => fun(_) -> {ok, atomics:new(1, [])} end,
        execute => fun(Counter, _, _) ->
            {ok, integer_to_binary(atomics:add_get(Counter, 1, 1))}
        end,
        release => fun(_, _) -> ok end
    }),
    {ok, Registry} = anthropic_tool:registry([Tool]),
    Context = #{ref => make_ref(), deadline => erlang:monotonic_time(millisecond) + 1000},
    {ok, #{content := Count = <<"1">>}} = anthropic_tool:result(
        Registry, #{id => <<"local">>, name => <<"status">>, input => #{}}, Context
    ),
    io:format("Resource-backed counter: ~ts~n", [Count]),
    ok = anthropic_tool:close(Tool).
```

## Related documentation

- [Define tools (Claude documentation)](https://platform.claude.com/docs/en/agents-and-tools/tool-use/define-tools)
- [Handle tool calls (Claude documentation)](https://platform.claude.com/docs/en/agents-and-tools/tool-use/handle-tool-calls)
- [Erlang documentation index](../README.md)
- [Tool overview](overview.md)
