# Concurrent requests

Share a Client across processes. Open and consume each stream in the same process.

## Concurrent Client calls

A Client or any of its immutable views may be shared between Erlang processes. Each process can call the same synchronous MFA and own its own request. Starting parallel calls with `spawn_monitor/1` provides the concurrency commonly obtained with the Python async client.

Give each request a `timeout => #{total_ms => Milliseconds}` and use a separate overall deadline when joining the workers. Match results by reference and handle the monitor's DOWN independently. A lazy Body or stream remains with its request owner. Consume and close it in that process, then send the resulting value to the caller. Owner termination cancels its work. Closing any Client view closes the shared context and confirms cleanup or returns a cleanup error.

See the runnable [concurrent requests example](../../examples/README.md#sdkconcurrent_clienterl).

## Share a Client across processes

Obtain the result through a tagged message and use the monitor for failures. Close the Client when its callers have finished.

Add `src/concurrent_guide.erl` to your application. Its caller owns the Client.

```erlang
-module(concurrent_guide).
-export([run/1]).

run(Client) ->
    Parent = self(),
    Tag = make_ref(),
    {Pid, Monitor} = spawn_monitor(fun() ->
        Parent ! {Tag, anthropic_client_models:list(Client, #{limit => 2})}
    end),
    receive
        {Tag, Result} ->
            demonitor(Monitor, [flush]),
            Result;
        {'DOWN', Monitor, process, Pid, Reason} ->
            {error, {worker_exit, Reason}}
    end.
```

## Related documentation

- [Concurrent Client example](../../examples/README.md#sdkconcurrent_clienterl)
- [Erlang documentation index](../README.md)
- [Pinned API mapping](../PYTHON-ERLANG-API-MAPPING.md)
