%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_shell_SUITE).

-moduledoc "Exercise the owned Bash process using only local fixture commands.".

-export([
    all/0,
    persistent_state/1,
    bounded_output/1,
    timeout_retires_port/1,
    scoped_descriptors/1,
    owner_death/1
]).

-doc "List the shell contract tests.".
-spec all() ->
    [
        persistent_state | bounded_output | timeout_retires_port | scoped_descriptors | owner_death,
        ...
    ].
all() ->
    [persistent_state, bounded_output, timeout_retires_port, scoped_descriptors, owner_death].

-doc "User reads see EOF and even exec redirections leave the next command's transport usable.".
-spec scoped_descriptors(proplists:proplist()) -> ok.
scoped_descriptors(Config) ->
    {ok, Shell} = anthropic_shell:open(#{workdir => directory(Config)}),
    try
        {ok, #{output := <<"<>">>, exit_code := 0}} =
            run(Shell, <<"read line; printf '<%s>' \"$line\"">>),
        {ok, #{output := <<>>, exit_code := 1}} =
            run(
                Shell,
                <<"exec >/dev/null 2>&1; MARKER=persist; printf hidden; printf err >&2; false">>
            ),
        {ok, #{output := <<"persist:stderr">>, exit_code := 0}} =
            run(Shell, <<"printf '%s:' \"$MARKER\"; printf stderr >&2">>),
        ok
    after
        ok = anthropic_shell:close(Shell)
    end.

-doc "Working directory and shell variables persist across calls and reset on restart.".
-spec persistent_state(proplists:proplist()) -> ok.
persistent_state(Config) ->
    Directory = directory(Config),
    {ok, Shell} = anthropic_shell:open(#{
        workdir => Directory, environment => #{<<"MARKER">> => <<"fixture">>}
    }),
    try
        {ok, #{output := Directory, exit_code := 0}} = run(Shell, <<"printf '%s' \"$PWD\"">>),
        {ok, #{output := <<>>, exit_code := 0}} = run(Shell, <<"MARKER=changed; cd ..">>),
        {ok, #{output := <<"changed">>, exit_code := 1}} = run(
            Shell, <<"printf '%s' \"$MARKER\"; false">>
        ),
        ok = anthropic_shell:restart(Shell),
        {ok, #{output := <<"fixture">>, exit_code := 0}} = run(
            Shell, <<"printf '%s' \"$MARKER\"">>
        ),
        ok
    after
        ok = anthropic_shell:close(Shell)
    end,
    ok = anthropic_shell:close(Shell).

-doc "Output keeps a bounded prefix across stdout and stderr and serves subsequent commands.".
-spec bounded_output(proplists:proplist()) -> ok.
bounded_output(Config) ->
    {ok, Shell} = anthropic_shell:open(#{workdir => directory(Config), output_limit_bytes => 5}),
    try
        {ok, #{output := <<"abcde">>, truncated := true}} = run(
            Shell, <<"printf abc; printf def >&2">>
        ),
        {ok, #{output := <<"ok">>, truncated := false}} = run(Shell, <<"printf ok">>),
        ok
    after
        ok = anthropic_shell:close(Shell)
    end.

-doc "A running command times out, its OS process exits, and the session requires explicit restart.".
-spec timeout_retires_port(proplists:proplist()) -> ok.
timeout_retires_port(Config) ->
    lists:foreach(fun(_) -> timeout_cycle(Config) end, lists:seq(1, 3)).

-doc "Confirm that every timeout and explicit close in the repeated lifecycle releases its Bash PID.".
-spec timeout_cycle(proplists:proplist()) -> ok.
timeout_cycle(Config) ->
    {ok, Shell} = anthropic_shell:open(#{workdir => directory(Config)}),
    try
        {ok, #{output := OsPid, exit_code := 0}} =
            run(Shell, <<"printf '%s' \"$BASHPID\"">>),
        true = shell_pid_alive(OsPid),
        Now = erlang:monotonic_time(millisecond),
        {error, timeout} = anthropic_shell:run(Shell, #{command => <<"false">>, deadline => Now}),
        {error, #{reason := timeout, partial := #{output := _}, cleanup := confirmed}} =
            anthropic_shell:run(Shell, #{
                command => <<"while :; do :; done">>, deadline => Now + 250
            }),
        false = shell_pid_alive(OsPid),
        {error, shell_closed} = run(Shell, <<"false">>),
        ok = anthropic_shell:restart(Shell),
        {ok, #{output := <<"ready">>, exit_code := 0}} = run(Shell, <<"printf ready">>),
        {ok, #{output := RestartedPid, exit_code := 0}} =
            run(Shell, <<"printf '%s' \"$BASHPID\"">>),
        true = shell_pid_alive(RestartedPid),
        ok = anthropic_shell:close(Shell),
        false = shell_pid_alive(RestartedPid),
        ok
    after
        ok = anthropic_shell:close(Shell)
    end.

-doc "Once Bash is executing a builtin loop, killing its Erlang owner must also release the Bash PID.".
-spec owner_death(proplists:proplist()) -> ok.
owner_death(Config) ->
    Directory = directory(Config),
    Marker = filename:join(Directory, <<"owned-bash.pid">>),
    {Owner, Ref} = spawn_monitor(fun() ->
        {ok, Shell} = anthropic_shell:open(#{
            workdir => Directory, environment => #{<<"PID_MARKER">> => Marker}
        }),
        _ = run(Shell, <<"printf '%s\n' \"$BASHPID\" > \"$PID_MARKER\"; while :; do :; done">>)
    end),
    try
        Deadline = erlang:monotonic_time(millisecond) + 5000,
        OsPid = await_pid(Marker, Deadline),
        true = shell_pid_alive(OsPid),
        true = exit(Owner, kill),
        receive
            {'DOWN', Ref, process, Owner, killed} -> ok
        after 5000 ->
            ct:fail(owner_exit_timeout)
        end,
        await_bash_exit(OsPid, erlang:monotonic_time(millisecond) + 5000)
    after
        exit(Owner, kill),
        demonitor(Ref, [flush])
    end.

-doc "Wait for a complete PID marker emitted by the running command.".
-spec await_pid(binary(), integer()) -> binary().
await_pid(Marker, Deadline) ->
    case file:read_file(Marker) of
        {ok, Data} ->
            case binary:split(Data, <<"\n">>) of
                [Pid, <<>>] when byte_size(Pid) > 0 -> Pid;
                _ -> retry(fun() -> await_pid(Marker, Deadline) end, Deadline)
            end;
        {error, enoent} ->
            retry(fun() -> await_pid(Marker, Deadline) end, Deadline)
    end.

-doc "Wait for monitored owner cleanup to remove the OS process.".
-spec await_bash_exit(binary(), integer()) -> ok.
await_bash_exit(Pid, Deadline) ->
    case shell_pid_alive(Pid) of
        false -> ok;
        true -> retry(fun() -> await_bash_exit(Pid, Deadline) end, Deadline)
    end.

-doc "Poll a local test condition up to a monotonic deadline.".
-spec retry(fun(() -> ok | binary()), integer()) -> ok | binary().
retry(Probe, Deadline) ->
    case erlang:monotonic_time(millisecond) < Deadline of
        true ->
            timer:sleep(10),
            Probe();
        false ->
            ct:fail(shell_lifecycle_timeout)
    end.

-doc "Check OS process existence using a validated numeric PID and kill's exit status.".
-spec shell_pid_alive(binary()) -> boolean().
shell_pid_alive(OsPid) ->
    Positive = binary_to_integer(OsPid),
    true = Positive > 0,
    Port = open_port({spawn_executable, os:find_executable("kill")}, [
        exit_status, stderr_to_stdout, {args, ["-0", integer_to_list(Positive)]}
    ]),
    receive
        {Port, {exit_status, Status}} -> Status =:= 0
    after 1000 ->
        ct:fail(shell_pid_probe_timeout)
    end.

-doc "Get the Common Test private directory without a trailing slash.".
-spec directory(proplists:proplist()) -> binary().
directory(Config) ->
    unicode:characters_to_binary(string:trim(proplists:get_value(priv_dir, Config), trailing, "/")).

-doc "Run fixture command text with the session's default budget.".
-spec run(anthropic_shell:shell(), <<_:40, _:_*8>>) -> anthropic_shell:outcome().
run(Shell, Text) ->
    anthropic_shell:run(Shell, #{command => Text}).
