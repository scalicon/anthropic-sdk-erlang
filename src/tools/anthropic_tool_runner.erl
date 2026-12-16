%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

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
-export([compact_before_next_turn/2]).
-export([from_thread/4]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2, terminate/2, format_status/1]).
-export_type([runner/0, runner_options/0, runner_params/0, runner_error/0]).

-opaque runner() :: #{pid := pid(), streaming := boolean(), eager := boolean()}.
-type message() :: anthropic_client_messages:message_param().
-type compaction() :: anthropic_client_beta_messages:compaction().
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
    thread => false | omit,
    stop_sequences => [binary()] | omit,
    compaction => compaction() | null | omit,
    atom() => json:encode_value() | omit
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
    | invalid_compaction
    | conflicting_compaction_edit
    | fixed_toolset
    | cleanup_timeout
    | {request_failed, term()}
    | anthropic_beta_toolset:usage_error()
    | #{reason := cancelled | deadline, cleanup := confirmed | unconfirmed}.
-type runner_error() :: closed | operation_error().
-type error_result() :: {error, runner_error()}.
-type next_result() :: {ok, parsed() | anthropic_message_stream:stream()} | eof | error_result().
-type stream_turn() :: #{
    stream := anthropic_message_stream:stream(),
    finish := fun((anthropic_message_stream:stream()) -> stream_completion()),
    compacting => true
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
    compaction := compaction() | undefined,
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
    | {compact, compaction() | null}
    | stream_cursor
    | {stream_opened, stream_turn()}
    | {stream_finished, completion()}
    | {eager, anthropic_tool:call()}
    | {track_eager, eager_event()}
    | {defer, binary()}
    | deferred
    | close.
-type response() ::
    next_result()
    | tool_result()
    | ok
    | {ok, pending | stream_turn() | [anthropic_tool:call()]}
    | {ready, anthropic_tool:call()}
    | {open, open_stream()}.
-type stream_completion() ::
    {turn, parsed(), update()}
    | {compacted, parsed(), boolean(), [message()]}
    | error_result().
-type completion() ::
    stream_completion()
    | {tool, tool_result()}
    | {iteration_limit, tool_result()}
    | {after_tool, {ok, tool_input()}, completion()}
    | {open, open_stream()}
    | {eager, binary(), {ok, anthropic_tool:block()} | error_result()}
    | eof.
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
    tracking := eager_tracking(),
    closed := boolean(),
    terminal := boolean()
}.
-type eager_event() :: {finished, anthropic_tool:call()} | moved_on | fallback | idle.
-type eager_tracking() :: #{
    last := anthropic_tool:call() | undefined,
    ready := anthropic_tool:call() | undefined,
    fallback := boolean(),
    finished := [anthropic_tool:call()]
}.

-doc "Validate tool names and create a local buffered runner with optional server-side thread history.".
-spec new(anthropic_client:client(), runner_params(), runner_options()) ->
    {ok, runner()} | error_result().
new(
    Client, #{model := _, max_tokens := _, messages := Messages, tools := Tools} = Params, Options
) when
    is_list(Messages), is_list(Tools), is_map(Options)
->
    case
        {
            valid_options(Options) andalso passive_compaction(Params),
            anthropic_tool:registry(Tools),
            maps:get(thread, Params, omit)
        }
    of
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

-doc "Schedule one summary of the conversation after the current turn. Null selects the default summarize configuration.".
-spec compact_before_next_turn(runner(), compaction() | null) -> ok | error_result().
compact_before_next_turn(#{pid := Pid}, Config) ->
    call(Pid, {compact, Config}).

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

-doc "Defer an eager tool call by ID or call map. A completed or inactive call has no effect.".
-spec defer_tool_call(runner(), binary() | #{id := binary()}) -> ok | error_result().
defer_tool_call(Runner, #{id := Id}) ->
    defer_tool_call(Runner, Id);
defer_tool_call(#{pid := Pid, eager := true}, Id) when is_binary(Id) ->
    call(Pid, {defer, Id});
defer_tool_call(#{eager := false}, Id) when is_binary(Id) ->
    ok;
defer_tool_call(_, _) ->
    {error, invalid_runner_options}.

-doc "Return the completed held calls that have yet to execute, in observed order.".
-spec deferred_tool_calls(runner()) -> {ok, [anthropic_tool:call()]} | error_result().
deferred_tool_calls(#{pid := Pid}) ->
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
                    Cursor = anthropic_message_stream:track_runner_cursor(
                        bind_eager(RawCursor, Pid, Eager)
                    ),
                    case call(Pid, {stream_opened, Turn#{stream := Cursor}}) of
                        ok ->
                            {ok, Cursor};
                        {error, _} = Error ->
                            stream_cleanup(Error, anthropic_message_stream:close(Cursor))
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

-doc "Run an eager call only after its move-on signal has been delivered to the caller.".
-spec eager_item(anthropic_message_stream:item(), pid()) -> ok | error_result().
eager_item(Item, Pid) ->
    case call(Pid, {track_eager, eager_event(Item)}) of
        {ready, Call} -> call(Pid, {eager, Call});
        ok -> ok;
        {error, _} = Error -> Error
    end.

-doc "Recognize completed client inputs, model transitions and fallback without executing a partial input.".
-spec eager_event(anthropic_message_stream:item()) -> eager_event().
eager_event(
    #{
        type := content_block_stop,
        content_block :=
            #{
                <<"type">> := <<"tool_use">>,
                <<"id">> := Id,
                <<"name">> := Name,
                <<"input">> := Input
            } = ToolUse
    }
) when
    is_binary(Id), is_binary(Name), is_map(Input)
->
    {finished, anthropic_tool:observed_call(ToolUse)};
eager_event(#{
    <<"type">> := <<"content_block_start">>, <<"content_block">> := #{<<"type">> := <<"fallback">>}
}) ->
    fallback;
eager_event(#{<<"type">> := <<"content_block_start">>}) ->
    moved_on;
eager_event(#{
    <<"type">> := <<"message_delta">>, <<"delta">> := #{<<"stop_reason">> := <<"tool_use">>}
}) ->
    moved_on;
eager_event(_) ->
    idle.

-doc "Record final stream data in the runner before calculating subsequent tool calls.".
-spec finish_stream(pid()) -> ok | error_result().
finish_stream(Pid) ->
    case call(Pid, stream_cursor) of
        {ok, #{stream := Cursor, finish := Finish}} ->
            Outcome = Finish(Cursor),
            Completed = stream_cleanup(Outcome, anthropic_message_stream:close(Cursor)),
            case call(Pid, {stream_finished, Completed}) of
                {ok, _} -> ok;
                {error, _} = Error -> Error
            end;
        none ->
            ok;
        {error, _} = Error ->
            Error
    end.

-doc "Keep the first failure or observed projection when stream release cannot be confirmed.".
-spec stream_cleanup(Completion, ok | {error, cleanup_timeout | invalid_stream_owner}) ->
    Completion | error_result()
when
    Completion :: stream_completion().
stream_cleanup(Outcome, ok) ->
    Outcome;
stream_cleanup({error, Reason}, {error, Cleanup}) ->
    {error, {request_failed, #{reason => Reason, cleanup => {error, Cleanup}}}};
stream_cleanup({turn, Observed, _}, {error, Cleanup}) ->
    {error,
        {request_failed, #{
            reason => stream_release_failed, partial => Observed, cleanup => {error, Cleanup}
        }}};
stream_cleanup({compacted, Observed, _, _}, {error, Cleanup}) ->
    {error,
        {request_failed, #{
            reason => stream_release_failed, partial => Observed, cleanup => {error, Cleanup}
        }}}.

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
            start_view(Client, Params, Registry, #{
                thread => Thread,
                request => Request,
                options => Options
            });
        {error, Reason} ->
            {error, {request_failed, Reason}}
    end.

-doc false.
-spec from_thread(
    anthropic_client:client(),
    anthropic_client_beta_messages:create_params(),
    anthropic_tool:registry(),
    #{
        thread := anthropic_message_thread:thread(),
        options := anthropic_message_thread:runner_options()
    }
) -> {ok, runner()} | error_result().
from_thread(Client, Params, Registry, #{thread := Thread, options := Options}) ->
    case
        is_map(Options) andalso maps:keys(Options) -- [stream, max_iterations, request] =:= [] andalso
            valid_options(Options) andalso passive_compaction(Params)
    of
        true ->
            Request = (maps:get(request, Options, #{}))#{mode => parsed},
            start_view(Client, Params, Registry, #{
                thread => Thread,
                request => Request,
                options => Options
            });
        false ->
            {error, invalid_runner_options}
    end.

-doc "Create the shared runner actor from an already validated thread and request configuration.".
-spec start_view(
    anthropic_client:client(),
    anthropic_client_beta_messages:create_params(),
    anthropic_tool:registry(),
    #{
        thread := anthropic_message_thread:thread() | off,
        request := anthropic_resource_request:messages_stream_options(),
        options := runner_options()
    }
) ->
    {ok, runner()} | error_result().
start_view(Client, Params, Registry, #{thread := Thread, request := Request, options := Options}) ->
    Streaming = maps:get(stream, Options, false),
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
        compaction => undefined,
        streaming => Streaming,
        eager_results => #{}
    },
    case gen_server:start(?MODULE, {self(), Data}, []) of
        {ok, Pid} ->
            {ok, #{
                pid => Pid,
                streaming => Streaming,
                eager => maps:get(run_tools_eagerly, Options, false)
            }};
        {error, _} ->
            {error, closed}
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
        tracking => new_tracking(),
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
        stream_turn := Active,
        deferred := #{},
        tracking := new_tracking(),
        data := Data#{eager_results := #{}}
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
        true -> {reply, ok, State};
        false -> {reply, ok, State#{deferred := Deferred#{Id => true}}}
    end;
handle_call({defer, _}, _, State) ->
    {reply, ok, State};
handle_call(deferred, _, #{tracking := #{finished := Calls}, deferred := Deferred} = State) ->
    {reply, {ok, [Call || #{id := Id} = Call <- lists:reverse(Calls), is_map_key(Id, Deferred)]},
        State};
handle_call({track_eager, Event}, _, #{tracking := Track} = State) ->
    #{ready := Previous} = Track,
    Ready =
        case Previous of
            undefined -> ok;
            Call -> {ready, Call}
        end,
    {reply, Ready, State#{tracking := track(Event, Track#{ready := undefined})}};
handle_call({eager, #{id := Id}}, _, #{data := #{eager_results := Results}} = State) when
    is_map_key(Id, Results)
->
    {reply, ok, State};
handle_call({eager, #{id := Id}}, _, #{deferred := Deferred} = State) when
    is_map_key(Id, Deferred)
->
    {reply, ok, State};
handle_call({eager, Call}, From, #{data := Data} = State) ->
    case awaiting_toolset_member(Call, State) of
        true -> {reply, ok, State};
        false -> {noreply, start_operation({eager, Call}, From, Data, State)}
    end;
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
handle_call({set_params, _}, _, #{data := #{compaction := Config}} = State) when
    Config =/= undefined
->
    {reply, {error, busy}, State};
handle_call({set_params, Params}, _, #{data := Data} = State) ->
    case replace_message_params(Params, Data) of
        {ok, Updated} -> {reply, ok, State#{data := Updated}};
        {error, _} = Error -> {reply, Error, State}
    end;
handle_call({compact, _}, _, #{stream_turn := #{turn := #{compacting := true}}} = State) ->
    {reply, ok, State};
handle_call({compact, Config}, _, #{data := #{params := Params} = Data} = State) ->
    case schedule_compaction(Config, Params) of
        {ok, Scheduled} -> {reply, ok, State#{data := Data#{compaction := Scheduled}}};
        {error, _} = Error -> {reply, Error, State}
    end;
handle_call({add_tools, Tools}, _, #{data := Data} = State) when is_list(Tools) ->
    case add_definitions(Tools, Data) of
        {ok, Updated} -> {reply, ok, State#{data := Updated}};
        {error, _} = Error -> {reply, Error, State}
    end;
handle_call({remove_tools, Names}, _, #{data := Data} = State) when is_list(Names) ->
    Registry = maps:get(registry, Data),
    case
        {
            lists:all(fun is_binary/1, Names),
            lists:any(fun(Name) -> fixed_family(Name, Registry) end, Names)
        }
    of
        {true, false} ->
            Changes = [
                #{type => <<"tool_removal">>, tool => #{type => <<"tool_reference">>, name => Name}}
             || Name <- Names
            ],
            {reply, ok, State#{
                data := stage_tools(maps:without(Names, maps:get(registry, Data)), Changes, Data)
            }};
        {true, true} ->
            {reply, {error, fixed_toolset}, State};
        {false, _} ->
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

-doc "Delay later calls from the same toolset without listing them as explicitly deferred.".
-spec awaiting_toolset_member(anthropic_tool:call(), state()) -> boolean().
awaiting_toolset_member(
    #{id := Current, toolset_name := Name},
    #{tracking := #{finished := Calls}, deferred := Deferred}
) ->
    case lists:dropwhile(fun(#{id := Id}) -> Id =/= Current end, Calls) of
        [_ | Earlier] ->
            lists:any(
                fun(#{id := Id} = Call) ->
                    is_map_key(Id, Deferred) andalso
                        maps:get(toolset_name, Call, undefined) =:= Name
                end,
                Earlier
            );
        [] ->
            false
    end;
awaiting_toolset_member(_, _) ->
    false.

-doc "Start with no observed eager candidates for a fresh stream.".
-spec new_tracking() -> #{last := undefined, ready := undefined, fallback := false, finished := []}.
new_tracking() ->
    #{last => undefined, ready => undefined, fallback => false, finished => []}.

-doc "Keep a completed block available for explicit deferral and arm it only after model progression.".
-spec track(eager_event(), eager_tracking()) -> eager_tracking().
track({finished, Call}, #{finished := Calls, fallback := false} = State) ->
    State#{finished := [Call | Calls], last := Call};
track({finished, Call}, #{finished := Calls} = State) ->
    State#{finished := [Call | Calls]};
track(fallback, State) ->
    State#{fallback := true, last := undefined};
track(moved_on, #{last := Last} = State) ->
    State#{last := undefined, ready := Last};
track(idle, State) ->
    State.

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
    case {maps:is_key(thread, Params), passive_compaction(Params)} of
        {false, true} ->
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

-doc "Accept omitted or null compaction as inactive, since a fixed config would compact every turn.".
-spec passive_compaction(anthropic_client_beta_messages:create_params()) -> boolean().
passive_compaction(Params) ->
    case maps:get(compaction, Params, omit) of
        omit -> true;
        null -> true;
        _ -> false
    end.

-doc "Keep existing implementations for declared names, without turning new definitions into runnable tools.".
-spec retain_tools(anthropic_client_beta_messages:create_params(), anthropic_tool:registry()) ->
    anthropic_tool:registry().
retain_tools(#{tools := Tools}, Registry) when is_list(Tools) ->
    Names = [Name || Tool <- Tools, Name <- [anthropic_tool:name(Tool)], is_binary(Name)],
    Families = [
        Type
     || Tool <- Tools, Type <- [definition_family(anthropic_tool:wire(Tool))], Type =/= undefined
    ],
    maps:with(Names ++ Families, Registry);
retain_tools(_, Registry) ->
    Registry.

-doc "Validate additions before changing dispatch and retain wire-only definitions as service tools.".
-spec add_definitions([anthropic_tool:candidate()], message_context()) ->
    {ok, message_context()} | error_result().
add_definitions(Tools, #{registry := Registry} = Data) ->
    case lists:any(fun(Tool) -> fixed_addition(Tool, Registry) end, Tools) of
        true -> {error, fixed_toolset};
        false -> add_mutable_definitions(Tools, Data)
    end.

-doc "Disallow replacing fixed toolset families through inline tool changes.".
-spec fixed_addition(anthropic_tool:candidate(), anthropic_tool:registry()) -> boolean().
fixed_addition(#{toolset_family := _}, _) ->
    true;
fixed_addition(Tool, Registry) ->
    Fixed = definition_family(anthropic_tool:wire(Tool)),
    maps:is_key(Fixed, Registry) orelse fixed_family(anthropic_tool:name(Tool), Registry).

-doc "Match a family named in an inline change against the runner's original toolsets.".
-spec fixed_family(binary() | undefined, anthropic_tool:registry()) -> boolean().
fixed_family(<<"browser">>, Registry) -> maps:is_key(browser, Registry);
fixed_family(<<"computer">>, Registry) -> maps:is_key(computer, Registry);
fixed_family(_, _) -> false.

-doc "Identify browser and computer definitions by their explicit wire discriminator.".
-spec definition_family(#{binary() | atom() => json:encode_value()}) ->
    browser | computer | undefined.
definition_family(Definition) ->
    case maps:get(type, Definition, maps:get(<<"type">>, Definition, undefined)) of
        <<"browser_toolset_20260801">> -> browser;
        <<"computer_toolset_20260801">> -> computer;
        _ -> undefined
    end.

-doc "Apply validated changes without re-registering a raw tool as a local callable.".
-spec add_mutable_definitions([anthropic_tool:candidate()], message_context()) ->
    {ok, message_context()} | error_result().
add_mutable_definitions(Tools, #{registry := Registry} = Data) ->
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
completed({compacted, Value, Unthreaded, Sent}, #{data := Data} = State) ->
    {{ok, Value}, State#{
        data := record_compaction(Value, Unthreaded, Sent, Data),
        terminal := terminal_turn(Data)
    }};
completed({tool, {ok, _} = Result}, #{data := Data} = State) ->
    {Result, State#{data := Data#{cached := Result}, deferred := #{}}};
completed({tool, Result}, #{data := Data} = State) ->
    {Result, State#{data := Data#{cached := Result}}};
completed({iteration_limit, {error, _} = Error}, State) ->
    completed(Error, State);
completed({iteration_limit, Result}, State) ->
    {_, Updated} = completed({tool, Result}, State),
    completed(eof, Updated);
completed({after_tool, Result, Followup}, State) ->
    {_, Updated} = completed({tool, Result}, State),
    completed(Followup, Updated);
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
complete_stream(
    {compacted, Value, Unthreaded, Sent},
    #{stream_turn := #{pending_count := Count}, data := #{pending := Pending}} = State
) ->
    {Reply, #{data := Updated} = Next} =
        completed({compacted, Value, Unthreaded, Sent}, State#{stream_turn := undefined}),
    Rest = maps:get(pending, Updated) ++ lists:nthtail(Count, Pending),
    {Reply, Next#{data := Updated#{pending := Rest, manually_appended := Rest =/= []}}};
complete_stream(Outcome, State) ->
    completed(Outcome, State#{stream_turn := undefined}).

-doc "Preserve an observed unconfirmed cleanup when a runner accepts cancellation.".
-spec cancelled_completion(completion()) -> error_result().
cancelled_completion({tool, {error, #{cleanup := Cleanup}}}) ->
    {error, #{reason => cancelled, cleanup => Cleanup}};
cancelled_completion({iteration_limit, {error, #{cleanup := Cleanup}}}) ->
    {error, #{reason => cancelled, cleanup => Cleanup}};
cancelled_completion({after_tool, _, Followup}) ->
    cancelled_completion(Followup);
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
do_action(next, #{iterations := Count, limit := Limit} = Data, Context) when
    is_integer(Limit), Count >= Limit
->
    finish_at_iteration_limit(Data, Context);
do_action(next, #{compaction := Config, last := undefined} = Data, Context) when
    Config =/= undefined
->
    compaction_exchange(Data, Context);
do_action(next, #{last := undefined, pending := Pending} = Data, Context) ->
    exchange(Pending, Data, Context);
do_action(next, #{last := #{message := Message}, pending := Pending} = Data, Context) ->
    case maps:get(<<"stop_reason">>, Message, null) of
        <<"pause_turn">> -> exchange(Pending, Data, Context);
        <<"compaction">> -> exchange(Pending, Data, Context);
        <<"tool_use">> -> after_tool_use(Pending, Data, Context);
        _ -> compact_after_final(Data, Context)
    end.

-doc "Finish the observed tool turn once without sending another request after the turn budget is spent.".
-spec finish_at_iteration_limit(message_context(), anthropic_tool:context()) -> completion().
finish_at_iteration_limit(
    #{last := #{message := #{<<"stop_reason">> := <<"tool_use">>}}, manually_appended := false} =
        Data,
    Context
) ->
    {iteration_limit, generate(Data, Context)};
finish_at_iteration_limit(_, _) ->
    eof.

-doc "Validate scheduled compaction and reject incompatible server-side compaction edits before I/O.".
-spec schedule_compaction(compaction() | null, anthropic_client_beta_messages:create_params()) ->
    {ok, compaction()} | error_result().
schedule_compaction(Config, Params) ->
    Context = maps:get(context_management, Params, #{}),
    Edits =
        case Context of
            Map when is_map(Map) -> maps:get(edits, Map, maps:get(<<"edits">>, Map, []));
            _ -> []
        end,
    case is_list(Edits) andalso lists:any(fun compacts_context/1, Edits) of
        true -> {error, conflicting_compaction_edit};
        false -> validate_compaction(Config)
    end.

-doc "Identify server-side compaction edits by their discriminator in either supported key form.".
-spec compacts_context(json:encode_value()) -> boolean().
compacts_context(#{type := <<"compact_", _/binary>>}) -> true;
compacts_context(#{<<"type">> := <<"compact_", _/binary>>}) -> true;
compacts_context(_) -> false.

-doc "Use the public schema to validate explicitly supplied summary instructions.".
-spec validate_compaction(compaction() | null) -> {ok, compaction()} | error_result().
validate_compaction(null) ->
    {ok, #{type => <<"summarize">>}};
validate_compaction(Config) ->
    case
        anthropic_serialization:serialize(<<"BetaCompactionConfigParam">>, Config, #{
            location => body
        })
    of
        {ok, _} -> {ok, Config};
        {error, _} -> {error, invalid_compaction}
    end.

-doc "Compact a finished turn with no unanswered tool calls, preserving the last reply when summary is empty.".
-spec compact_after_final(message_context(), anthropic_tool:context()) -> completion().
compact_after_final(#{compaction := undefined}, _) ->
    eof;
compact_after_final(#{last := #{message := Message}, manually_appended := false} = Data, Context) ->
    Content = maps:get(<<"content">>, Message, []),
    case is_list(Content) andalso lists:any(fun is_tool_use/1, Content) of
        true -> eof;
        false -> compaction_exchange(Data, Context)
    end;
compact_after_final(Data, Context) ->
    compaction_exchange(Data, Context).

-doc "Recognize a tool call that a final turn left unanswered.".
-spec is_tool_use(json:decode_value()) -> boolean().
is_tool_use(#{<<"type">> := <<"tool_use">>}) -> true;
is_tool_use(_) -> false.

-doc "Perform scheduled compaction only after tool results have been staged.".
-spec continue_with_tools([message()], message_context(), anthropic_tool:context()) -> completion().
continue_with_tools(Pending, #{compaction := undefined} = Data, Context) ->
    exchange(Pending, Data, Context);
continue_with_tools(Pending, Data, Context) ->
    compaction_exchange(Data#{pending := Pending}, Context).

-doc "Use the existing turn pipeline with the complete history and no reply-only options.".
-spec compaction_exchange(message_context(), anthropic_tool:context()) -> completion().
compaction_exchange(#{pending := Pending} = Data, Context) ->
    case exchange([], compaction_view(Data), Context) of
        {turn, Value, Update} -> {compacted, Value, turn_unthreaded(Update), Pending};
        {open, Open} -> {open, fun() -> wrap_compaction_stream(Open(), Pending) end};
        Other -> Other
    end.

-doc "Construct an independent summary request with the existing Client and history.".
-spec compaction_view(message_context()) -> message_context().
compaction_view(#{params := Params, request := Request, compaction := Config} = Data) ->
    {History, Threading} = compaction_history(Data),
    {Staged, _} = inline_changes(maps:get(pending, Data), Data),
    Trimmed = summary_params(Params),
    Seed = Trimmed#{messages := History ++ Staged, compaction => Config},
    Thread =
        case Threading of
            true ->
                {ok, New} = anthropic_message_thread:new(maps:get(client, Data), Seed, #{
                    unsupported_request_behavior => continue_unthreaded
                }),
                New;
            false ->
                off
        end,
    Data#{
        params := Seed,
        thread := Thread,
        request := maps:remove(output_format, Request),
        changes := []
    }.

-doc "Read the full history from the active immutable thread or the unthreaded runner.".
-spec compaction_history(message_context()) -> {[message()], boolean()}.
compaction_history(#{thread := off, params := #{messages := History}}) ->
    {History, false};
compaction_history(#{thread := Thread}) ->
    #{messages := History, threading := Enabled} = anthropic_message_thread:state(Thread),
    {History, Enabled}.

-doc "Remove reply-shaping options from a summary request without changing the original runner parameters.".
-spec summary_params(anthropic_client_beta_messages:create_params()) ->
    anthropic_client_beta_messages:create_params().
summary_params(Params) ->
    Base = maps:without([context_management, stop_sequences], Params),
    Options =
        case maps:get(tool_choice, Base, omit) of
            #{type := Type} when Type =:= <<"tool">>; Type =:= <<"any">> ->
                maps:remove(tool_choice, Base);
            #{<<"type">> := Type} when Type =:= <<"tool">>; Type =:= <<"any">> ->
                maps:remove(tool_choice, Base);
            _ ->
                Base
        end,
    trim_fallback_formats(trim_output_format(Options)).

-doc "Preserve output configuration fields unrelated to format.".
-spec trim_output_format(Params) -> Params when Params :: map().
trim_output_format(#{output_config := Format} = Params) when is_map(Format) ->
    Params#{output_config := maps:without([format, <<"format">>], Format)};
trim_output_format(#{<<"output_config">> := Format} = Params) when is_map(Format) ->
    Params#{<<"output_config">> := maps:without([format, <<"format">>], Format)};
trim_output_format(Params) ->
    Params.

-doc "Apply the same output-format omission to each configured fallback model.".
-spec trim_fallback_formats(anthropic_client_beta_messages:create_params()) ->
    anthropic_client_beta_messages:create_params().
trim_fallback_formats(#{fallbacks := Fallbacks} = Params) when is_list(Fallbacks) ->
    Params#{fallbacks := [trim_output_format(Fallback) || Fallback <- Fallbacks]};
trim_fallback_formats(Params) ->
    Params.

-doc "Keep normal stream ownership and label its finalizer as a compaction completion.".
-spec wrap_compaction_stream({ok, stream_turn()} | error_result(), [message()]) ->
    {ok, stream_turn()} | error_result().
wrap_compaction_stream({ok, #{finish := Finish} = Turn}, Pending) ->
    {ok, Turn#{
        compacting => true,
        finish := fun(Cursor) ->
            case Finish(Cursor) of
                {turn, Value, Update} -> {compacted, Value, turn_unthreaded(Update), Pending};
                Other -> Other
            end
        end
    }};
wrap_compaction_stream({error, _} = Error, _) ->
    Error.

-doc "Observe whether the summary request lost server-side threading.".
-spec turn_unthreaded(update()) -> boolean().
turn_unthreaded(#{thread := off}) ->
    true;
turn_unthreaded(#{thread := Thread}) ->
    not maps:get(threading, anthropic_message_thread:state(Thread)).

-doc "Replace compacted history only when the server returned an actual summary.".
-spec record_compaction(parsed(), boolean(), [message()], message_context()) -> message_context().
record_compaction(Value, Unthreaded, Sent, #{params := Params, thread := Thread} = Data) ->
    Reset = Data#{compaction := undefined},
    case has_summary(Value) of
        true ->
            #{message := #{<<"content">> := Content}} = Value,
            Updated = Params#{messages := [#{role => <<"assistant">>, content => Content}]},
            NextThread =
                case {Thread, Unthreaded} of
                    {_, true} -> off;
                    {off, _} -> off;
                    _ -> anthropic_message_thread:replace_params(Thread, Updated)
                end,
            Reset#{
                params := Updated,
                thread := NextThread,
                pending := [],
                changes := [],
                last := Value,
                cached := undefined,
                manually_appended := false
            };
        false ->
            restore_after_compaction(
                Reset#{pending := Sent, manually_appended := Sent =/= []}, Unthreaded
            )
    end.

-doc "Retain the ordinary history when a no-summary response disables threading.".
-spec restore_after_compaction(message_context(), boolean()) -> message_context().
restore_after_compaction(#{thread := off} = Data, _) ->
    Data;
restore_after_compaction(#{params := Params, thread := Thread} = Data, true) ->
    #{messages := History} = anthropic_message_thread:state(Thread),
    Data#{thread := off, params := Params#{messages := History}};
restore_after_compaction(Data, false) ->
    Data.

-doc "Distinguish successful summaries from null or empty compaction content.".
-spec has_summary(parsed()) -> boolean().
has_summary(#{message := #{<<"content">> := Blocks}}) when is_list(Blocks) ->
    lists:any(
        fun
            (#{<<"type">> := <<"compaction">>, <<"content">> := Content}) ->
                is_binary(Content) andalso byte_size(Content) > 0;
            (_) ->
                false
        end,
        Blocks
    );
has_summary(_) ->
    false.

-doc "A summary after a final turn yields once, then the original runner ends.".
-spec terminal_turn(message_context()) -> boolean().
terminal_turn(#{last := undefined}) ->
    false;
terminal_turn(#{last := #{message := Message}}) ->
    not lists:member(
        maps:get(<<"stop_reason">>, Message, null),
        [<<"pause_turn">>, <<"compaction">>, <<"tool_use">>]
    ).

-doc "Do not dispatch local calls when the caller has provided a replacement Message.".
-spec after_tool_use([message()], message_context(), anthropic_tool:context()) -> completion().
after_tool_use(Pending, #{manually_appended := true} = Data, Context) ->
    continue_with_tools(Pending, Data, Context);
after_tool_use(Pending, Data, Context) ->
    case generate(Data, Context) of
        {ok, Tools} = Result ->
            {after_tool, Result, continue_with_tools([Tools | Pending], Data, Context)};
        none ->
            eof;
        {error, _} = Error ->
            Error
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
