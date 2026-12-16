%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(client).

-moduledoc """
Share a Client context across views and return metadata from a Models request.

From the project root:

```text
$ export ANTHROPIC_API_KEY='your-api-key'
$ rebar3 shell
1> {ok, _} = application:ensure_all_started(anthropic).
2> c("examples/sdk/client.erl").
3> client:run().
```

Copy the Erlang commands into the shell:

```erlang
{ok, _} = application:ensure_all_started(anthropic).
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
""".

-export([run/0]).

-doc "Share a Client context across views and return metadata from a Models request.".
-spec run() -> anthropic_http:dispatch_result().
run() ->
    {ok, Client} = anthropic_client:new(#{
        api_key => os:getenv("ANTHROPIC_API_KEY") % Default; this option can be omitted.
    }),
    {ok, Copy} = anthropic_client:copy(Client, #{max_retries => 0}),
    {ok, View} = anthropic_client:with_options(Copy, #{timeout => #{total_ms => 10000}}),
    Result = anthropic_client:get(View, #{
        path => <<"/v1/models">>,
        query => [#{name => <<"limit">>, value => <<"1">>}],
        mode => with_metadata
    }),
    ok = anthropic_client:close(View),
    true = anthropic_client:is_closed(Client),
    true = anthropic_client:is_closed(Copy),
    Result.
