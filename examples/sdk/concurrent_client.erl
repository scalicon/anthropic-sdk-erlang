%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(concurrent_client).

-moduledoc """
List models concurrently with two monitored workers and one shared Client.

From the project root:

```text
$ export ANTHROPIC_API_KEY='your-api-key'
$ rebar3 shell
1> {ok, _} = application:ensure_all_started(anthropic).
2> c("examples/sdk/concurrent_client.erl").
3> concurrent_client:run().
```

Copy the Erlang commands into the shell:

```erlang
{ok, _} = application:ensure_all_started(anthropic).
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
""".

-export([run/0]).

-doc "List models concurrently with two monitored workers and one shared Client.".
-spec run() -> #{first := outcome(), second := outcome()}.
run() ->
    {ok, Client} = anthropic_client:new(#{
        api_key => os:getenv("ANTHROPIC_API_KEY") % Default; this option can be omitted.
    }),
    Deadline = erlang:monotonic_time(millisecond) + 15000,
    First = start(Client, 1),
    Second = start(Client, 2),
    Result = #{first => await(First, Deadline), second => await(Second, Deadline)},
    ok = stop(First),
    ok = stop(Second),
    ok = anthropic_client:close(Client),
    Result.

-type outcome() ::
    {ok, anthropic_http:dispatch_result()} | {error, deadline | {worker_down, term()}}.
-type worker() :: #{pid := pid(), monitor := reference(), tag := reference()}.

-doc "Start an owner that publishes its tagged result before exiting.".
-spec start(anthropic_client:client(), pos_integer()) -> worker().
start(Client, Limit) ->
    Parent = self(),
    Tag = make_ref(),
    {Pid, Monitor} = spawn_monitor(fun() ->
        Result = anthropic_client_models:list(Client, #{limit => Limit}, #{
            timeout => #{total_ms => 10000}
        }),
        Parent ! {Tag, Result}
    end),
    #{pid => Pid, monitor => Monitor, tag => Tag}.

-doc "Match result and DOWN separately under one overall deadline.".
-spec await(worker(), integer()) -> outcome().
await(#{pid := Pid, monitor := Monitor, tag := Tag}, Deadline) ->
    receive
        {Tag, Result} ->
            receive
                {'DOWN', Monitor, process, Pid, normal} -> {ok, Result};
                {'DOWN', Monitor, process, Pid, Reason} -> {error, {worker_down, Reason}}
            after remaining(Deadline) -> {error, deadline}
            end;
        {'DOWN', Monitor, process, Pid, Reason} ->
            {error, {worker_down, Reason}}
    after remaining(Deadline) ->
        {error, deadline}
    end.

-doc "Stop any remaining owner and discard a late result after termination is confirmed.".
-spec stop(worker()) -> ok.
stop(#{pid := Pid, monitor := Monitor, tag := Tag}) ->
    Cleanup = monitor(process, Pid),
    exit(Pid, kill),
    receive
        {'DOWN', Cleanup, process, Pid, _} -> ok
    after 5000 -> error(worker_cleanup_timeout)
    end,
    _ = demonitor(Monitor, [flush]),
    receive
        {Tag, _} -> ok
    after 0 -> ok
    end.

-doc "Compute remaining time against the common monotonic deadline.".
-spec remaining(integer()) -> non_neg_integer().
remaining(Deadline) ->
    max(0, Deadline - erlang:monotonic_time(millisecond)).
