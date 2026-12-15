%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT

-module(anthropic_tool_runner).

-moduledoc """
Process-owned beta Messages tool turns. Constructing a runner is local.
Each next call advances one buffered turn. Tool results are computed once per
turn and appended in observed block order. The Client context is borrowed.
""".

-behaviour(gen_server).

-export([new/3, next/1, until_done/1, append_messages/2, generate_tool_call_response/1, close/1]).
-export([add_tools/2, remove_tools/2, set_messages_params/2]).
-export([defer_tool_call/2, deferred_tool_calls/1]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2, terminate/2, format_status/1]).
-export_type([runner/0, runner_options/0, runner_params/0, runner_error/0]).

-opaque runner() :: #{pid := pid(), streaming := boolean(), eager := boolean()}.
-type message() :: anthropic_client_messages:message_param().
-type parsed() :: anthropic_structured_output:parsed_message().
-type runner_options() :: #{
    stream => boolean(),
    run_tools_eagerly => boolean(),
    max_iterations => non_neg_integer() | infinity,
    output_format => anthropic_structured_output:format(),
    request => anthropic_resource_request:messages_stream_options()
}.
-type runner_params() :: #{
    model := binary(),
    max_tokens := non_neg_integer(),
    messages := [message()],
    tools := [anthropic_tool:candidate()],
    thread => false | omit
}.
-type operation_error() ::
    invalid_runner_options
    | invalid_runner_params
    | invalid_runner_owner
    | immutable_thread_definition
    | busy
    | empty_runner
    | invalid_tool
    | invalid_stream_owner
    | cleanup_timeout
    | {duplicate_tool, binary()}
    | {request_failed, term()}
    | #{reason := cancelled | deadline, cleanup := confirmed | unconfirmed}.
-type runner_error() :: closed | operation_error().
-type error_result() :: {error, runner_error()}.
-type next_result() :: {ok, parsed() | anthropic_message_stream:stream()} | eof | error_result().
-type stream_turn() :: #{
    stream := anthropic_message_stream:stream(),
    finish := fun((anthropic_message_stream:stream()) -> completion())
}.
-type open_stream() :: fun(() -> {ok, stream_turn()} | error_result()).
-type active_stream() :: #{
    turn := stream_turn(), pending_count := non_neg_integer(), change_count := non_neg_integer()
}.
-type tool_input() :: #{role := binary(), content := [anthropic_tool:block(), ...]}.
-type tool_result() :: {ok, tool_input()} | none | error_result().
-type message_context() :: #{
    client := anthropic_client:client(),
    params := anthropic_client_beta_messages:create_params(),
    thread := anthropic_message_thread:thread() | off,
    request := anthropic_resource_request:messages_stream_options(),
    registry := anthropic_tool:registry(),
    limit := non_neg_integer() | infinity,
    iterations := non_neg_integer(),
    pending := [message()],
    last := parsed() | undefined,
    cached := tool_result() | undefined,
    manually_appended := boolean(),
    changes := [#{atom() => json:encode_value()}],
    streaming := boolean(),
    eager_results := #{binary() => anthropic_tool:block()}
}.
-type update() :: #{
    thread := anthropic_message_thread:thread() | off,
    params := anthropic_client_beta_messages:create_params(),
    changes => [#{atom() => json:encode_value()}]
}.
-type request() ::
    next
    | last
    | generate
    | {append, [message()]}
    | {set_params, anthropic_client_beta_messages:create_params()}
    | {add_tools, [anthropic_tool:candidate()]}
    | {remove_tools, [binary()]}
    | stream_cursor
    | {stream_opened, stream_turn()}
    | {stream_finished, completion()}
    | {eager, anthropic_tool:call()}
    | {defer, binary()}
    | deferred
    | close.
-type response() ::
    next_result()
    | tool_result()
    | ok
    | {ok, pending | stream_turn() | [anthropic_tool:call()]}
    | {open, open_stream()}.
-type completion() ::
    {turn, parsed(), update()}
    | {tool, tool_result()}
    | {open, open_stream()}
    | {eager, binary(), {ok, anthropic_tool:block()} | error_result()}
    | eof
    | error_result().
-type active() :: #{
    pid := pid(), monitor := reference(), ref := reference(), reply := gen_server:from()
}.
-type state() :: #{
    owner := pid(),
    monitor := reference(),
    data := message_context(),
    active := active() | undefined,
    stream_turn := active_stream() | undefined,
    deferred := #{binary() => true},
    held := [anthropic_tool:call()],
    closed := boolean(),
    terminal := boolean()
}.

-doc "Validate tool names and create a local buffered runner with optional server-side thread history.".
-spec new(anthropic_client:client(), runner_params(), runner_options()) ->
    {ok, runner()} | error_result().
new(
    Client, #{model := _, max_tokens := _, messages := Messages, tools := Tools} = Params, Options
) when
    is_list(Messages), is_list(Tools), is_map(Options)
->
    case {valid_options(Options), anthropic_tool:registry(Tools), maps:get(thread, Params, omit)} of
        {true, {ok, Registry}, Thread} when Thread =:= false; Thread =:= omit ->
            Wire = (maps:remove(thread, Params))#{
                tools := [anthropic_tool:wire(Tool) || Tool <- Tools]
            },
            start_runner(Client, Wire, Registry, Options, Thread);
        {_, {error, _} = Error, _} ->
            Error;
        _ ->
            {error, invalid_runner_options}
    end;
new(_, _, _) ->
    {error, invalid_runner_params}.

-doc "Advance one turn, returning a parsed Message or a live stream, according to the runner mode.".
-spec next(runner()) -> next_result().
next(#{pid := Pid, streaming := true, eager := Eager}) ->
    case finish_stream(Pid) of
        ok -> open_next(Pid, Eager);
        {error, _} = Error -> Error
    end;
next(#{pid := Pid}) ->
    call(Pid, next).

-doc "Consume remaining turns and return the last observed parsed Message.".
-spec until_done(runner()) -> {ok, parsed()} | error_result().
until_done(Runner) ->
    until_done(Runner, undefined).

-doc "Stage caller messages for the next turn. Explicit input supersedes automatic result publication.".
-spec append_messages(runner(), [message()]) -> ok | error_result().
append_messages(#{pid := Pid}, Messages) ->
    call(Pid, {append, Messages}).

-doc "Replace the next turn's API parameters and invalidate unpublished tool results. Existing threaded system and tool definitions must be preserved.".
-spec set_messages_params(runner(), anthropic_client_beta_messages:create_params()) ->
    ok | error_result().
set_messages_params(#{pid := Pid}, Params) ->
    call(Pid, {set_params, Params}).

-doc "Stage wire additions for the next unpaused turn and update local tool dispatch immediately.".
-spec add_tools(runner(), [anthropic_tool:candidate()]) -> ok | error_result().
add_tools(#{pid := Pid}, Tools) ->
    call(Pid, {add_tools, Tools}).

-doc "Stage wire removals by name without rewriting initial tool definitions or previously executed calls.".
-spec remove_tools(runner(), [binary()]) -> ok | error_result().
remove_tools(#{pid := Pid}, Names) ->
    call(Pid, {remove_tools, Names}).

-doc "Hold an eager tool call so it executes only when a tool result is requested.".
-spec defer_tool_call(runner(), binary()) -> ok | error_result().
defer_tool_call(#{pid := Pid, eager := true}, Id) when is_binary(Id) ->
    call(Pid, {defer, Id});
defer_tool_call(_, _) ->
    {error, invalid_runner_options}.

-doc "Return the completed tool calls held during the current streaming turn in observed order.".
-spec deferred_tool_calls(runner()) -> {ok, [anthropic_tool:call()]} | error_result().
deferred_tool_calls(#{pid := Pid, eager := true}) ->
    call(Pid, deferred);
deferred_tool_calls(_) ->
    {error, invalid_runner_options}.

-doc "Compute and cache results for client tool_use blocks from the most recent reply.".
-spec generate_tool_call_response(runner()) -> tool_result().
generate_tool_call_response(#{pid := Pid}) ->
    case finish_stream(Pid) of
        ok -> call(Pid, generate);
        {error, _} = Error -> Error
    end.

-doc "Close the local cursor. Pending means an active operation accepted cancellation and is draining.".
-spec close(runner()) -> ok | {ok, pending} | error_result().
close(#{pid := Pid}) ->
    Cleanup = close_stream(Pid),
    case call(Pid, close) of
        {error, closed} -> Cleanup;
        ok -> Cleanup;
        Result -> Result
    end.

-doc "Open the replacement cursor in the caller process, which owns stream consumption.".
-spec open_next(pid(), boolean()) -> next_result().
open_next(Pid, Eager) ->
    case call(Pid, next) of
        {open, Open} ->
            case Open() of
                {ok, #{stream := RawCursor} = Turn} ->
                    Cursor = bind_eager(RawCursor, Pid, Eager),
                    case call(Pid, {stream_opened, Turn#{stream := Cursor}}) of
                        ok ->
                            {ok, Cursor};
                        {error, _} = Error ->
                            _ = anthropic_message_stream:close(Cursor),
                            Error
                    end;
                {error, _} = Error ->
                    _ = call(Pid, {stream_finished, Error}),
                    Error
            end;
        Reply ->
            Reply
    end.

-doc "Observe completed tool blocks as the process-owned stream is consumed.".
-spec bind_eager(anthropic_message_stream:stream(), pid(), boolean()) ->
    anthropic_message_stream:stream().
bind_eager(Cursor, _, false) ->
    Cursor;
bind_eager(Cursor, Pid, true) ->
    anthropic_message_stream:with_item_hook(Cursor, fun(Item) -> eager_item(Item, Pid) end).

-doc "Dispatch a completed client tool_use before the caller receives that block's stop event.".
-spec eager_item(anthropic_message_stream:item(), pid()) -> ok | error_result().
eager_item(
    #{
        type := content_block_stop,
        content_block :=
            #{
                <<"type">> := <<"tool_use">>,
                <<"id">> := Id,
                <<"name">> := Name,
                <<"input">> := Input
            }
    },
    Pid
) when
    is_binary(Id), is_binary(Name), is_map(Input)
->
    call(Pid, {eager, #{id => Id, name => Name, input => Input}});
eager_item(_, _) ->
    ok.

-doc "Record final stream data in the runner before calculating subsequent tool calls.".
-spec finish_stream(pid()) -> ok | error_result().
finish_stream(Pid) ->
    case call(Pid, stream_cursor) of
        {ok, #{stream := Cursor, finish := Finish}} ->
            Outcome = Finish(Cursor),
            _ = anthropic_message_stream:close(Cursor),
            case call(Pid, {stream_finished, Outcome}) of
                {ok, _} -> ok;
                {error, _} = Error -> Error
            end;
        none ->
            ok;
        {error, _} = Error ->
            Error
    end.

-doc "Release the process-owned stream from its owner and preserve any cleanup failure.".
-spec close_stream(pid()) -> ok | {error, operation_error()}.
close_stream(Pid) ->
    case call(Pid, stream_cursor) of
        {ok, #{stream := Cursor}} ->
            case anthropic_message_stream:close(Cursor) of
                ok -> ok;
                {error, Reason} -> {error, {request_failed, Reason}}
            end;
        none ->
            ok;
        {error, closed} ->
            ok;
        {error, _} = Error ->
            Error
    end.

-doc "Reject invalid iteration limits and execution modes at construction.".
-spec valid_options(runner_options()) -> boolean().
valid_options(Options) ->
    Limit = maps:get(max_iterations, Options, infinity),
    Streaming = maps:get(stream, Options, false),
    Eager = maps:get(run_tools_eagerly, Options, false),
    is_boolean(Streaming) andalso is_boolean(Eager) andalso (not Eager orelse Streaming) andalso
        (Limit =:= infinity orelse (is_integer(Limit) andalso Limit >= 0)) andalso
        is_map(maps:get(request, Options, #{})).

-doc "Set up the server-side thread or full-history mode without sending requests.".
-spec start_runner(
    anthropic_client:client(),
    anthropic_client_beta_messages:create_params(),
    anthropic_tool:registry(),
    runner_options(),
    false | omit
) -> {ok, runner()} | error_result().
start_runner(Client, Params, Registry, Options, Mode) ->
    Request = (maps:get(request, Options, #{}))#{
        mode => parsed, output_format => maps:get(output_format, Options, omit)
    },
    ThreadResult =
        case Mode of
            false ->
                {ok, off};
            omit ->
                anthropic_message_thread:new(Client, Params, #{
                    unsupported_request_behavior => continue_unthreaded
                })
        end,
    case ThreadResult of
        {ok, Thread} ->
            Data = #{
                client => Client,
                params => Params,
                registry => Registry,
                request => Request,
                limit => maps:get(max_iterations, Options, infinity),
                iterations => 0,
                pending => [],
                last => undefined,
                thread => Thread,
                cached => undefined,
                manually_appended => false,
                changes => [],
                streaming => maps:get(stream, Options, false),
                eager_results => #{}
            },
            case gen_server:start(?MODULE, {self(), Data}, []) of
                {ok, Pid} ->
                    {ok, #{
                        pid => Pid,
                        streaming => maps:get(stream, Options, false),
                        eager => maps:get(run_tools_eagerly, Options, false)
                    }};
                {error, _} ->
                    {error, closed}
            end;
        {error, Reason} ->
            {error, {request_failed, Reason}}
    end.

-doc "Call an owned cursor and translate monitor failures into its public closed state.".
-spec call(pid(), request()) -> response().
call(Pid, Request) ->
    try
        gen_server:call(Pid, Request, infinity)
    catch
        exit:{_, _} -> {error, closed}
    end.

-doc "Drain replies while retaining the last successful value.".
-spec until_done(runner(), parsed() | undefined) -> {ok, parsed()} | error_result().
until_done(#{pid := Pid, streaming := true} = Runner, _) ->
    case next(Runner) of
        {ok, _Cursor} -> until_done(Runner, undefined);
        eof -> call(Pid, last);
        {error, _} = Error -> Error
    end;
until_done(#{pid := Pid} = Runner, Last) ->
    case next(Runner) of
        {ok, Value} -> until_done(Runner, Value);
        eof when Last =:= undefined -> call(Pid, last);
        eof -> {ok, Last};
        {error, _} = Error -> Error
    end.

-doc false.
-spec init({pid(), message_context()}) -> {ok, state()}.
init({Owner, Data}) ->
    {ok, #{
        owner => Owner,
        monitor => monitor(process, Owner),
        data => Data,
        active => undefined,
        stream_turn => undefined,
        deferred => #{},
        held => [],
        closed => false,
        terminal => false
    }}.

-doc false.
-spec handle_call(request(), gen_server:from(), state()) ->
    {reply, response(), state()} | {noreply, state()} | {stop, normal, response(), state()}.
handle_call(close, _, #{active := undefined} = State) ->
    {stop, normal, ok, State};
handle_call(close, _, #{active := #{pid := Pid, ref := Ref}} = State) ->
    Pid ! {anthropic_cancel, Ref},
    {reply, {ok, pending}, State#{closed := true}};
handle_call(_, {Caller, _}, #{owner := Owner} = State) when Caller =/= Owner ->
    {reply, {error, invalid_runner_owner}, State};
handle_call(_, _, #{closed := true} = State) ->
    {reply, {error, closed}, State};
handle_call(stream_cursor, _, #{stream_turn := undefined} = State) ->
    {reply, none, State};
handle_call(stream_cursor, _, #{stream_turn := #{turn := Turn}} = State) ->
    {reply, {ok, Turn}, State};
handle_call({stream_opened, Turn}, _, #{stream_turn := undefined, data := Data} = State) ->
    Active = #{
        turn => Turn,
        pending_count => length(maps:get(pending, Data)),
        change_count => length(maps:get(changes, Data))
    },
    {reply, ok, State#{
        stream_turn := Active, deferred := #{}, held := [], data := Data#{eager_results := #{}}
    }};
handle_call({stream_finished, Outcome}, _, State) ->
    {Reply, Updated} = complete_stream(Outcome, State),
    {reply, Reply, Updated};
handle_call(_, _, #{active := Active} = State) when Active =/= undefined ->
    {reply, {error, busy}, State};
handle_call(
    {defer, Id},
    _,
    #{stream_turn := Turn, deferred := Deferred, data := #{eager_results := Completed}} = State
) when
    Turn =/= undefined
->
    case maps:is_key(Id, Completed) of
        true -> {reply, {error, invalid_runner_options}, State};
        false -> {reply, ok, State#{deferred := Deferred#{Id => true}}}
    end;
handle_call(deferred, _, #{held := Calls} = State) ->
    {reply, {ok, lists:reverse(Calls)}, State};
handle_call({eager, #{id := Id}}, _, #{data := #{eager_results := Results}} = State) when
    is_map_key(Id, Results)
->
    {reply, ok, State};
handle_call({eager, #{id := Id} = Call}, _, #{deferred := Deferred, held := Held} = State) when
    is_map_key(Id, Deferred)
->
    case lists:any(fun(#{id := Key}) -> Key =:= Id end, Held) of
        true -> {reply, ok, State};
        false -> {reply, ok, State#{held := [Call | Held]}}
    end;
handle_call({eager, Call}, From, #{data := Data} = State) ->
    {noreply, start_operation({eager, Call}, From, Data, State)};
handle_call(last, _, #{data := #{last := undefined}} = State) ->
    {reply, {error, empty_runner}, State};
handle_call(last, _, #{data := #{last := Last}} = State) ->
    {reply, {ok, Last}, State};
handle_call({append, Messages}, _, #{data := Data} = State) when is_list(Messages) ->
    #{pending := Staged} = Data,
    {reply, ok, State#{
        data := Data#{pending := Staged ++ Messages, manually_appended := true, cached := undefined}
    }};
handle_call({set_params, _}, _, #{stream_turn := Turn} = State) when Turn =/= undefined ->
    {reply, {error, busy}, State};
handle_call({set_params, Params}, _, #{data := Data} = State) ->
    case replace_message_params(Params, Data) of
        {ok, Updated} -> {reply, ok, State#{data := Updated}};
        {error, _} = Error -> {reply, Error, State}
    end;
handle_call({add_tools, Tools}, _, #{data := Data} = State) when is_list(Tools) ->
    case add_definitions(Tools, Data) of
        {ok, Updated} -> {reply, ok, State#{data := Updated}};
        {error, _} = Error -> {reply, Error, State}
    end;
handle_call({remove_tools, Names}, _, #{data := Data} = State) when is_list(Names) ->
    case lists:all(fun is_binary/1, Names) of
        true ->
            Changes = [
                #{type => <<"tool_removal">>, tool => #{type => <<"tool_reference">>, name => Name}}
             || Name <- Names
            ],
            {reply, ok, State#{
                data := stage_tools(maps:without(Names, maps:get(registry, Data)), Changes, Data)
            }};
        false ->
            {reply, {error, invalid_tool}, State}
    end;
handle_call(generate, _, #{data := #{cached := Result}} = State) when Result =/= undefined ->
    {reply, Result, State};
handle_call(generate, _, #{data := #{last := undefined}} = State) ->
    {reply, none, State};
handle_call(next, _, #{terminal := true} = State) ->
    {reply, eof, State};
handle_call(Action, From, #{data := Data} = State) when Action =:= next; Action =:= generate ->
    {noreply, start_operation(Action, From, Data, State)};
handle_call(_, _, State) ->
    {reply, {error, invalid_runner_params}, State}.

-doc "Start a monitored request or tool operation with a unique cancellation reference.".
-spec start_operation(
    next | generate | {eager, anthropic_tool:call()}, gen_server:from(), message_context(), state()
) -> state().
start_operation(Action, From, Data, State) ->
    Owner = self(),
    Ref = make_ref(),
    Context = #{ref => Ref, deadline => deadline(Data)},
    {Pid, Monitor} = spawn_monitor(fun() ->
        _ = Owner ! {runner_completion, Ref, do_action(Action, Data, Context)}
    end),
    State#{active := #{pid => Pid, monitor => Monitor, ref => Ref, reply => From}}.

-doc "Preserve pinned scoped fields and reject parameter changes that would invalidate a server thread.".
-spec replace_message_params(anthropic_client_beta_messages:create_params(), message_context()) ->
    {ok, message_context()} | error_result().
replace_message_params(
    #{model := Model, max_tokens := Tokens, messages := Messages} = Params,
    #{params := Current, thread := Thread, registry := Registry, pending := Pending} = Data
) when is_binary(Model), is_integer(Tokens), Tokens >= 0, is_list(Messages) ->
    Preserve =
        case {maps:is_key(billing_policy, Current), maps:is_key(billing_policy, Params)} of
            {true, false} -> [betas, workspace_id];
            _ -> [betas, workspace_id, user_profile_id]
        end,
    Updated = maps:merge(maps:with(Preserve, Current), Params),
    Reset = Data#{params := Updated, pending := [], cached := undefined},
    case {maps:is_key(thread, Params), maps:is_key(compaction, Params)} of
        {false, false} ->
            case Thread of
                off ->
                    {ok, Reset#{
                        registry := retain_tools(Updated, Registry),
                        manually_appended := Pending =/= [] orelse
                            Messages =/= maps:get(messages, Current)
                    }};
                _ ->
                    Keys = [system, tools],
                    case maps:with(Keys, Current) =:= maps:with(Keys, Updated) of
                        true ->
                            #{messages := History} = anthropic_message_thread:state(Thread),
                            {ok, Reset#{
                                manually_appended := Pending =/= [] orelse Messages =/= History,
                                thread := anthropic_message_thread:replace_params(Thread, Updated)
                            }};
                        false ->
                            {error, immutable_thread_definition}
                    end
            end;
        _ ->
            {error, invalid_runner_params}
    end;
replace_message_params(_, _) ->
    {error, invalid_runner_params}.

-doc "Keep existing implementations for declared names, without turning new definitions into runnable tools.".
-spec retain_tools(anthropic_client_beta_messages:create_params(), anthropic_tool:registry()) ->
    anthropic_tool:registry().
retain_tools(#{tools := Tools}, Registry) when is_list(Tools) ->
    Names = [Name || Tool <- Tools, Name <- [anthropic_tool:name(Tool)], is_binary(Name)],
    maps:with(Names, Registry);
retain_tools(_, Registry) ->
    Registry.

-doc "Validate additions before changing dispatch and retain wire-only definitions as service tools.".
-spec add_definitions([anthropic_tool:candidate()], message_context()) ->
    {ok, message_context()} | error_result().
add_definitions(Tools, #{registry := Registry} = Data) ->
    case anthropic_tool:registry(Tools) of
        {ok, Additional} ->
            Names = [Name || Tool <- Tools, Name <- [anthropic_tool:name(Tool)], is_binary(Name)],
            Changes = [
                #{
                    type => <<"tool_addition">>,
                    tool => #{
                        type => <<"tool_definition">>,
                        definition => anthropic_tool:wire(Tool)
                    }
                }
             || Tool <- Tools
            ],
            {ok, stage_tools(maps:merge(maps:without(Names, Registry), Additional), Changes, Data)};
        {error, _} = Error ->
            Error
    end.

-doc "Keep staged changes in submission order while applying changes to future local tool calls.".
-spec stage_tools(anthropic_tool:registry(), [#{atom() => json:encode_value()}], message_context()) ->
    message_context().
stage_tools(Registry, Changes, #{changes := Existing} = Data) ->
    Data#{registry := Registry, changes := Existing ++ Changes}.

-doc false.
-spec handle_cast(term(), state()) -> {noreply, state()}.
handle_cast(_, State) -> {noreply, State}.

-doc false.
-spec handle_info(term(), state()) -> {noreply, state()} | {stop, normal, state()}.
handle_info({'DOWN', Monitor, process, _, _}, #{monitor := Monitor} = State) ->
    {stop, normal, State};
handle_info(
    {runner_completion, Ref, Completion},
    #{active := #{ref := Ref, monitor := Monitor, reply := From}} = State
) ->
    _ = demonitor(Monitor, [flush]),
    case State of
        #{closed := true} ->
            _ = gen_server:reply(From, cancelled_completion(Completion)),
            {stop, normal, State#{active := undefined}};
        _ ->
            {Reply, Updated} = completed(Completion, State#{active := undefined}),
            _ = gen_server:reply(From, Reply),
            {noreply, Updated}
    end;
handle_info(
    {'DOWN', Monitor, process, _, _}, #{active := #{monitor := Monitor, reply := From}} = State
) ->
    _ = gen_server:reply(From, {error, {request_failed, operation_failed}}),
    {noreply, State#{active := undefined, terminal := true}};
handle_info(_, State) ->
    {noreply, State}.

-doc false.
-spec terminate(term(), state()) -> ok.
terminate(_, #{active := undefined}) ->
    ok;
terminate(_, #{active := #{pid := Pid, monitor := Monitor, ref := Ref}}) ->
    Pid ! {anthropic_cancel, Ref},
    receive
        {'DOWN', Monitor, process, Pid, _} -> ok
    after 5000 ->
        exit(Pid, kill),
        receive
            {'DOWN', Monitor, process, Pid, _} -> ok
        end
    end.

-doc false.
-spec format_status(gen_server:format_status()) -> gen_server:format_status().
format_status(Status) ->
    maps:without([message, log, reason], Status#{state => redacted}).

-doc "Apply a completion only to the active turn.".
-spec completed(completion(), state()) -> {response(), state()}.
completed({turn, Value, #{thread := Thread, params := Params} = Update}, #{data := Data} = State) ->
    Updated = Data#{
        thread := Thread,
        params := Params,
        last := Value,
        pending := [],
        cached := undefined,
        iterations := maps:get(iterations, Data) + 1,
        manually_appended := false,
        changes := maps:get(changes, Update, maps:get(changes, Data))
    },
    {{ok, Value}, State#{data := Updated}};
completed({tool, Result}, #{data := Data} = State) ->
    {Result, State#{data := Data#{cached := Result}}};
completed({open, Open}, State) ->
    {{open, Open}, State};
completed({eager, Id, {ok, Block}}, #{data := #{eager_results := Results} = Data} = State) ->
    {ok, State#{data := Data#{eager_results := Results#{Id => Block}}}};
completed({eager, _, {error, _} = Error}, State) ->
    {Error, State};
completed(eof, State) ->
    {eof, State#{terminal := true}};
completed({error, _} = Error, State) ->
    {Error, State#{terminal := true}}.

-doc "Preserve edits staged after stream open when committing its terminal observation.".
-spec complete_stream(completion(), state()) -> {response(), state()}.
complete_stream(
    {turn, _, _} = Result,
    #{
        stream_turn := #{pending_count := N, change_count := ToolCount},
        data := #{pending := Pending, changes := Changes}
    } = State
) ->
    {Reply, #{data := Updated} = Next} = completed(Result, State#{stream_turn := undefined}),
    Rest = lists:nthtail(N, Pending),
    Carried = maps:get(changes, Updated) ++ lists:nthtail(ToolCount, Changes),
    {Reply, Next#{
        data := Updated#{pending := Rest, changes := Carried, manually_appended := Rest =/= []}
    }};
complete_stream(Outcome, State) ->
    completed(Outcome, State#{stream_turn := undefined}).

-doc "Preserve an observed unconfirmed cleanup when a runner accepts cancellation.".
-spec cancelled_completion(completion()) -> error_result().
cancelled_completion({tool, {error, #{cleanup := Cleanup}}}) ->
    {error, #{reason => cancelled, cleanup => Cleanup}};
cancelled_completion({error, #{cleanup := Cleanup}}) ->
    {error, #{reason => cancelled, cleanup => Cleanup}};
cancelled_completion(_) ->
    {error, #{reason => cancelled, cleanup => confirmed}}.

-doc "Share the turn's deadline with application callbacks and the following HTTP request.".
-spec deadline(message_context()) -> integer() | infinity.
deadline(#{client := Client, request := Options}) ->
    anthropic_resource_request:deadline(Client, Options).

-doc "Advance a new turn, compute tool results once, resume paused turns or finish.".
-spec do_action(
    next | generate | {eager, anthropic_tool:call()}, message_context(), anthropic_tool:context()
) -> completion().
do_action({eager, #{id := Id} = Call}, #{registry := Registry}, Context) ->
    {eager, Id, anthropic_tool:result(Registry, Call, Context)};
do_action(generate, Data, Context) ->
    {tool, generate(Data, Context)};
do_action(next, #{iterations := Count, limit := Limit}, _) when is_integer(Limit), Count >= Limit ->
    eof;
do_action(next, #{last := undefined, pending := Pending} = Data, Context) ->
    exchange(Pending, Data, Context);
do_action(next, #{last := #{message := Message}, pending := Pending} = Data, Context) ->
    case maps:get(<<"stop_reason">>, Message, null) of
        <<"pause_turn">> -> exchange(Pending, Data, Context);
        <<"tool_use">> -> after_tool_use(Pending, Data, Context);
        _ -> eof
    end.

-doc "Do not dispatch local calls when the caller has provided a replacement Message.".
-spec after_tool_use([message()], message_context(), anthropic_tool:context()) -> completion().
after_tool_use(Pending, #{manually_appended := true} = Data, Context) ->
    exchange(Pending, Data, Context);
after_tool_use(Pending, Data, Context) ->
    case generate(Data, Context) of
        {ok, Tools} -> exchange(Pending ++ [Tools], Data, Context);
        none -> eof;
        {error, _} = Error -> Error
    end.

-doc "Turn ordinary tool errors into results and preserve runner cancellation as a separate outcome.".
-spec generate(message_context(), anthropic_tool:context()) -> tool_result().
generate(#{cached := Cached}, _) when Cached =/= undefined ->
    Cached;
generate(#{last := #{message := Message}, registry := Registry, eager_results := Results}, Context) ->
    case anthropic_tool:message_result(Registry, Message, Context, Results) of
        {error, invalid_tool_use} -> {error, {request_failed, invalid_tool_use}};
        Result -> Result
    end.

-doc "Send a turn with the remaining time and commit only a successfully parsed outcome.".
-spec exchange([message()], message_context(), anthropic_tool:context()) -> completion().
exchange(Pending, #{request := Options} = Data, #{ref := Ref, deadline := Deadline}) ->
    case anthropic_callback:check(Ref, Deadline) of
        ok ->
            Timeout = anthropic_resource_request:remaining(
                Deadline, maps:get(timeout, Options, #{})
            ),
            {Messages, Deferred} = inline_changes(Pending, Data),
            Request = Options#{timeout => Timeout},
            case maps:get(streaming, Data) of
                true ->
                    {open, fun() -> stream_request(Messages, Data, Request, Deferred) end};
                false ->
                    case turn_request(Messages, Data, Request) of
                        {turn, Reply, Update} -> {turn, Reply, Update#{changes => Deferred}};
                        {error, _} = Error -> Error
                    end
            end;
        {error, timeout} ->
            {error, #{reason => deadline, cleanup => confirmed}};
        {error, cancelled} ->
            {error, #{reason => cancelled, cleanup => confirmed}}
    end.

-doc "Transfer a streamed turn to its caller with a finalizer that commits the observed immutable thread.".
-spec stream_request(
    [message()],
    message_context(),
    anthropic_resource_request:messages_stream_options(),
    [#{atom() => json:encode_value()}]
) -> {ok, stream_turn()} | error_result().
stream_request(
    Pending,
    #{thread := off, client := Client, params := #{messages := History} = Params},
    Request,
    Deferred
) ->
    Messages = History ++ Pending,
    case anthropic_client_beta_messages:stream(Client, Params#{messages := Messages}, Request) of
        {ok, Cursor} ->
            Finish = fun(Stream) ->
                case anthropic_message_stream:get_final_parsed_message(Stream) of
                    {ok, #{message := #{<<"content">> := Content}} = Value} when
                        is_list(Content); is_binary(Content)
                    ->
                        Updated = Params#{
                            messages := Messages ++ [#{role => <<"assistant">>, content => Content}]
                        },
                        {turn, Value, #{thread => off, params => Updated, changes => Deferred}};
                    {error, Error} ->
                        {error, {request_failed, Error}};
                    _ ->
                        {error, {request_failed, invalid_reply}}
                end
            end,
            {ok, #{stream => Cursor, finish => Finish}};
        {error, Error} ->
            {error, {request_failed, Error}}
    end;
stream_request(Pending, #{thread := Thread, params := Params}, Request, Deferred) ->
    case anthropic_message_thread:stream(Thread, #{messages => Pending}, Request) of
        {ok, #{stream := Cursor, finish := Finalize}} ->
            Finish = fun(Stream) ->
                case Finalize(Stream) of
                    {ok, Projection, Next} ->
                        {turn, Projection, #{thread => Next, params => Params, changes => Deferred}};
                    {error, Error} ->
                        {error, {request_failed, Error}}
                end
            end,
            {ok, #{stream => Cursor, finish => Finish}};
        {error, Error} ->
            {error, {request_failed, Error}}
    end.

-doc "Hold inline tool changes until the previous paused turn has finished.".
-spec inline_changes([message()], message_context()) ->
    {[message()], [#{atom() => json:encode_value()}]}.
inline_changes(Pending, #{
    last := #{message := #{<<"stop_reason">> := <<"pause_turn">>}}, changes := Changes
}) ->
    {Pending, Changes};
inline_changes(Pending, #{changes := []}) ->
    {Pending, []};
inline_changes(Pending, #{changes := Changes}) ->
    {Pending ++ [#{role => <<"system">>, content => Changes}], []}.

-doc "Use the native threaded or non-threaded Messages operation, preserving the observed reply for history.".
-spec turn_request(
    [message()], message_context(), anthropic_resource_request:messages_stream_options()
) -> completion().
turn_request(
    Pending, #{thread := off, client := Client, params := #{messages := History} = Params}, Request
) ->
    Messages = History ++ Pending,
    case anthropic_client_beta_messages:parse(Client, Params#{messages := Messages}, Request) of
        {ok, #{message := #{<<"content">> := Content}} = Value} when
            is_list(Content); is_binary(Content)
        ->
            {turn, Value, #{
                thread => off,
                params => Params#{
                    messages := Messages ++ [#{role => <<"assistant">>, content => Content}]
                }
            }};
        {error, Reason} ->
            {error, {request_failed, Reason}};
        _ ->
            {error, {request_failed, invalid_reply}}
    end;
turn_request(Pending, #{thread := Thread, params := Params}, Request) ->
    case anthropic_message_thread:parse(Thread, #{messages => Pending}, Request) of
        {ok, Value, Next} -> {turn, Value, #{thread => Next, params => Params}};
        {error, Reason} -> {error, {request_failed, Reason}}
    end.
