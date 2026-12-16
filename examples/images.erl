%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(images).

-moduledoc """
Send a greeting with a PNG file and print the complete Message.

Use a readable PNG file. The repository includes a small sample image.

From the project root:

```text
$ export ANTHROPIC_API_KEY='your-api-key'
$ rebar3 shell
1> {ok, _} = application:ensure_all_started(anthropic).
2> c("examples/images.erl").
3> images:run(<<"examples/data/logo.png">>).
```

Copy the Erlang commands into the shell:

```erlang
{ok, _} = application:ensure_all_started(anthropic).
c("examples/images.erl").
images:run(<<"examples/data/logo.png">>).
```

Output from one run

```erlang
{"container":null,"content":[{"text":"Hello! The image you sent is a small 2×2 checkerboard pattern. It has two colors:\\n\\n- **Burnt orange / terracotta** in the top-left and bottom-right squares\\n- **Pale peach / cream** in the top-right and bottom-left squares\\n\\nIs there something specific you'd like to do with it? I could describe it in more detail, suggest ways to use it in a design, or help with something else entirely.","type":"text"}],"diagnostics":null,"id":"msg_011Ci6BnqR3H2iDXtJaRknW2","model":"claude-sonnet-5-5","role":"assistant","stop_details":null,"stop_reason":"end_turn","stop_sequence":null,"type":"message","usage":{"cache_creation":{"ephemeral_1h_input_tokens":0,"ephemeral_5m_input_tokens":0},"cache_creation_input_tokens":0,"cache_read_input_tokens":0,"inference_geo":"global","input_tokens":24,"output_tokens":134,"output_tokens_details":{"thinking_tokens":0},"service_tier":"standard","speed":"standard"}}
ok
```
""".

-export([run/1]).

-doc "Send a greeting and a PNG from Path, then print the full JSON Message.".
-spec run(file:filename_all()) -> ok.
run(Path) ->
    {ok, Client} = anthropic_client:new(#{
        api_key => os:getenv("ANTHROPIC_API_KEY") % Default; this option can be omitted.
    }),
    % The SDK reads and encodes this explicit local image source.
    Content = [
        #{type => <<"text">>, text => <<"Hello!">>},
        #{
            type => <<"image">>,
            source => #{
                type => <<"base64">>, media_type => <<"image/png">>, data => #{file => Path}
            }
        }
    ],
    {ok, Message} = anthropic_client_messages:create(Client, #{
        model => <<"claude-sonnet-5-5">>,
        max_tokens => 192,
        messages => [#{role => <<"user">>, content => Content}]
    }),
    io:format("~ts~n", [json:encode(Message)]),
    ok = anthropic_client:close(Client).
