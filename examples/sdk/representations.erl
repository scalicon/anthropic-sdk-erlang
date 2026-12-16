%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(representations).

-moduledoc """
Read Models as a raw Response, a lazy Body and an immutable Page.

From the project root:

```text
$ export ANTHROPIC_API_KEY='your-api-key'
$ rebar3 shell
1> {ok, _} = application:ensure_all_started(anthropic).
2> c("examples/sdk/representations.erl").
3> representations:run().
```

Copy the Erlang commands into the shell:

```erlang
{ok, _} = application:ensure_all_started(anthropic).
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
First bytes: <<"{\\"data\\":[{\\"type\\":\\"model\\",\\"id\\":\\"c">>
Items: [#{<<"capabilities">> =>
% ...
Next: {ok,#{info =>
% ...
                  <<"first_id">> => <<"claude-haiku-5-5">>,
                  <<"has_more">> => true,
                  <<"last_id">> => <<"claude-haiku-5-5">>}}}
ok
```
""".

-export([run/0]).

-doc "Read Models as a raw Response, a lazy Body and an immutable Page.".
-spec run() -> ok.
run() ->
    {ok, Client} = anthropic_client:new(#{
        api_key => os:getenv("ANTHROPIC_API_KEY") % Default; this option can be omitted.
    }),
    {ok, Raw} = anthropic_client_models:list(Client, #{limit => 1}, #{mode => raw}),
    #{status := 200} = anthropic_response:metadata(Raw),
    {ok, Models, _Updated} = anthropic_response:parse(Raw, json),
    {ok, Body} = anthropic_client_models:list(Client, #{limit => 1}, #{mode => lazy}),
    {ok, FirstBytes, NextBody} = anthropic_body:read(Body, 32),
    ok = anthropic_body:close(NextBody),
    {ok, Page} = anthropic_client_models:list(Client, #{limit => 1}, #{mode => page}),
    NextPage =
        case anthropic_page:has_next_page(Page) of
            true -> anthropic_page:next(Page);
            false -> eos
        end,
    io:format(
        "JSON: ~p~nFirst bytes: ~p~nItems: ~p~nNext: ~p~n",
        [Models, FirstBytes, anthropic_page:items(Page), NextPage]
    ),
    ok = anthropic_client:close(Client).
