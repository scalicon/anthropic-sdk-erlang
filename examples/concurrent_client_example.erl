%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(concurrent_client_example).

-moduledoc "Use a shared Client from two monitored processes against a local HTTP fixture.".

-export([run/1]).

-type outcome() ::
    {ok, anthropic_http:dispatch_result()} | {error, deadline | {worker_down, term()}}.
-type worker() :: #{pid := pid(), monitor := reference(), tag := reference()}.

-doc "Fetch two fixture paths concurrently, join the workers, then close the shared Client.".
-spec run(string()) -> #{first := outcome(), second := outcome()}.
run(Base) ->
    #{host := Host} = uri_string:parse(Base),
    true = lists:member(Host, ["localhost", "127.0.0.1", "::1"]),
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, Client} = anthropic_client:new(#{base_url => Base, api_key => "fixture", max_retries => 0}),
    Deadline = erlang:monotonic_time(millisecond) + 3000,
    First = start(Client, <<"/work/first">>),
    Second = start(Client, <<"/work/second">>),
    try
        #{first => await(First, Deadline), second => await(Second, Deadline)}
    after
        try
            stop(First)
        after
            try
                stop(Second)
            after
                ok = anthropic_client:close(Client)
            end
        end
    end.

-doc "Start an owner that publishes its tagged result before exiting.".
-spec start(anthropic_client:client(), binary()) -> worker().
start(Client, Path) ->
    Parent = self(),
    Tag = make_ref(),
    {Pid, Monitor} = spawn_monitor(fun() ->
        Result = anthropic_client:get(Client, #{path => Path, timeout => #{total_ms => 2000}}),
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
