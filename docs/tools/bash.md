# Local Bash tool

### Local Bash session

`anthropic_shell:open/1` requires a binary `workdir` and starts Bash only when called. Provide an explicit binary-to-binary `environment` map to add variables to the shell environment. The default command timeout is 295000 milliseconds and the default retained output limit is 262144 bytes. Both accept positive integers. The creating process calls `run/2` serially with `#{command => Command}` and can supply a shorter absolute monotonic `deadline`. The result contains `output`, `truncated` and `exit_code`. A timeout reports partial output and an independent cleanup result. `cleanup => confirmed` means the SDK observed the owned Bash process exit. `restart/1` creates a new Bash process from the original options. `close/1` confirms Bash exit or returns `{error, cleanup_timeout}`.

User commands read EOF from standard input by default. Use an explicit redirection to supply input. Changes to the command's standard descriptors are scoped to that command. Working directory and variables persist.

Execute only commands the application trusts. Bash uses the BEAM account's permissions. Its working directory provides no isolation. Detached descendant processes can outlive the session.

The service Bash tool describes a command or restart request. This Erlang helper is the application-side session for an already trusted command. The application decides which tool definition to publish and how to map a model tool call to the local helper. For multiple commands in one Bash session, shell state is retained until restart or close.

## Run a trusted command

Use an application-owned working directory. Run only trusted commands. This local helper does not isolate the process from the application account.

Add `src/bash_guide.erl` to your application. The local session needs no Client or network access.

```erlang
-module(bash_guide).
-export([run/1]).

run(Workdir) ->
    {ok, Shell} = anthropic_shell:open(#{workdir => Workdir}),
    First = anthropic_shell:run(Shell, #{command => <<"printf hello">>}),
    Restart = anthropic_shell:restart(Shell),
    {First, Restart, anthropic_shell:close(Shell)}.
```

## Related documentation

- [Bash tool (Claude documentation)](https://platform.claude.com/docs/en/agents-and-tools/tool-use/bash-tool)
- [Erlang documentation index](../README.md)
- [Tool overview](overview.md)
