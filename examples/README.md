# Examples

![Erlang shell demo of approving a simulated file deletion](assets/deferred-tool-runner.gif)

## Getting started

Run these commands from the project root. Network examples use the Anthropic API and may incur usage charges. Set `ANTHROPIC_API_KEY` for an account with access to the selected model and resources. The SDK reads it by default.

```sh
export ANTHROPIC_API_KEY='your-api-key'
rebar3 shell
```

In the Erlang shell, start the application once:

```erlang
{ok, _} = application:ensure_all_started(anthropic).
```

Example output in a fresh Erlang VM

```erlang
{ok,[crypto,asn1,public_key,ssl,cowlib,gun,anthropic]}
```

The list contains the applications started by this call. If all required applications are already running, the result is:

```erlang
{ok,[]}
```

Run the commands for the module you choose. A line containing `% ...` marks omitted output. These examples use smaller output budgets than the Python originals. For another supported model, edit the `model` field before compiling. The examples show the normal cleanup path. Production code also needs cleanup after partial failure. For API details, see the [API reference](../docs/API.md).

## Contents

- [`agents.erl`](#agentserl) — Create a Managed Agent Session, send a message and read its events until idle.
- [`agents_comprehensive.erl`](#agents_comprehensiveerl) — Use versioned agents, a Vault credential, remote MCP, Skills and a custom tool in one Session.
- [`agents_with_files.erl`](#agents_with_fileserl) — Upload a CSV, mount it in a Managed Agent Session and ask the agent to read it.
- [`batch_results.erl`](#batch_resultserl) — Read the JSONL result records of an existing completed Message Batch.
- [`images.erl`](#imageserl) — Send a greeting with a PNG file and print the complete Message.
- [`managed-agents-streaming-deltas-manual.erl`](#managed-agents-streaming-deltas-manualerl) — Fold streamed Managed Agent message deltas into per-event previews.
- [`message_threads.erl`](#message_threadserl) — Send, fork and stream turns on independent immutable beta Message Thread views.
- [`messages.erl`](#messageserl) — Send a buffered message and continue the conversation with a second turn.
- [`messages_stream.erl`](#messages_streamerl) — Print streamed text, completed blocks and the final Message from the same request.
- [`structured_outputs.erl`](#structured_outputserl) — Extract an Order using an application JSON Schema and local validation.
- [`structured_outputs_streaming.erl`](#structured_outputs_streamingerl) — Read partial JSON snapshots and validate the final Order.
- [`thinking.erl`](#thinkingerl) — Request extended thinking and print the observed thinking and answer blocks.
- [`thinking_stream.erl`](#thinking_streamerl) — Print adaptive thinking and answer deltas in separate sections.
- [`tools.erl`](#toolserl) — Handle a tool call manually and send its result in the next Messages request.
- [`tools_runner.erl`](#tools_runnererl) — Use a beta Messages runner to execute the local weather callback.
- [`tools_runner_deferred_streaming.erl`](#tools_runner_deferred_streamingerl) — Hold a streamed tool call for approval before the runner dispatches it.
- [`tools_runner_search_tool.erl`](#tools_runner_search_toolerl) — Search local tool definitions and return a reference to a deferred weather tool.
- [`tools_stream.erl`](#tools_streamerl) — Compare weather tool input fragments with the accumulated JSON snapshot.
- [`web_search.erl`](#web_searcherl) — Use server-side web search and print Claude's content and usage.
- [`web_search_stream.erl`](#web_search_streamerl) — Watch a beta web search stream and inspect its final Message and usage.
- [Memory](#memory) — Persistent local memory used by Claude during chat.
  - [`memory/basic.erl`](#memorybasicerl) — Chat with Claude using a persistent local memory tool.
- [SDK](#sdk) — Client, response and local tool demonstrations.
  - [`sdk/catalog_and_files.erl`](#sdkcatalog_and_fileserl) — List models and download a Files object.
  - [`sdk/client.erl`](#sdkclienterl) — Share a Client context and read response metadata.
  - [`sdk/concurrent_client.erl`](#sdkconcurrent_clienterl) — Share a Client across two monitored processes.
  - [`sdk/local_toolset.erl`](#sdklocal_toolseterl) — Run a resource-backed tool and a synthetic computer driver.
  - [`sdk/local_workspace.erl`](#sdklocal_workspaceerl) — Write, read, and glob files in a temporary workspace.
  - [`sdk/representations.erl`](#sdkrepresentationserl) — Read Models as a raw Response, lazy Body, and Page.
  - [`sdk/resource_modes.erl`](#sdkresource_modeserl) — Use Message response modes and read Batch results.
- [Planned examples](#planned-examples)

## agents.erl

[Source](https://github.com/scalicon/anthropic-sdk-erlang/blob/main/examples/agents.erl). Create a Managed Agent Session, send a message and read its events until idle.

Requires Managed Agents permission to create and archive a Session, Agent and Environment. The example archives only the resources it creates.

```erlang
c("examples/agents.erl").
agents:run().
```

Output excerpt from one run

```erlang
Created environment env_01EeekvNfgqmmEhaQ1eoYHRv
Created agent agent_01MsEcqRHUg4cF6JmNqCoBWF
Session sesn_012oouGBYFyaHV9eFbuCZWH1, agent agent_01MsEcqRHUg4cF6JmNqCoBWF, environment env_01EeekvNfgqmmEhaQ1eoYHRv
#{<<"id">> => <<"sevt_01ShiGY6TYg4n3zwuubcytSA">>,
  <<"processed_at">> => <<"2026-12-16T22:22:12.867837Z">>,
  <<"type">> => <<"session.status_running">>}
% ...
#{<<"id">> => <<"sevt_018dZa9TBVjvcVs7B9bjUxAz">>,
  <<"processed_at">> => <<"2026-12-16T22:22:13.297580Z">>,
  <<"stop_details">> => null,
  <<"stop_reason">> => #{<<"type">> => <<"end_turn">>},
  <<"type">> => <<"session.status_idle">>}
ok
```

## agents_comprehensive.erl

[Source](https://github.com/scalicon/anthropic-sdk-erlang/blob/main/examples/agents_comprehensive.erl). Use versioned agents, a Vault credential, remote MCP, Skills and a custom tool in one Session.

Requires Managed Agents, Skills and Vault permissions and a restricted GitHub token. Export GITHUB_TOKEN before starting the shell. Remote MCP calls use this credential. The callback temperature is demonstration data. Archive or delete only the IDs printed by this run if it is interrupted.

```erlang
c("examples/agents_comprehensive.erl").
agents_comprehensive:run(<<"examples/data/greeting-SKILL.md">>).
```

Example output (expected shape, live NOT RUN)

```erlang
% Version metadata and Session events shortened.
Versions: #{<<"data">> => [#{<<"version">> => 2}]}
Created session sesn_..., agent agent_..., environment env_..., skill skill_..., vault vlt_..., credential cred_...
#{<<"type">> => <<"session.status_idle">>}
ok
```

## agents_with_files.erl

[Source](https://github.com/scalicon/anthropic-sdk-erlang/blob/main/examples/agents_with_files.erl). Upload a CSV, mount it in a Managed Agent Session and ask the agent to read it.

Requires Managed Agents permission to create and archive a Session, Agent and Environment. The example archives only the resources it creates. Requires Files upload and delete permissions. Use only non-sensitive data with the enabled agent toolset.

```erlang
c("examples/agents_with_files.erl").
agents_with_files:run(<<"examples/data/data.csv">>).
```

Output excerpt from one run

```erlang
Created environment env_01EWN23RCPNqU7nwXn6GWytz
Created agent agent_019ZZ9v6EtuKBrZXfJ32J64D
File file_017KP7s1Vu8Y4K91NqeTgbYh
Session sesn_012nrigmnkU5YPJfXHFGsXku, agent agent_019ZZ9v6EtuKBrZXfJ32J64D, environment env_01EWN23RCPNqU7nwXn6GWytz
% ...
#{<<"content">> =>
      [#{<<"text">> =>
             <<"The file is at `/mnt/session/uploads/data.csv`, not `/uploads/data.csv`. It has three columns:\n\n1. `alpha`\n2. `bravo`\n3. `charlie`\n\nIt also has two data rows: `1,2,3` and `4,5,6`.">>,
         <<"type">> => <<"text">>}],
  <<"id">> => <<"sevt_01RthRhq1k65Sbcmo5DweK9W">>,
  <<"processed_at">> => <<"2026-12-16T22:28:51.116366Z">>,
  <<"type">> => <<"agent.message">>}
% ...
#{<<"id">> => <<"sevt_01EBvs1tpE1wwkndHiFhpsY4">>,
  <<"processed_at">> => <<"2026-12-16T22:28:51.216422Z">>,
  <<"stop_details">> => null,
  <<"stop_reason">> => #{<<"type">> => <<"end_turn">>},
  <<"type">> => <<"session.status_idle">>}
ok
```

## batch_results.erl

[Source](https://github.com/scalicon/anthropic-sdk-erlang/blob/main/examples/batch_results.erl). Read the JSONL result records of an existing completed Message Batch.

Supply a completed Batch ID in your workspace. The example does not create or delete the Batch.

```erlang
c("examples/batch_results.erl").
batch_results:run(<<"msgbatch_replace_me">>).
```

Output excerpt from one run

```erlang
#{<<"custom_id">> => <<"erlang-example">>,
  <<"result">> =>
      #{<<"message">> =>
% ...
        <<"type">> => <<"succeeded">>}}
Records: 1
ok
```

## images.erl

[Source](https://github.com/scalicon/anthropic-sdk-erlang/blob/main/examples/images.erl). Send a greeting with a PNG file and print the complete Message.

Use a readable PNG file. The repository includes a small sample image.

```erlang
c("examples/images.erl").
images:run(<<"examples/data/logo.png">>).
```

Output from one run

```erlang
{"container":null,"content":[{"text":"Hello! The image you sent is a small 2×2 checkerboard pattern. It has two colors:\n\n- **Burnt orange / terracotta** in the top-left and bottom-right squares\n- **Pale peach / cream** in the top-right and bottom-left squares\n\nIs there something specific you'd like to do with it? I could describe it in more detail, suggest ways to use it in a design, or help with something else entirely.","type":"text"}],"diagnostics":null,"id":"msg_011Ci6BnqR3H2iDXtJaRknW2","model":"claude-sonnet-5-5","role":"assistant","stop_details":null,"stop_reason":"end_turn","stop_sequence":null,"type":"message","usage":{"cache_creation":{"ephemeral_1h_input_tokens":0,"ephemeral_5m_input_tokens":0},"cache_creation_input_tokens":0,"cache_read_input_tokens":0,"inference_geo":"global","input_tokens":24,"output_tokens":134,"output_tokens_details":{"thinking_tokens":0},"service_tier":"standard","speed":"standard"}}
ok
```

## managed-agents-streaming-deltas-manual.erl

[Source](https://github.com/scalicon/anthropic-sdk-erlang/blob/main/examples/managed-agents-streaming-deltas-manual.erl). Fold streamed Managed Agent message deltas into per-event previews.

Requires Managed Agents permission to create and archive a Session, Agent and Environment. The example archives only the resources it creates.

```erlang
c("examples/managed-agents-streaming-deltas-manual.erl").
'managed-agents-streaming-deltas-manual':run().
```

Output excerpt from one run

```erlang
% ...
Preview: [#{<<"text">> => <<"Waves f">>,<<"type">> => <<"text">>}]
Preview: [#{<<"text">> => <<"Waves fold into">>,<<"type">> => <<"text">>}]
% ...
Final: [#{<<"text">> =>
              <<"Waves fold into foam,\nSalt wind whispers to the shore.\nThe deep keeps its song.">>,
          <<"type">> => <<"text">>}]
ok
```

## message_threads.erl

[Source](https://github.com/scalicon/anthropic-sdk-erlang/blob/main/examples/message_threads.erl). Send, fork and stream turns on independent immutable beta Message Thread views.

Use an account with beta Message Threads enabled.

```erlang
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

## messages.erl

[Source](https://github.com/scalicon/anthropic-sdk-erlang/blob/main/examples/messages.erl). Send a buffered message and continue the conversation with a second turn.

```erlang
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

## messages_stream.erl

[Source](https://github.com/scalicon/anthropic-sdk-erlang/blob/main/examples/messages_stream.erl). Print streamed text, completed blocks and the final Message from the same request.

Call run_text/0 for the derived text stream or run_final/0 for its final Message.

```erlang
c("examples/messages_stream.erl").
messages_stream:run().
```

Output excerpt from one run

```erlang
Hello there! \x{1F44B} How can I help you today?

content block finished accumulating: #{<<"text">> =>
                                           <<72,101,108,108,111,32,116,104,101,
                                             114,101,33,32,240,159,145,139,32,
                                             72,111,119,32,99,97,110,32,73,32,
                                             104,101,108,112,32,121,111,117,32,
                                             116,111,100,97,121,63>>,
                                       <<"type">> => <<"text">>}

accumulated message: {"container":null,"content":[{"text":"Hello there! \x{1F44B} How can I help you today?","type":"text"}],"diagnostics":null,"id":"msg_011Ci6BgMQPU9T8cKd4qKn6P","model":"claude-sonnet-5-5","role":"assistant","stop_details":null,"stop_reason":"end_turn","stop_sequence":null,"type":"message","usage":{"cache_creation":{"ephemeral_1h_input_tokens":0,"ephemeral_5m_input_tokens":0},"cache_creation_input_tokens":0,"cache_read_input_tokens":0,"inference_geo":"global","input_tokens":14,"output_tokens":18,"output_tokens_details":{"thinking_tokens":0},"service_tier":"standard","speed":"standard"}}
ok
```

## structured_outputs.erl

[Source](https://github.com/scalicon/anthropic-sdk-erlang/blob/main/examples/structured_outputs.erl). Extract an Order using an application JSON Schema and local validation.

Requires structured outputs on Claude Sonnet 5.5. This example supplies its Order schema through output_config and validates the result locally.

```erlang
c("examples/structured_outputs.erl").
structured_outputs:run().
```

Output from one run

```erlang
Parsed order: #{product_name => <<"Green Tea">>,price => 5.5,quantity => 2}
ok
```

## structured_outputs_streaming.erl

[Source](https://github.com/scalicon/anthropic-sdk-erlang/blob/main/examples/structured_outputs_streaming.erl). Read partial JSON snapshots and validate the final Order.

Requires structured outputs on Claude Sonnet 5.5. This example supplies its Order schema through output_config and validates the result locally.

```erlang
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

## thinking.erl

[Source](https://github.com/scalicon/anthropic-sdk-erlang/blob/main/examples/thinking.erl). Request extended thinking and print the observed thinking and answer blocks.

```erlang
c("examples/thinking.erl").
thinking:run().
```

Output excerpt from one run

```erlang
% ...
Text: **Careful minds at work**
**Building AI to be safe**
**Helpful, honest, kind**

Syllable check:
- Line 1: Care-ful (2) minds (1) at (1) work (1) = 5
- Line 2: Build-ing (2) A-I (2) to (1) be (1) safe (1) = 7
- Line 3: Help-ful (2) hon-est (2) kind (1) = 5
ok
```

## thinking_stream.erl

[Source](https://github.com/scalicon/anthropic-sdk-erlang/blob/main/examples/thinking_stream.erl). Print adaptive thinking and answer deltas in separate sections.

```erlang
c("examples/thinking_stream.erl").
thinking_stream:run().
```

Output excerpt from one run

```erlang
% ...
Text:
-----
**Anthropic**

Careful minds at work,
Building AI to be safe:
Helpful, honest, kind.

**Syllable check:**
- Line 1: Care-ful (2) minds (1) at (1) work (1) = **5**
- Line 2: Build-ing (2) A-I (2) to (1) be (1) safe (1) = **7**
- Line 3: Help-ful (2) hon-est (2) kind (1) = **5**
ok
```

## tools.erl

[Source](https://github.com/scalicon/anthropic-sdk-erlang/blob/main/examples/tools.erl). Handle a tool call manually and send its result in the next Messages request.

```erlang
c("examples/tools.erl").
tools:run().
```

Output from one run

```erlang
Initial response: {"container":null,"content":[{"caller":{"type":"direct"},"id":"toolu_011PtgWcNVQKje6HqEd1ZBk9","input":{"location":"San Francisco, CA"},"name":"get_weather","type":"tool_use"}],"diagnostics":null,"id":"msg_011Ci6BoezkdojQH1uBUTxqq","model":"claude-sonnet-5-5","role":"assistant","stop_details":null,"stop_reason":"tool_use","stop_sequence":null,"type":"message","usage":{"cache_creation":{"ephemeral_1h_input_tokens":0,"ephemeral_5m_input_tokens":0},"cache_creation_input_tokens":0,"cache_read_input_tokens":0,"inference_geo":"global","input_tokens":396,"output_tokens":55,"output_tokens_details":{"thinking_tokens":0},"service_tier":"standard","speed":"standard"}}
Final response: {"container":null,"content":[{"text":"It's currently 73°F in San Francisco, CA.","type":"text"}],"diagnostics":null,"id":"msg_011Ci6BoiW6KjACp7CtvZE2q","model":"claude-sonnet-5-5","role":"assistant","stop_details":null,"stop_reason":"end_turn","stop_sequence":null,"type":"message","usage":{"cache_creation":{"ephemeral_1h_input_tokens":0,"ephemeral_5m_input_tokens":0},"cache_creation_input_tokens":0,"cache_read_input_tokens":0,"inference_geo":"global","input_tokens":463,"output_tokens":20,"output_tokens_details":{"thinking_tokens":0},"service_tier":"standard","speed":"standard"}}
ok
```

## tools_runner.erl

[Source](https://github.com/scalicon/anthropic-sdk-erlang/blob/main/examples/tools_runner.erl). Use a beta Messages runner to execute the local weather callback.

```erlang
c("examples/tools_runner.erl").
tools_runner:run().
```

Output excerpt from one run

```erlang
Fetching weather for San Francisco, CA in f
#{<<"container">> => null,
  <<"content">> =>
      [#{<<"text">> =>
             <<"It's sunny in San Francisco, CA right now, and the temperature is 68°F.">>,
         <<"type">> => <<"text">>}],
% ...
ok
```

## tools_runner_deferred_streaming.erl

[Source](https://github.com/scalicon/anthropic-sdk-erlang/blob/main/examples/tools_runner_deferred_streaming.erl). Hold a streamed tool call for approval before the runner dispatches it.

```erlang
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

## tools_runner_search_tool.erl

[Source](https://github.com/scalicon/anthropic-sdk-erlang/blob/main/examples/tools_runner_search_tool.erl). Search local tool definitions and return a reference to a deferred weather tool.

Use an account with the tool-search beta enabled.

```erlang
c("examples/tools_runner_search_tool.erl").
tools_runner_search_tool:run().
```

Output excerpt from one run

```erlang
#{<<"container">> => null,
  <<"content">> =>
      [#{<<"caller">> => #{<<"type">> => <<"direct">>},
         <<"id">> => <<"toolu_01LcEjQ1zoqNHyNKouWXz1Pb">>,
         <<"input">> => #{<<"keyword">> => <<"weather">>},
         <<"name">> => <<"search_available_tools">>,
         <<"type">> => <<"tool_use">>}],
% ...
      [#{<<"caller">> => #{<<"type">> => <<"direct">>},
         <<"id">> => <<"toolu_01Uj9EuHBKPXfUkvJthoKiLK">>,
         <<"input">> =>
             #{<<"location">> => <<"San Francisco, CA">>,
               <<"units">> => <<"f">>},
         <<"name">> => <<"get_weather">>,<<"type">> => <<"tool_use">>}],
% ...
Fetching weather for San Francisco, CA in f
#{<<"container">> => null,
  <<"content">> =>
      [#{<<"text">> =>
             <<"It's sunny in San Francisco right now, and the temperature is 68°F (20°C).">>,
         <<"type">> => <<"text">>}],
% ...
ok
```

## tools_stream.erl

[Source](https://github.com/scalicon/anthropic-sdk-erlang/blob/main/examples/tools_stream.erl). Compare weather tool input fragments with the accumulated JSON snapshot.

```erlang
c("examples/tools_stream.erl").
tools_stream:run().
```

Output excerpt from one run

```erlang
% ...
delta: <<"{\"locat">>
snapshot: {"locat
delta: <<"ion\": \"">>
snapshot: {"location": "
delta: <<"San Fra">>
snapshot: {"location": "San Fra
delta: <<"ncisco,">>
snapshot: {"location": "San Francisco,
delta: <<" CA\"}">>
snapshot: {"location": "San Francisco, CA"}

ok
```

## web_search.erl

[Source](https://github.com/scalicon/anthropic-sdk-erlang/blob/main/examples/web_search.erl). Use server-side web search and print Claude's content and usage.

Server-side web search must be enabled for your organization. This example permits one search.

```erlang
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

## web_search_stream.erl

[Source](https://github.com/scalicon/anthropic-sdk-erlang/blob/main/examples/web_search_stream.erl). Watch a beta web search stream and inspect its final Message and usage.

Server-side web search must be enabled for your organization. This example permits one search.

```erlang
c("examples/web_search_stream.erl").
web_search_stream:run().
```

Output excerpt from one run

```erlang
[Web search started...][Web search completed]
% ...
New York City is cloudy, cool and windy today (Wednesday, Dec 16), with some rain.
% ...
Input tokens: 13751
Output tokens: 861
Web search requests: 1
ok
```

## Memory

### memory/basic.erl

[Source](https://github.com/scalicon/anthropic-sdk-erlang/blob/main/examples/memory/basic.erl). Chat with Claude using a persistent local memory tool and explicit history controls.

From the project root, the example creates a local store under memory/memories. Enter a prompt or /quit, /exit, /clear, /memory_view, /memory_clear, or /debug. Memory survives exit. Run /memory_clear only in the dedicated directory you intend to clear.

```erlang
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
          <<"Here're the files and directories up to 2 levels deep in /memories, excluding hidden items:\n4K\t/memories\n84B\t/memories/profile.xml">>,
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

## SDK

### sdk/catalog_and_files.erl

[Source](https://github.com/scalicon/anthropic-sdk-erlang/blob/main/examples/sdk/catalog_and_files.erl). List available models and read a downloadable Files object into a binary.

Supply a downloadable service-generated File ID and scoped access. An ordinary upload is not necessarily downloadable. This example does not mutate Files.

```erlang
c("examples/sdk/catalog_and_files.erl").
catalog_and_files:run(<<"file_replace_me">>).
```

Example output (expected shape, live NOT RUN)

```erlang
% Model metadata shortened. The file field contains the downloaded bytes.
{ok, #{models => [#{<<"type">> => <<"model">>}],
       file => <<"example file bytes">>}}
```

### sdk/client.erl

[Source](https://github.com/scalicon/anthropic-sdk-erlang/blob/main/examples/sdk/client.erl). Share a Client context across views and return metadata from a Models request.

```erlang
c("examples/sdk/client.erl").
client:run().
```

Output excerpt from one run

```erlang
{ok,#{value =>
          #{<<"data">> =>
% ...
            <<"first_id">> => <<"claude-fable-5-2">>,
            <<"has_more">> => true,
            <<"last_id">> => <<"claude-fable-5-2">>},
      metadata =>
          #{status => 200,
            request_id => <<"req_011Ci6BjMEo9r7idcUz9yHpG">>,
% ...
                 #{name => <<"cf-ray">>,
                   value => <<"a6b116485a8877b9-KBP">>}]}}}
```

### sdk/concurrent_client.erl

[Source](https://github.com/scalicon/anthropic-sdk-erlang/blob/main/examples/sdk/concurrent_client.erl). List models concurrently with two monitored workers and one shared Client.

```erlang
c("examples/sdk/concurrent_client.erl").
concurrent_client:run().
```

Output excerpt from one run

```erlang
#{first =>
      {ok,{ok,#{<<"data">> =>
% ...
                <<"first_id">> => <<"claude-fable-5-2">>,
                <<"has_more">> => true,
                <<"last_id">> => <<"claude-fable-5-2">>}}},
  second =>
      {ok,{ok,#{<<"data">> =>
% ...
                <<"first_id">> => <<"claude-fable-5-2">>,
                <<"has_more">> => true,
                <<"last_id">> => <<"claude-haiku-5-5">>}}}}
```

### sdk/local_toolset.erl

[Source](https://github.com/scalicon/anthropic-sdk-erlang/blob/main/examples/sdk/local_toolset.erl). Exercise a resource-backed tool and a synthetic computer driver locally.

```erlang
c("examples/sdk/local_toolset.erl").
local_toolset:run().
```

Output from one run

```erlang
Resource-backed counter: 1
Synthetic cursor position: X=12,Y=34
ok
```

### sdk/local_workspace.erl

[Source](https://github.com/scalicon/anthropic-sdk-erlang/blob/main/examples/sdk/local_workspace.erl). Write, read and glob files in a private child directory, then remove that directory.

```erlang
c("examples/sdk/local_workspace.erl").
local_workspace:run(<<".">>).
```

Output from one run

```erlang
Write: wrote 8 bytes to notes.txt
Read line 2: two
Glob ./*.txt: notes.txt
Removed the temporary workspace.
ok
```

### sdk/representations.erl

[Source](https://github.com/scalicon/anthropic-sdk-erlang/blob/main/examples/sdk/representations.erl). Read Models as a raw Response, a lazy Body and an immutable Page.

```erlang
c("examples/sdk/representations.erl").
representations:run().
```

Output excerpt from one run

```erlang
JSON: #{<<"data">> =>
            [#{<<"capabilities">> =>
% ...
               <<"id">> => <<"claude-fable-5-2">>,
               <<"lifecycle">> => <<"active">>,<<"line">> => <<"fable">>,
               <<"max_input_tokens">> => 1000000,<<"max_tokens">> => 128000,
               <<"retires_at">> => null,<<"type">> => <<"model">>}],
        <<"first_id">> => <<"claude-fable-5-2">>,<<"has_more">> => true,
        <<"last_id">> => <<"claude-fable-5-2">>}
First bytes: <<"{\"data\":[{\"type\":\"model\",\"id\":\"c">>
Items: [#{<<"capabilities">> =>
% ...
Next: {ok,#{info =>
% ...
                  <<"first_id">> => <<"claude-haiku-5-5">>,
                  <<"has_more">> => true,
                  <<"last_id">> => <<"claude-haiku-5-5">>}}}
ok
```

### sdk/resource_modes.erl

[Source](https://github.com/scalicon/anthropic-sdk-erlang/blob/main/examples/sdk/resource_modes.erl). Count tokens, parse and stream Messages, then read a Batches Page and JSONL result.

Supply a completed Batch ID and use a model with structured outputs enabled.

```erlang
c("examples/sdk/resource_modes.erl").
resource_modes:run(<<"msgbatch_replace_me">>).
```

Output from one run

```erlang
13 input tokens; Message msg_011Ci6CG8xEYqupLZRZpju8X; parsed [#{index => 0,
                                                                 value =>
                                                                     #{<<"text">> =>
                                                                           <<"Hello, it's nice to meet you!">>,
                                                                       <<"type">> =>
                                                                           <<"text">>}}]; streamed Hello! It's nice to meet you.; 1 batches; 1 records
ok
```

## Planned examples

| Official Python example | Future Erlang path | Purpose | Current limitation |
| --- | --- | --- | --- |
| [`azure.py`](https://github.com/anthropics/anthropic-sdk-python/blob/c7000d81a2ebb2c449b4b46d4aa70718e1ee5df5/examples/azure.py) | `azure.erl` | Foundry Messages | Requires the Foundry constructor, authentication and routing. |
| [`bedrock.py`](https://github.com/anthropics/anthropic-sdk-python/blob/c7000d81a2ebb2c449b4b46d4aa70718e1ee5df5/examples/bedrock.py) | `bedrock.erl` | Bedrock Messages and streaming | Requires AWS signing, provider routing and EventStream. |
| [`fallbacks.py`](https://github.com/anthropics/anthropic-sdk-python/blob/c7000d81a2ebb2c449b4b46d4aa70718e1ee5df5/examples/fallbacks.py) | `fallbacks.erl` | Server and client model fallback | The server option exists. The full example still needs pinned refusal middleware state. |
| [`google_cloud.py`](https://github.com/anthropics/anthropic-sdk-python/blob/c7000d81a2ebb2c449b4b46d4aa70718e1ee5df5/examples/google_cloud.py) | `google_cloud.erl` | Google Cloud gateway | Requires provider authentication and routing. |
| [`managed-agents-observe-tool-calls.py`](https://github.com/anthropics/anthropic-sdk-python/blob/c7000d81a2ebb2c449b4b46d4aa70718e1ee5df5/examples/managed-agents-observe-tool-calls.py) | `managed-agents-observe-tool-calls.erl` | Observe tool calls during worker processing | The original workflow depends on a context-owned Bash toolset. |
| [`managed-agents-self-hosted-sandbox-worker.py`](https://github.com/anthropics/anthropic-sdk-python/blob/c7000d81a2ebb2c449b4b46d4aa70718e1ee5df5/examples/managed-agents-self-hosted-sandbox-worker.py) | `managed-agents-self-hosted-sandbox-worker.erl` | Poll and process work in a self-hosted worker | The full toolset requires context-owned Bash and overflow handling. |
| [`managed-agents-worker-dispatch.py`](https://github.com/anthropics/anthropic-sdk-python/blob/c7000d81a2ebb2c449b4b46d4aa70718e1ee5df5/examples/managed-agents-worker-dispatch.py) | `managed-agents-worker-dispatch.erl` | Dispatch a work item with per-Session tools | The original per-Session toolset requires the deferred context-owned Bash. |
| [`mcp_tool_runner.py`](https://github.com/anthropics/anthropic-sdk-python/blob/c7000d81a2ebb2c449b4b46d4aa70718e1ee5df5/examples/mcp_tool_runner.py) | `mcp_tool_runner.erl` | Discover tools over stdio and dispatch through the runner | An external stdio MCP adapter integration still needs verification. |
| [`vertex.py`](https://github.com/anthropics/anthropic-sdk-python/blob/c7000d81a2ebb2c449b4b46d4aa70718e1ee5df5/examples/vertex.py) | `vertex.erl` | Vertex Messages | Requires Vertex authentication and provider routing. |
| [`workload_identity.py`](https://github.com/anthropics/anthropic-sdk-python/blob/c7000d81a2ebb2c449b4b46d4aa70718e1ee5df5/examples/workload_identity.py) | `workload_identity.erl` | Workload identity federation | Requires the automatic token exchange and refresh workflow. |

[License](../LICENSE) · [Security policy](../SECURITY.md)
