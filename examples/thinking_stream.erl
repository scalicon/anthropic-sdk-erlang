%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(thinking_stream).

-moduledoc """
Print adaptive thinking and answer deltas in separate sections.

From the project root:

```text
$ export ANTHROPIC_API_KEY='your-api-key'
$ rebar3 shell
1> {ok, _} = application:ensure_all_started(anthropic).
2> c("examples/thinking_stream.erl").
3> thinking_stream:run().
```

Copy the Erlang commands into the shell:

```erlang
{ok, _} = application:ensure_all_started(anthropic).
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
""".

-export([run/0]).

-define(PROMPT,
    <<"Create a haiku about Anthropic. Think carefully about syllable counts before answering.">>
).

-doc "Print adaptive thinking and text deltas in separate sections.".
-spec run() -> ok.
run() ->
    {ok, Client} = anthropic_client:new(#{
        api_key => os:getenv("ANTHROPIC_API_KEY") % Default; this option can be omitted.
    }),
    {ok, Stream} = anthropic_client_messages:stream(Client, #{
        model => <<"claude-sonnet-5-5">>,
        max_tokens => 2048,
        thinking => #{type => <<"adaptive">>, display => <<"summarized">>},
        output_config => #{effort => <<"high">>},
        messages => [#{role => <<"user">>, content => ?PROMPT}]
    }),
    ok = print_events(Stream, not_started),
    ok = anthropic_message_stream:close(Stream),
    ok = anthropic_client:close(Client).

-doc "Print deltas and add a heading only when a new section begins.".
-spec print_events(anthropic_message_stream:stream(), not_started | thinking | text) ->
    ok | {error, term()}.
print_events(Stream, Section) ->
    case anthropic_message_stream:next(Stream) of
        {ok, #{type := thinking, thinking := Think}, Next} ->
            [io:format("Thinking:~n---------~n") || Section =:= not_started],
            io:format("~ts", [Think]),
            print_events(Next, thinking);
        {ok, #{type := text, text := Text}, Next} ->
            [io:format("~n~nText:~n-----~n") || Section =/= text],
            io:format("~ts", [Text]),
            print_events(Next, text);
        {ok, _, Next} ->
            print_events(Next, Section);
        eos ->
            io:nl();
        {error, _} = Error ->
            Error
    end.
