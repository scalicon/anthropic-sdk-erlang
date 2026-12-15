%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT

-module(anthropic_tool).

-moduledoc """
Runnable tool definitions and result conversion shared by beta workflows.
The tool boundary receives a call, deadline and cancellation reference.
Ordinary tool failures are reported as tool results using the original ID.
""".

-export([new/2, wire/1, name/1, registry/1, result/3, message_result/3]).
-export([message_result/4]).
-export_type([
    tool/0, definition/0, call/0, context/0, execution/0, block/0, candidate/0, registry/0
]).

-type json_object() :: #{binary() => json:decode_value()}.
-type wire_definition() :: #{binary() | atom() => json:encode_value()}.
-type definition() :: #{name := binary(), input_schema := json_object(), description => binary()}.
-type call() :: #{id := binary(), name := binary(), input := json_object()}.
-type context() :: #{ref := reference(), deadline := integer() | infinity}.
-type text() :: binary() | [anthropic_mcp:projected_content()].
-type execution() :: {ok, text()} | {error, {tool_error, text()} | atom()}.
-type callback() :: fun((call(), context()) -> execution()).
-opaque tool() :: #{definition := definition(), execute := callback()}.
-type candidate() :: tool() | anthropic_mcp:runnable_tool() | wire_definition().
-type runnable() :: tool() | anthropic_mcp:runnable_tool().
-type block() :: #{
    type := tool_result, tool_use_id := binary(), content := text(), is_error => true
}.
-type interrupted() :: cancelled | deadline.
-type cleanup() :: confirmed | unconfirmed.
-type interruption() :: #{reason := interrupted(), cleanup := cleanup()}.
-type tool_failure() ::
    atom()
    | anthropic_mcp:mcp_error()
    | {tool_error, text()}
    | {protocol_error, integer()}
    | interruption().
-type result() :: {ok, block()} | {error, interruption()}.
-type registry() :: #{binary() => runnable()}.
-type user_message() :: #{role := binary(), content := [block(), ...]}.

-doc "Build a local callable tool with a named JSON input schema.".
-spec new(definition(), callback()) -> {ok, tool()} | {error, invalid_tool}.
new(#{name := Name, input_schema := Schema} = Definition, Execute) when
    is_binary(Name), byte_size(Name) > 0, is_map(Schema), is_function(Execute, 2)
->
    {ok, #{definition => Definition, execute => Execute}};
new(_, _) ->
    {error, invalid_tool}.

-doc "Return the supplied wire tool definition without invoking a callable.".
-spec wire(candidate()) -> wire_definition().
wire(#{definition := Definition, execute := _}) ->
    Definition;
wire(#{session := _} = Tool) ->
    anthropic_mcp:definition(Tool);
wire(Definition) ->
    Definition.

-doc false.
-spec name(candidate()) -> binary() | undefined.
name(Tool) ->
    Definition = wire(Tool),
    case maps:get(name, Definition, maps:get(<<"name">>, Definition, undefined)) of
        Value when is_binary(Value) -> Value;
        _ -> undefined
    end.

-doc "Index callable tools and reject duplicate tool names before network I/O.".
-spec registry([candidate()]) ->
    {ok, registry()} | {error, invalid_tool | {duplicate_tool, binary()}}.
registry(Tools) ->
    registry(Tools, #{}, #{}).

-doc "Record tool identity for validation while keeping wire-only definitions out of dispatch.".
-spec registry([candidate()], #{binary() => true}, registry()) ->
    {ok, registry()} | {error, invalid_tool | {duplicate_tool, binary()}}.
registry([], _, Calls) ->
    {ok, Calls};
registry([Tool | Rest], Seen, Calls) when is_map(Tool) ->
    Definition = wire(Tool),
    case maps:get(name, Definition, maps:get(<<"name">>, Definition, undefined)) of
        Name when is_binary(Name), byte_size(Name) > 0 ->
            case maps:is_key(Name, Seen) of
                true -> {error, {duplicate_tool, Name}};
                false -> registry(Rest, Seen#{Name => true}, include_tool(Name, Tool, Calls))
            end;
        undefined when not is_map_key(execute, Tool), not is_map_key(session, Tool) ->
            %% Server-side toolsets may have only a type discriminator.
            registry(Rest, Seen, Calls);
        _ ->
            {error, invalid_tool}
    end;
registry(_, _, _) ->
    {error, invalid_tool}.

-doc "Include only definitions that have an SDK callable or a borrowed MCP adapter.".
-spec include_tool(binary(), candidate(), registry()) -> registry().
include_tool(Name, #{execute := _} = Tool, Calls) -> Calls#{Name => Tool};
include_tool(Name, #{session := _} = Tool, Calls) -> Calls#{Name => Tool};
include_tool(_, _, Calls) -> Calls.

-doc "Invoke one tool and return a native block. Cancellation and deadline remain runner outcomes.".
-spec result(registry(), call(), context()) -> result().
result(Registry, #{name := Name, id := Id} = Call, #{ref := Ref, deadline := Deadline} = Context) ->
    case anthropic_callback:check(Ref, Deadline) of
        ok ->
            case maps:find(Name, Registry) of
                {ok, Tool} ->
                    render(Id, execute(Tool, Call, Context));
                error ->
                    {ok, #{
                        type => tool_result,
                        tool_use_id => Id,
                        is_error => true,
                        content => <<"Error: Tool '", Name/binary, "' not found">>
                    }}
            end;
        {error, timeout} ->
            interrupted(deadline, confirmed);
        {error, cancelled} ->
            interrupted(cancelled, confirmed)
    end.

-doc "Execute observed client tool_use blocks in order and produce the next Messages user input.".
-spec message_result(registry(), anthropic_structured_output:message(), context()) ->
    {ok, user_message()} | none | {error, invalid_tool_use | interruption()}.
message_result(Registry, Message, Context) ->
    message_result(Registry, Message, Context, #{}).

-doc false.
-spec message_result(registry(), anthropic_structured_output:message(), context(), #{
    binary() => block()
}) ->
    {ok, user_message()} | none | {error, invalid_tool_use | interruption()}.
message_result(Registry, Message, Context, Cached) ->
    case maps:get(<<"content">>, Message, []) of
        Content when is_list(Content) ->
            collect(Content, #{registry => Registry, context => Context, cached => Cached}, []);
        _ ->
            none
    end.

-doc "Keep actual tool_use IDs, skip non-client blocks and stop collecting when the workflow is cancelled.".
-type collection() :: #{
    registry := registry(), context := context(), cached := #{binary() => block()}
}.

-spec collect([json:decode_value()], collection(), [block()]) ->
    {ok, user_message()} | none | {error, invalid_tool_use | interruption()}.
collect([], _, []) ->
    none;
collect([], _, Blocks) ->
    {ok, #{role => <<"user">>, content => lists:reverse(Blocks)}};
collect(
    [
        #{<<"type">> := <<"tool_use">>, <<"id">> := Id, <<"name">> := Name, <<"input">> := Input}
        | Rest
    ],
    #{registry := Registry, context := Context, cached := Cached} = Collection,
    Blocks
) when is_binary(Id), is_binary(Name), is_map(Input) ->
    case maps:find(Id, Cached) of
        {ok, Block} ->
            collect(Rest, Collection, [Block | Blocks]);
        error ->
            case result(Registry, #{id => Id, name => Name, input => Input}, Context) of
                {ok, Block} -> collect(Rest, Collection, [Block | Blocks]);
                {error, _} = Error -> Error
            end
    end;
collect([#{<<"type">> := <<"tool_use">>} | _], _, _) ->
    {error, invalid_tool_use};
collect([_ | Rest], Collection, Blocks) ->
    collect(Rest, Collection, Blocks).

-doc "Enforce the workflow budget during local callbacks and keep borrowed MCP cleanup observable.".
-spec execute(runnable(), call(), context()) ->
    execution()
    | {error,
        anthropic_mcp:mcp_error()
        | {protocol_error, integer()}
        | #{reason := interrupted(), cleanup := cleanup()}}.
execute(#{execute := Execute}, Call, #{ref := Ref, deadline := Deadline} = Context) ->
    case anthropic_callback:run(Ref, Deadline, fun() -> Execute(Call, Context) end) of
        {ok, Outcome} -> Outcome;
        {error, timeout} -> interrupted(deadline, confirmed);
        {error, cancelled} -> interrupted(cancelled, confirmed);
        {error, callback_failed} -> {error, callback_failed}
    end;
execute(#{session := _} = Tool, #{input := Input}, #{ref := Ref, deadline := Deadline}) ->
    anthropic_mcp:call_tool(Tool, Input, #{cancel_ref => Ref, deadline => Deadline}).

-doc "Build the wire result and preserve safe custom tool errors or a tagged workflow interruption.".
-spec render(binary(), term()) -> result().
render(Id, {ok, Content}) when is_binary(Content); is_list(Content) ->
    {ok, #{type => tool_result, tool_use_id => Id, content => Content}};
render(Id, {error, {tool_error, Content}}) when is_binary(Content); is_list(Content) ->
    {ok, #{type => tool_result, tool_use_id => Id, content => Content, is_error => true}};
render(_, {error, #{reason := Reason, cleanup := Cleanup}}) when
    Reason =:= cancelled; Reason =:= deadline
->
    interrupted(Reason, Cleanup);
render(_, {error, deadline}) ->
    interrupted(deadline, confirmed);
render(Id, {error, Reason}) ->
    {ok, #{
        type => tool_result, tool_use_id => Id, content => error_content(Reason), is_error => true
    }};
render(Id, _) ->
    {ok, #{
        type => tool_result,
        tool_use_id => Id,
        content => <<"Error: Invalid tool result">>,
        is_error => true
    }}.

-doc "Describe ordinary failures without including exception arguments or provider response payloads.".
-spec error_content(tool_failure()) -> binary().
error_content({protocol_error, Code}) when is_integer(Code) ->
    <<"Error: MCP protocol error ", (integer_to_binary(Code))/binary>>;
error_content({unsupported_mcp_value, _}) ->
    <<"Error: Unsupported MCP value">>;
error_content({invalid_mcp_value, _}) ->
    <<"Error: Invalid MCP value">>;
error_content(callback_failed) ->
    <<"Error: Tool callback failed">>;
error_content(_) ->
    <<"Error: Tool invocation failed">>.

-doc "Return a workflow interruption with a separate local cleanup outcome.".
-spec interrupted(interrupted(), cleanup()) ->
    {error, #{reason := interrupted(), cleanup := cleanup()}}.
interrupted(Reason, Cleanup) ->
    {error, #{reason => Reason, cleanup => Cleanup}}.
