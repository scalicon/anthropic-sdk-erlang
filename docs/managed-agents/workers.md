# Environment workers

Poll and acknowledge work from an authorized environment. Workers coordinate Session execution and release scoped resources.

### Environment work cursor

`anthropic_client_beta_environments_work:poller/2,3` requires `#{environment_id => Id, environment_key => Key}`. It returns an owned cursor that borrows the Client and scopes requests to the supplied Bearer credential. The optional `worker_id` is generated once if omitted or empty. The `block_ms` option defaults to 999, accepts 1–999 milliseconds, and uses `null` to omit the wire query field. `reclaim_older_than_ms` optionally forwards a positive duration.

`anthropic_environment_poller:next/1` acknowledges a work item before yielding `{ok, Item}`. With `drain => true`, the first empty poll yields `eof`. `auto_stop` defaults to `true`. The cursor then releases its previous item before the next poll or when closed. Use `auto_stop => false` to hand item ownership to an application process after delivery. A cursor that loses its owner during acknowledgment attempts to stop the item before exiting. Close the cursor with `anthropic_environment_poller:close/1` and separately close the borrowed Client when its other views are finished.

The cursor emits OTP Logger reports for an empty queue, periodic idle, successful claims and retry backoff. The reports contain event, attempt and timing fields where applicable. They omit credentials, server IDs and response content. Configure the Logger domain `[anthropic, environment, poller]` for these reports.

## Workers and work leases

`anthropic_client_beta_environments_work:worker/2,3` creates a worker with an explicit tool list or an application-owned `workdir` for local file tools. With a work directory, the worker installs available Session Skills and can call a `tools` factory after retrieving the Session. The factory receives `client`, `session`, `workdir`, `skill_directories` and `memory_roots`. The SDK releases owned installations within the lease cleanup budget and leaves the caller's workspace and Client open. `anthropic_environment_worker:run/1` consumes environment work, while `handle_item/2` claims one supplied item before running its Session. If a work secret carries a session token, the worker uses that token for item-scoped requests. The initial heartbeat checks ownership before any tools run. An expired heartbeat cannot start a Session. A completed Session cannot stop work after its last observed lease expires. Close the worker and the borrowed Client through their respective APIs.

With a `workdir`, attached memories require a scoped Sessions token in the work item. The SDK confines service mount paths to that workspace, refuses existing mount directories and installs UTF-8 records. `memory_sync_interval` defaults to 15000 milliseconds and accepts integers from 5000 through 4294967295. Set it to `null` to skip attached memories. Built-in workspace tools enforce each mount's read-only access. Application tool factories receive the access mode as `#{path => Path, read_only => Boolean}` and enforce it for their own tools.

After a yielded tool call, a due reconciliation checks local and remote digests. Conditional updates use the observed remote digest. A remote conflicting edit wins unless the observed digest confirms an earlier unacknowledged local write. Each synchronization pass has a 30000-millisecond total budget. When the Session reports idle without a locally active tool, the worker flushes changed files while the runner is still open. The flush never deletes. Built-in `write` and `edit` for an attached read-write store wait for service acceptance before replacing local bytes. Edits also check their original local bytes. `memory_conflict` reports a changed remote version, `memory_not_confirmed` reports an unconfirmed write, and `memory_saved_locally_unconfirmed` means the service accepted the write but the SDK could not confirm local publication. The mount serializes these tool writes with reconciliation. Tools outside the mount still publish locally. `memory_sync_deletions` defaults to `enabled`, also accepts `log_only` and `disabled`, and checks the mount marker before deleting a remote record. A regular pass waits at least 30000 milliseconds after first observing the file's absence. A clean final pass can confirm deletion immediately, while the write flush never deletes. The worker reports final synchronization or flush errors separately from the Session outcome.

Closing a worker with an active operation returns `{ok, pending}` while it cancels the operation. The blocked operation reports the outcome. If a heartbeat is interrupted before its result is known, the operation reports cancellation with `cleanup => {error, lease_unconfirmed}`. The SDK does not send an unchecked stop for that lease.

## Run a worker

Pass credentials for an existing environment and an application-owned workspace. Use handle_one with an existing work item when your application supplies work rather than polling through the worker.

Add `src/environment_guide.erl` to your application. Its caller owns the Client.

```erlang
-module(environment_guide).
-export([run/4, handle_one/5]).

run(Client, EnvironmentId, EnvironmentKey, Workdir) ->
    {ok, Worker} = anthropic_client_beta_environments_work:worker(Client, #{
        environment_id => EnvironmentId, environment_key => EnvironmentKey,
        workdir => Workdir
    }),
    Work = anthropic_environment_worker:run(Worker),
    {Work, anthropic_environment_worker:close(Worker)}.

handle_one(Client, EnvironmentId, EnvironmentKey, Tools, Item) ->
    {ok, Worker} = anthropic_client_beta_environments_work:worker(Client, #{
        environment_id => EnvironmentId, environment_key => EnvironmentKey, tools => Tools
    }),
    Work = anthropic_environment_worker:handle_item(Worker, Item),
    {Work, anthropic_environment_worker:close(Worker)}.
```

## Related documentation

- [Claude Managed Agents overview](https://platform.claude.com/docs/en/managed-agents/overview)
- [Erlang documentation index](../README.md)
- [Beta managed resources](../reference/resources.md#beta-managed-resources)
