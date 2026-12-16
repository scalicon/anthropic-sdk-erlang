%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(tools_runner_deferred_streaming).

-moduledoc """
Hold a streamed tool call for approval before the runner dispatches it.

From the project root:

```text
$ export ANTHROPIC_API_KEY='your-api-key'
$ rebar3 shell
1> {ok, _} = application:ensure_all_started(anthropic).
2> c("examples/tools_runner_deferred_streaming.erl").
3> tools_runner_deferred_streaming:run().
```

Copy the Erlang commands into the shell:

```erlang
{ok, _} = application:ensure_all_started(anthropic).
c("examples/tools_runner_deferred_streaming.erl").
tools_runner_deferred_streaming:run().
```

When `Allow? [y/N]` appears, enter `y` and press Enter to approve the simulated deletion.

Output excerpt from one run

```erlang
The model wants to run:
  delete_file(#{<<"path">> => <<"/tmp/demo/app.log">>})
Deleted /tmp/demo/app.log (demo).
[#{<<"text">> =>
       <<"I listed `/tmp/demo`, which had two files: `app.log` and `notes.txt`. Only `app.log` ends in `.log`, so I deleted it and left `notes.txt` alone.">>,
   <<"type">> => <<"text">>}]
ok
```

Run the example again and enter `n` at the same prompt to decline.

Output excerpt from one run

```erlang
The model wants to run:
  delete_file(#{<<"path">> => <<"/tmp/demo/app.log">>})
Stopped before running them.
ok
```
""".

-export([run/0]).

-doc "Hold a streamed tool call for approval before the runner dispatches it.".
-spec run() -> ok | {error, term()}.
run() ->
    {ok, Client} = anthropic_client:new(#{
        api_key => os:getenv("ANTHROPIC_API_KEY") % Default; this option can be omitted.
    }),
    {ok, ListFiles} = anthropic_tool:new(
        #{
            name => <<"list_files">>,
            description => <<"List the files in a directory.">>,
            input_schema => #{
                <<"type">> => <<"object">>,
                <<"required">> => [<<"directory">>],
                <<"properties">> => #{<<"directory">> => #{<<"type">> => <<"string">>}}
            }
        },
        fun(#{input := #{<<"directory">> := Directory}}, _) ->
            {ok, <<Directory/binary, "/app.log\n", Directory/binary, "/notes.txt">>}
        end
    ),
    {ok, DeleteFile} = anthropic_tool:new(
        #{
            name => <<"delete_file">>,
            description => <<"Delete a file in the demonstration list.">>,
            input_schema => #{
                <<"type">> => <<"object">>,
                <<"required">> => [<<"path">>],
                <<"properties">> => #{<<"path">> => #{<<"type">> => <<"string">>}}
            }
        },
        fun(#{input := #{<<"path">> := Path}}, _) ->
            % Simulate deletion as in the Python example.
            io:format("Deleted ~ts (demo).~n", [Path]),
            {ok, <<"Deleted ", Path/binary, ".">>}
        end
    ),
    {ok, Runner} = anthropic_client_beta_messages:tool_runner(
        Client,
        #{
            model => <<"claude-sonnet-5-5">>,
            max_tokens => 192,
            tools => [ListFiles, DeleteFile],
            messages => [
                #{
                    role => <<"user">>,
                    content =>
                        <<"List the files in /tmp/demo, then delete the ones that end in .log.">>
                }
            ]
        },
        #{stream => true, run_tools_eagerly => true, max_iterations => 10}
    ),
    Result = observe_turns(Runner),
    ok = anthropic_tool_runner:close(Runner),
    ok = anthropic_client:close(Client),
    Result.

-doc "Let the runner finish eager-only turns until a held call requires approval.".
-spec observe_turns(anthropic_tool_runner:runner()) -> ok | {error, term()}.
observe_turns(Runner) ->
    case anthropic_tool_runner:next(Runner) of
        {ok, Stream} ->
            ok = hold_calls(Stream, Runner),
            {ok, Calls} = anthropic_tool_runner:deferred_tool_calls(Runner),
            observe_calls(Calls, Runner);
        eof ->
            {error, no_deferred_call};
        {error, _} = Error ->
            Error
    end.

-doc "Advance with the runner still owning its cursor, or ask before dispatching held calls.".
-spec observe_calls([anthropic_tool:call()], anthropic_tool_runner:runner()) ->
    ok | {error, term()}.
observe_calls([], Runner) ->
    observe_turns(Runner);
observe_calls(Calls, Runner) ->
    confirm(Calls, Runner).

-doc "Hold the tool by ID as soon as its start event arrives.".
-spec hold_calls(anthropic_message_stream:stream(), anthropic_tool_runner:runner()) ->
    ok | {error, term()}.
hold_calls(Stream, Runner) ->
    case anthropic_message_stream:next(Stream) of
        {ok,
            #{
                <<"type">> := <<"content_block_start">>,
                <<"content_block">> := #{
                    <<"type">> := <<"tool_use">>,
                    <<"id">> := Id,
                    <<"name">> := <<"delete_file">>
                }
            },
            Next} ->
            % Let listing run eagerly while holding deletion for approval.
            ok = anthropic_tool_runner:defer_tool_call(Runner, Id),
            hold_calls(Next, Runner);
        {ok, #{type := text, text := Text}, Next} ->
            io:format("~ts", [Text]),
            hold_calls(Next, Runner);
        {ok, _, Next} ->
            hold_calls(Next, Runner);
        eos ->
            ok;
        {error, _} = Error ->
            Error
    end.

-doc "Dispatch held calls only after an explicit yes, then print the final answer.".
-spec confirm([anthropic_tool:call(), ...], anthropic_tool_runner:runner()) -> ok.
confirm(Calls, Runner) ->
    io:format("~nThe model wants to run:~n"),
    lists:foreach(
        fun(#{name := Name, input := Input}) ->
            io:format("  ~ts(~p)~n", [Name, Input])
        end,
        Calls
    ),
    case io:get_line("Allow? [y/N] ") of
        "y\n" ->
            {ok, #{message := #{<<"content">> := Content}}} = anthropic_tool_runner:until_done(
                Runner
            ),
            io:format("~p~n", [Content]);
        _ ->
            io:format("Stopped before running them.~n")
    end.
