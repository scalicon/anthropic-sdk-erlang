%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_memory_tool).

-moduledoc """
Build the beta memory tool from application handlers. The handlers receive
validated commands and the current tool context. The application owns any
storage used by its handlers.
""".

-export([new/2, clear/2]).
-export_type([handlers/0, options/0, command/0]).

-type view() :: #{command := view, path := binary(), view_range => [integer()] | null}.
-type create() :: #{command := create, path := binary(), file_text := binary()}.
-type replace() :: #{
    command := str_replace, path := binary(), old_str := binary(), new_str := binary()
}.
-type insert() :: #{
    command := insert, path := binary(), insert_line := integer(), insert_text := binary()
}.
-type delete() :: #{command := delete, path := binary()}.
-type rename() :: #{command := rename, old_path := binary(), new_path := binary()}.
-type command() :: view() | create() | replace() | insert() | delete() | rename().
-type handler(Command) :: fun((Command, anthropic_tool:context()) -> anthropic_tool:execution()).
-type handlers() :: #{
    view := handler(view()),
    create := handler(create()),
    str_replace := handler(replace()),
    insert := handler(insert()),
    delete := handler(delete()),
    rename := handler(rename()),
    clear => fun((anthropic_tool:context()) -> anthropic_tool:execution())
}.
-type options() :: #{cache_control => #{binary() => json:decode_value()} | null}.

-doc "Create a runnable memory tool without side effects. Omit a null or missing cache control from the wire definition.".
-spec new(handlers(), options()) -> {ok, anthropic_tool:tool()} | {error, invalid_memory_tool}.
new(Handlers, Options) when is_map(Handlers), is_map(Options) ->
    Base = #{name => <<"memory">>, type => <<"memory_20250818">>},
    Definition =
        case maps:get(cache_control, Options, null) of
            null -> Base;
            Cache -> Base#{cache_control => Cache}
        end,
    case valid_handlers(Handlers) andalso maps:keys(Options) -- [cache_control] =:= [] of
        true ->
            case
                anthropic_serialization:serialize(
                    <<"BetaMemoryTool20250818Param">>, Definition, #{location => body}
                )
            of
                {ok, _} ->
                    {ok,
                        anthropic_tool:builtin(Definition, fun(#{input := Input}, Context) ->
                            dispatch(Input, Context, Handlers)
                        end)};
                {error, _} ->
                    {error, invalid_memory_tool}
            end;
        false ->
            {error, invalid_memory_tool}
    end;
new(_, _) ->
    {error, invalid_memory_tool}.

-doc "Call the optional application operation for explicitly clearing its memory data.".
-spec clear(handlers(), anthropic_tool:context()) -> anthropic_tool:execution().
clear(#{clear := Clear}, #{ref := Ref, deadline := Deadline} = Context) ->
    case anthropic_callback:run(Ref, Deadline, fun() -> Clear(Context) end) of
        {ok, Result} -> Result;
        {error, _} = Error -> Error
    end;
clear(_, _) ->
    {error, clear_not_supported}.

-doc "Require the six protocol command handlers and validate the optional administrative callback.".
-spec valid_handlers(handlers()) -> boolean().
valid_handlers(Handlers) ->
    Names = [view, create, str_replace, insert, delete, rename],
    lists:all(fun(Name) -> is_function(maps:get(Name, Handlers, undefined), 2) end, Names) andalso
        maps:keys(Handlers) -- [clear | Names] =:= [] andalso
        case maps:find(clear, Handlers) of
            {ok, Clear} -> is_function(Clear, 1);
            error -> true
        end.

-doc "Project a command through its descriptor before selecting the application handler.".
-spec dispatch(#{binary() => json:decode_value()}, anthropic_tool:context(), handlers()) ->
    anthropic_tool:execution().
dispatch(Input, Context, Handlers) ->
    case
        anthropic_serialization:serialize(
            <<"BetaMemoryTool20250818Command">>, Input, #{location => body, validation => tolerant}
        )
    of
        {ok, #{<<"command">> := <<"view">>, <<"path">> := Path} = Fields} when is_binary(Path) ->
            View = #{command => view, path => Path},
            view(maps:find(<<"view_range">>, Fields), View, maps:get(view, Handlers), Context);
        {ok, #{<<"command">> := <<"create">>, <<"path">> := Path, <<"file_text">> := Text}} when
            is_binary(Path), is_binary(Text)
        ->
            (maps:get(create, Handlers))(
                #{command => create, path => Path, file_text => Text}, Context
            );
        {ok, #{
            <<"command">> := <<"str_replace">>,
            <<"path">> := Path,
            <<"old_str">> := Old,
            <<"new_str">> := New
        }} when
            is_binary(Path), is_binary(Old), is_binary(New)
        ->
            (maps:get(str_replace, Handlers))(
                #{command => str_replace, path => Path, old_str => Old, new_str => New}, Context
            );
        {ok, #{
            <<"command">> := <<"insert">>,
            <<"path">> := Path,
            <<"insert_line">> := Line,
            <<"insert_text">> := Text
        }} when
            is_binary(Path), is_integer(Line), is_binary(Text)
        ->
            (maps:get(insert, Handlers))(
                #{command => insert, path => Path, insert_line => Line, insert_text => Text},
                Context
            );
        {ok, #{<<"command">> := <<"delete">>, <<"path">> := Path}} when is_binary(Path) ->
            (maps:get(delete, Handlers))(#{command => delete, path => Path}, Context);
        {ok, #{<<"command">> := <<"rename">>, <<"old_path">> := Old, <<"new_path">> := New}} when
            is_binary(Old), is_binary(New)
        ->
            (maps:get(rename, Handlers))(
                #{command => rename, old_path => Old, new_path => New}, Context
            );
        _ ->
            {error, {tool_error, <<"Invalid memory command">>}}
    end.

-doc "Keep an omitted, null or integer list range distinct at the handler boundary.".
-spec view(error | {ok, json:decode_value()}, view(), handler(view()), anthropic_tool:context()) ->
    anthropic_tool:execution().
view(error, Input, Handler, Context) ->
    Handler(Input, Context);
view({ok, null}, Input, Handler, Context) ->
    Handler(Input#{view_range => null}, Context);
view({ok, Range}, Input, Handler, Context) when is_list(Range) ->
    case lists:all(fun is_integer/1, Range) of
        true -> Handler(Input#{view_range => Range}, Context);
        false -> {error, {tool_error, <<"Invalid memory view range">>}}
    end;
view(_, _, _, _) ->
    {error, {tool_error, <<"Invalid memory view range">>}}.
