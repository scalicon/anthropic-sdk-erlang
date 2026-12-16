%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_shell).

-moduledoc """
Owned local Bash sessions for applications that deliberately run trusted commands.
Commands share Bash state, including the working directory and environment.
The shell starts with an empty environment plus the supplied variables and
Bash's own defaults. Output combines stdout and stderr and retains the first
configured number of bytes. Timeout retires the session; restart creates a
fresh Bash process in the configured directory.

Commands run with the OS privileges of the BEAM. Cleanup confirms the exit
of the owned Bash process. Detached descendants can outlive the session.
""".

-behaviour(gen_server).

-export([open/1, run/2, restart/1, close/1]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2, terminate/2, format_status/1]).
-export_type([shell/0, options/0, command/0, result/0, failure/0, outcome/0]).

-define(CLEANUP_MS, 5000).
-define(DEFAULT_TIMEOUT_MS, 295000).
-define(DEFAULT_OUTPUT_LIMIT, 262144).

-opaque shell() :: #{server := pid()}.
-type options() :: #{
    workdir := binary(),
    environment => #{binary() => binary()},
    shell_timeout_ms => pos_integer(),
    output_limit_bytes => pos_integer()
}.
-type command() :: #{command := binary(), deadline => integer() | infinity}.
-type capture() :: #{output := binary(), truncated := boolean()}.
-type result() :: #{output := binary(), truncated := boolean(), exit_code := 0..255}.
-type failure() ::
    invalid_options
    | invalid_command
    | invalid_shell_owner
    | shell_unavailable
    | shell_closed
    | shell_busy
    | shell_exited
    | timeout
    | cleanup_timeout.
-type outcome() ::
    {ok, result()}
    | {error, failure()}
    | {error, #{reason := failure(), partial := capture(), cleanup := confirmed | unconfirmed}}.
-type from() :: gen_server:from().
-type invocation() :: #{
    from := from(),
    ref := reference(),
    timer := reference(),
    marker := binary(),
    output := [binary()],
    retained := non_neg_integer(),
    truncated := boolean(),
    tail := binary()
}.
-type state() :: #{
    owner := pid(),
    owner_monitor := reference(),
    settings := options(),
    port := port() | undefined,
    retired := boolean(),
    invocation := invocation() | undefined
}.
-type request() :: {run, command()} | restart | close.

-doc "Start an owned Bash session in an explicit working directory, returning shell_unavailable when the executable is missing.".
-spec open(options()) -> {ok, shell()} | {error, failure()}.
open(Options) ->
    case valid_options(Options) of
        true ->
            case gen_server:start(?MODULE, #{owner => self(), settings => Options}, []) of
                {ok, Server} -> {ok, #{server => Server}};
                {error, shell_unavailable} -> {error, shell_unavailable};
                {error, _} -> {error, shell_exited}
            end;
        false ->
            {error, invalid_options}
    end.

-doc "Execute one command. An optional absolute monotonic deadline in milliseconds caps the shell timeout.".
-spec run(shell(), command()) -> outcome().
run(#{server := Server}, Command) ->
    call(Server, {run, Command}).

-doc "Replace Bash with a fresh process after confirming the previous OS process exited.".
-spec restart(shell()) -> ok | {error, failure()}.
restart(#{server := Server}) ->
    call(Server, restart).

-doc "Close the session and confirm Bash exit, or return cleanup_timeout.".
-spec close(shell()) -> ok | {error, failure()}.
close(#{server := Server}) ->
    case call(Server, close) of
        {error, shell_closed} -> ok;
        Result -> Result
    end.

-doc "Wait for the session's bounded command or shutdown protocol.".
-spec call(pid(), request()) -> outcome() | ok.
call(Server, Request) ->
    try
        gen_server:call(Server, Request, infinity)
    catch
        exit:{noproc, _} -> {error, shell_closed};
        exit:{normal, _} -> {error, shell_closed};
        exit:{_, _} -> {error, shell_exited}
    end.

-doc false.
-spec init(#{owner := pid(), settings := options()}) -> {ok, state()} | {stop, failure()}.
init(#{owner := Owner, settings := Options}) ->
    process_flag(trap_exit, true),
    case start_port(Options) of
        {ok, Port} ->
            {ok, #{
                owner => Owner,
                owner_monitor => monitor(process, Owner),
                settings => Options,
                port => Port,
                retired => false,
                invocation => undefined
            }};
        {error, Reason} ->
            {stop, Reason}
    end.

-doc false.
-spec handle_call(request(), from(), state()) ->
    {reply, outcome() | ok, state()} | {noreply, state()} | {stop, normal, outcome() | ok, state()}.
handle_call(_, {Caller, _}, #{owner := Owner} = State) when Caller =/= Owner ->
    {reply, {error, invalid_shell_owner}, State};
handle_call({run, _}, _, #{retired := true} = State) ->
    {reply, {error, shell_closed}, State};
handle_call({run, _}, _, #{invocation := Current} = State) when Current =/= undefined ->
    {reply, {error, shell_busy}, State};
handle_call({run, Command}, From, State) ->
    begin_command(Command, From, State);
handle_call(restart, _, #{port := Port, settings := Options} = State) ->
    case close_port(Port) of
        confirmed ->
            case start_port(Options) of
                {ok, New} -> {reply, ok, State#{port := New, retired := false}};
                {error, _} = Error -> {reply, Error, State#{port := undefined, retired := true}}
            end;
        unconfirmed ->
            {reply, {error, cleanup_timeout}, State#{retired := true}}
    end;
handle_call(close, _, #{port := Port} = State) ->
    case close_port(Port) of
        confirmed -> {stop, normal, ok, State#{port := undefined}};
        unconfirmed -> {reply, {error, cleanup_timeout}, State#{retired := true}}
    end.

-doc false.
-spec handle_cast(term(), state()) -> {noreply, state()}.
handle_cast(_, State) ->
    {noreply, State}.

-doc false.
-spec handle_info(term(), state()) -> {noreply, state()} | {stop, normal, state()}.
handle_info({'DOWN', Monitor, process, _, _}, #{owner_monitor := Monitor} = State) ->
    {stop, normal, State};
handle_info({Port, {data, Data}}, #{port := Port, invocation := Current} = State) when
    is_map(Current)
->
    {noreply, receive_output(Data, Current, State)};
handle_info({expiry, Ref}, #{invocation := #{ref := Ref}} = State) ->
    {noreply, retire(timeout, State)};
handle_info({Port, {exit_status, _}}, #{port := Port} = State) ->
    {noreply, finish_error(shell_exited, confirmed, State#{port := undefined, retired := true})};
handle_info({'EXIT', Port, _}, #{port := Port} = State) ->
    {noreply, finish_error(shell_exited, unconfirmed, State#{retired := true})};
handle_info(_, State) ->
    {noreply, State}.

-doc false.
-spec terminate(term(), state()) -> ok.
terminate(_, #{port := Port}) ->
    _ = close_port(Port),
    ok.

-doc false.
-spec format_status(gen_server:format_status()) -> gen_server:format_status().
format_status(Status) ->
    maps:without([message, log, reason], Status#{state => redacted}).

-doc "Validate the public settings without reading the caller's process environment.".
-spec valid_options(term()) -> boolean().
valid_options(#{workdir := Directory} = Options) when is_binary(Directory) ->
    Environment = maps:get(environment, Options, #{}),
    is_map(Environment) andalso
        maps:keys(Options) -- [workdir, environment, shell_timeout_ms, output_limit_bytes] =:= [] andalso
        clean_binary(Directory) andalso filelib:is_dir(Directory) andalso
        lists:all(fun valid_variable/1, maps:to_list(Environment)) andalso
        valid_positive(maps:get(shell_timeout_ms, Options, ?DEFAULT_TIMEOUT_MS)) andalso
        valid_positive(maps:get(output_limit_bytes, Options, ?DEFAULT_OUTPUT_LIMIT));
valid_options(_) ->
    false.

-doc "Accept only positive finite sizes and durations compatible with OTP timers.".
-spec valid_positive(term()) -> boolean().
valid_positive(Value) ->
    is_integer(Value) andalso Value > 0 andalso Value =< 16#ffffffff.

-doc "Validate name and value without exposing them in errors.".
-spec valid_variable({term(), term()}) -> boolean().
valid_variable({Key, Value}) when is_binary(Key), is_binary(Value), byte_size(Key) > 0 ->
    clean_binary(Key) andalso clean_binary(Value) andalso binary:match(Key, <<"=">>) =:= nomatch;
valid_variable(_) ->
    false.

-doc "Reject NUL bytes before passing a binary to an OS argument or Bash.".
-spec clean_binary(binary()) -> boolean().
clean_binary(Value) ->
    binary:match(Value, <<0>>) =:= nomatch.

-doc "Start Bash without startup files using only the explicit environment and cwd.".
-spec start_port(options()) -> {ok, port()} | {error, failure()}.
start_port(#{workdir := Directory} = Options) ->
    case {os:find_executable("env"), os:find_executable("bash"), os:find_executable("kill")} of
        {Env, Bash, Kill} when is_list(Env), is_list(Bash), is_list(Kill) ->
            Variables = [
                <<K/binary, "=", V/binary>>
             || {K, V} <- maps:to_list(maps:get(environment, Options, #{}))
            ],
            Args = ["-i", "--" | Variables] ++ [Bash, "--noprofile", "--norc"],
            try
                open_port({spawn_executable, Env}, [
                    binary,
                    exit_status,
                    stderr_to_stdout,
                    stream,
                    {cd, Directory},
                    {args, Args}
                ])
            of
                Port -> {ok, Port}
            catch
                error:_ -> {error, shell_unavailable}
            end;
        _ ->
            {error, shell_unavailable}
    end.

-doc "Submit the command only if the absolute budget still permits an invocation.".
-spec begin_command(command(), from(), state()) -> {noreply, state()} | {reply, outcome(), state()}.
begin_command(
    #{command := Input} = Command, From, #{settings := Options, port := Port} = State
) when is_binary(Input) ->
    case
        {
            maps:keys(Command) -- [command, deadline],
            clean_binary(Input),
            maps:get(deadline, Command, infinity)
        }
    of
        {[], true, Stop} when Stop =:= infinity; is_integer(Stop) ->
            Timeout = maps:get(shell_timeout_ms, Options, ?DEFAULT_TIMEOUT_MS),
            Remaining =
                case Stop of
                    infinity -> Timeout;
                    _ -> min(Timeout, Stop - erlang:monotonic_time(millisecond))
                end,
            case Remaining > 0 of
                true -> send_command(Input, Port, From, Remaining, State);
                false -> {reply, {error, timeout}, State}
            end;
        _ ->
            {reply, {error, invalid_command}, State}
    end;
begin_command(_, _, State) ->
    {reply, {error, invalid_command}, State}.

-doc "Run in the persistent shell with scoped descriptors, then emit the exit frame on the control output.".
-spec send_command(binary(), port(), from(), pos_integer(), state()) ->
    {noreply, state()} | {reply, outcome(), state()}.
send_command(Input, Port, From, Timeout, State) ->
    Token = binary:encode_hex(crypto:strong_rand_bytes(16), lowercase),
    Marker = <<30, Token/binary, $:>>,
    Quoted = binary:replace(Input, <<"'">>, <<"'\\''">>, [global]),
    Wire = [
        <<"{ eval '">>,
        Quoted,
        <<
            "'; } 3>&1 4>&2 </dev/null 1>&3 2>&4 3>&- 4>&-\n"
            "builtin printf '\\036%s:%03d\\037' '"
        >>,
        Token,
        <<"' \"$?\"\n">>
    ],
    try erlang:port_command(Port, Wire, [nosuspend]) of
        true ->
            Ref = make_ref(),
            Timer = erlang:send_after(Timeout, self(), {expiry, Ref}),
            Current = #{
                from => From,
                ref => Ref,
                timer => Timer,
                marker => Marker,
                output => [],
                retained => 0,
                truncated => false,
                tail => <<>>
            },
            {noreply, State#{invocation := Current}};
        false ->
            {reply, {error, shell_busy}, State}
    catch
        error:badarg -> {reply, {error, shell_exited}, State}
    end.

-doc "Separate the completion frame from output and retain only a bounded prefix and framing tail.".
-spec receive_output(binary(), invocation(), state()) -> state().
receive_output(Data, #{tail := Tail, marker := Marker} = Current, State) ->
    Bytes = <<Tail/binary, Data/binary>>,
    case binary:match(Bytes, Marker) of
        {Start, Length} ->
            HeaderSize = Start + Length,
            case Bytes of
                <<Before:Start/binary, _:Length/binary, Code:3/binary, 31, _/binary>> ->
                    finish(Code, Before, Current, State);
                <<Before:Start/binary, _/binary>> when byte_size(Bytes) < HeaderSize + 4 ->
                    Updated = retain(Before, Current, State),
                    State#{
                        invocation := Updated#{
                            tail := binary:copy(binary:part(Bytes, Start, byte_size(Bytes) - Start))
                        }
                    };
                _ ->
                    retire(shell_exited, State)
            end;
        nomatch ->
            Size = max(0, byte_size(Bytes) - byte_size(Marker) + 1),
            <<Before:Size/binary, Pending/binary>> = Bytes,
            Updated = retain(Before, Current, State),
            State#{invocation := Updated#{tail := binary:copy(Pending)}}
    end.

-doc "Return the command result only after observing its complete exit-code frame.".
-spec finish(binary(), binary(), invocation(), state()) -> state().
finish(Code, Before, #{timer := Timer, from := From} = Current, State) ->
    case parse_code(Code) of
        {ok, ExitCode} ->
            _ = erlang:cancel_timer(Timer),
            Capture = captured(retain(Before, Current, State)),
            gen_server:reply(From, {ok, Capture#{exit_code => ExitCode}}),
            State#{invocation := undefined};
        error ->
            retire(shell_exited, State)
    end.

-doc "Convert a three-digit status frame without accepting malformed or out-of-range values.".
-spec parse_code(binary()) -> {ok, 0..255} | error.
parse_code(<<A, B, C>>) when A >= $0, A =< $9, B >= $0, B =< $9, C >= $0, C =< $9 ->
    Value = (A - $0) * 100 + (B - $0) * 10 + C - $0,
    case Value =< 255 of
        true -> {ok, Value};
        false -> error
    end;
parse_code(_) ->
    error.

-doc "Keep the first configured number of output bytes and count discarded bytes implicitly.".
-spec retain(binary(), invocation(), state()) -> invocation().
retain(Data, #{retained := Used, output := Parts, truncated := Truncated} = Current, #{
    settings := Settings
}) ->
    Limit = maps:get(output_limit_bytes, Settings, ?DEFAULT_OUTPUT_LIMIT),
    Count = min(byte_size(Data), Limit - Used),
    Updated = Current#{
        retained := Used + Count, truncated := Truncated orelse Count < byte_size(Data)
    },
    case Count of
        0 -> Updated;
        _ -> Updated#{output := [binary:copy(binary:part(Data, 0, Count)) | Parts]}
    end.

-doc "Render the retained output at completion.".
-spec captured(invocation()) -> capture().
captured(#{output := Parts, truncated := Truncated}) ->
    #{output => iolist_to_binary(lists:reverse(Parts)), truncated => Truncated}.

-doc "Preserve the failure reason, partial output and independent Bash cleanup outcome.".
-spec finish_error(failure(), confirmed | unconfirmed, state()) -> state().
finish_error(_, _, #{invocation := undefined} = State) ->
    State;
finish_error(
    Reason,
    Cleanup,
    #{invocation := #{timer := Timer, from := From, tail := Tail} = Current} = State
) ->
    _ = erlang:cancel_timer(Timer),
    Partial = captured(retain(Tail, Current, State)),
    gen_server:reply(From, {error, #{reason => Reason, partial => Partial, cleanup => Cleanup}}),
    State#{invocation := undefined}.

-doc "Stop accepting commands after a failure and retain any port whose termination is unconfirmed.".
-spec retire(failure(), state()) -> state().
retire(Reason, #{port := Port} = State) ->
    Cleanup = close_port(Port),
    finish_error(Reason, Cleanup, State#{port := retired_port(Cleanup, Port), retired := true}).

-doc "Keep an unresolved port reference available for a later explicit close attempt.".
-spec retired_port(confirmed | unconfirmed, port() | undefined) -> port() | undefined.
retired_port(confirmed, _) -> undefined;
retired_port(unconfirmed, Port) -> Port.

-doc "Terminate the owned Bash process and confirm its OS exit through the port's exit status.".
-spec close_port(port() | undefined) -> confirmed | unconfirmed.
close_port(undefined) ->
    confirmed;
close_port(Port) ->
    receive
        {Port, {exit_status, _}} -> confirmed
    after 0 ->
        stop_os_process(Port)
    end.

-doc "Signal only the PID owned by the live shell port and keep the port open for exit confirmation.".
-spec stop_os_process(port()) -> confirmed | unconfirmed.
stop_os_process(Port) ->
    case {erlang:port_info(Port, os_pid), os:find_executable("kill")} of
        {{os_pid, Pid}, Kill} when is_list(Kill) ->
            try
                open_port({spawn_executable, Kill}, [
                    exit_status, stderr_to_stdout, {args, ["-KILL", integer_to_list(Pid)]}
                ])
            of
                _Signal ->
                    %% The signal command's own exit status does not confirm Bash exit.
                    receive
                        {Port, {exit_status, _}} -> confirmed
                    after ?CLEANUP_MS ->
                        unconfirmed
                    end
            catch
                error:badarg -> unconfirmed
            end;
        _ ->
            unconfirmed
    end.
