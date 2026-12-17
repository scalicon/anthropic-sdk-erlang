# Messages tool runner

## Define tools, dispatch turns and close

Add `src/calendar_runner_guide.erl` to your project. Pass an open Client. Its caller closes the Client when finished.

```erlang
-module(calendar_runner_guide).
-export([run/1]).

run(Client) ->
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

### Messages tool runner

Call `anthropic_client_beta_messages:tool_runner(Client, Params, Options)` with `#{model := binary(), max_tokens := non_neg_integer(), messages := [Message], tools := [Tool]}`. It returns `{ok, Runner}` or an error such as `invalid_runner_params`, `invalid_runner_options` or a tool registration error. The runner borrows the Client. Omit `thread` for server-thread behavior, or set `thread => false` to send full history. Tools can mix local callables, [MCP adapters](../mcp/local-adapters.md#local-mcp-adapters) and wire-only definitions.

| Option | Default | Effect |
|---|---|---|
| `stream` | `false` | Return a process-owned typed stream per turn when true. |
| `run_tools_eagerly` | `false` | Requires streaming. Dispatch completed calls as they become eligible. |
| `max_iterations` | `infinity` | Non-negative turn budget. Zero yields EOF before a request. At the limit the runner can resolve the last turn's calls once without sending another turn. |
| `output_format` | Omitted | Optional local [structured output descriptor](../model-capabilities/structured-outputs.md#structured-messages-and-snapshots). |
| `request` | `#{}` | Resource request options, including timeout overrides. |

`anthropic_tool_runner:next/1` starts the first request and returns `{ok, ParsedMessageOrStream}`, `eof` or `{error, Reason}`. `anthropic_tool_runner:until_done/1` drains the runner and returns `{ok, ParsedMessage}` or an error (including `empty_runner` if no turn ran). Advancing a streamed turn finalizes its live stream and dispatches its tools. Close the runner from its owner with `anthropic_tool_runner:close/1`. `{ok, pending}` means an active operation accepted cancellation and is draining. Close the borrowed Client separately once finished with its other work.

An ordinary tool failure becomes a `tool_result` with `is_error => true`. A callback can return `{error, {tool_error, Content}}` with text or ordered content blocks. The SDK replaces malformed UTF-8 in tool text with U+FFFD before publishing. `anthropic_tool_runner:generate_tool_call_response/1` yields `{ok, ToolResultMessage}`, `none` or an error. It caches results for the current turn so access and follow-up failure do not invoke tools again.

An eager call becomes eligible when the model advances to the next block or ends with `tool_use`. Use `anthropic_tool_runner:defer_tool_call/2` with the call ID or a map containing it, before dispatch, to hold it. Later calls in the same toolset wait behind the held call. `anthropic_tool_runner:deferred_tool_calls/1` lists the held calls in observed order. See the runnable [deferred runner example](../../examples/README.md#tools_runner_deferred_streamingerl). Use `anthropic_tool_runner:add_tools/2` and `anthropic_tool_runner:remove_tools/2` with inline-tools to stage definition changes.

`anthropic_tool_runner:set_messages_params/2` replaces the next turn's Messages parameters with a map containing `model`, `max_tokens` and `messages`. Omitted beta and scope fields are inherited, except an omitted user profile is dropped when the previous billing policy is removed. Set parameters between turns. An open stream returns `{error, busy}` and a change to a threaded system or tools definition returns `{error, immutable_thread_definition}`. A successful update invalidates unpublished cached tool results.

## Related documentation

- [Tool runner (SDK) (Claude documentation)](https://platform.claude.com/docs/en/agents-and-tools/tool-use/tool-runner)
- [Runnable Messages runner](../../examples/README.md#tools_runnererl)
- [Erlang documentation index](../README.md)
- [Tool overview](overview.md)
