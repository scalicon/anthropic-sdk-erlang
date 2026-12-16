%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_tool).

-moduledoc """
Runnable tool definitions and result conversion shared by beta workflows.
The tool boundary receives a call, deadline and cancellation reference.
Ordinary tool failures are reported as tool results using the original ID.
""".

-export([new/2, wire/1, name/1, registry/1, result/3, message_result/3]).
-export([message_result/4]).
-export([builtin/2]).
-export([observed_call/1]).
-export([close_callback/1]).
-export([factory/2, close/1]).
-export_type([
    tool/0, definition/0, call/0, context/0, execution/0, block/0, candidate/0, registry/0, result/0
]).

-type json_object() :: #{binary() => json:decode_value()}.
-type wire_definition() :: #{binary() | atom() => json:encode_value()}.
-type definition() :: #{
    name := binary(),
    input_schema := json_object(),
    description => binary(),
    input_descriptor => anthropic_schema:descriptor_id(),
    on_close => close_callback(),
    defer_loading => boolean(),
    cache_control => json_object() | null,
    allowed_callers => [binary()],
    eager_input_streaming => boolean(),
    input_examples => [json_object()],
    strict => boolean()
}.
-type builtin_definition() ::
    #{name := binary(), type := binary(), cache_control => json_object() | null}
    | #{
        mcp_server_name := binary(),
        type := binary(),
        name => binary(),
        cache_control => json_object() | null,
        configs => json_object() | null,
        default_config => json_object() | null
    }.
-type call() :: #{
    id := binary(),
    name := binary(),
    input := json_object(),
    toolset_name => binary(),
    tool_use => json_object()
}.
-type context() :: #{ref := reference(), deadline := integer() | infinity}.
-type text() :: binary() | [anthropic_beta_toolset:content()].
-type execution() :: {ok, text()} | {error, {tool_error, text()} | atom()}.
-type callback() :: fun((call(), context()) -> execution()).
-type close_callback() :: fun((context()) -> ok).
-opaque tool() :: #{
    definition := definition() | builtin_definition(),
    execute := callback(),
    input_descriptor => anthropic_schema:descriptor_id(),
    on_close => close_callback(),
    factory => anthropic_tool_factory:handle()
}.
-type candidate() :: runnable() | wire_definition().
-type runnable() :: tool() | anthropic_mcp:runnable_tool() | anthropic_beta_toolset:toolset().
-type block() :: #{
    type := tool_result,
    tool_use_id := binary(),
    content := text(),
    is_error => true,
    toolset_name => binary()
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
-type workflow_failure() :: interruption() | anthropic_beta_toolset:usage_error().
-type result() :: {ok, block()} | {error, workflow_failure()}.
-type registry() :: #{
    binary() => tool() | anthropic_mcp:runnable_tool(),
    browser => anthropic_beta_toolset:toolset(),
    computer => anthropic_beta_toolset:toolset()
}.
-type user_message() :: #{role := binary(), content := [block(), ...]}.

-doc "Build a callable tool with a named JSON schema. A null cache option is omitted from its definition.".
-spec new(definition(), callback()) -> {ok, tool()} | {error, invalid_tool}.
new(#{name := Name, input_schema := Schema} = Definition, Execute) when
    is_binary(Name), byte_size(Name) > 0, is_map(Schema), is_function(Execute, 2)
->
    LocalFields = [input_descriptor, on_close],
    Wire = wire_function_options(maps:without(LocalFields, Definition)),
    case valid_definition_options(Definition) of
        true ->
            {ok,
                maps:merge(
                    maps:with(LocalFields, Definition),
                    #{definition => Wire, execute => Execute}
                )};
        false ->
            {error, invalid_tool}
    end;
new(_, _) ->
    {error, invalid_tool}.

-doc "Create a function tool whose resource is acquired once on first use and released by its owner or Session.".
-spec factory(definition(), anthropic_tool_factory:callbacks()) ->
    {ok, tool()} | {error, invalid_tool}.
factory(Definition, Callbacks) ->
    case new(Definition, fun(_, _) -> {error, invalid_tool} end) of
        {ok, Tool} ->
            case anthropic_tool_factory:start(Callbacks) of
                {ok, Factory} ->
                    FactoryTool = Tool#{
                        execute := fun(Call, Context) ->
                            anthropic_tool_factory:execute(Factory, Call, Context)
                        end,
                        factory => Factory,
                        on_close => fun(Context) ->
                            ok = anthropic_tool_factory:close(Factory, Context)
                        end
                    },
                    {ok,
                        case maps:get(ownership, Callbacks, owned) of
                            borrowed -> maps:remove(on_close, FactoryTool);
                            owned -> FactoryTool
                        end};
                {error, invalid_tool} = Error ->
                    Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Release an explicitly owned function tool. Tools without a close callback remain borrowed.".
-spec close(tool()) -> ok | {error, atom()}.
close(#{factory := Factory}) ->
    anthropic_tool_factory:close(
        Factory, #{ref => make_ref(), deadline => erlang:monotonic_time(millisecond) + 5000}
    );
close(#{on_close := Close}) ->
    Deadline = erlang:monotonic_time(millisecond) + 5000,
    Ref = make_ref(),
    case
        anthropic_callback:run(Ref, Deadline, fun() ->
            Close(#{ref => Ref, deadline => Deadline})
        end)
    of
        {ok, ok} -> ok;
        {error, timeout} -> {error, timeout};
        _ -> {error, callback_failed}
    end;
close(_) ->
    ok.

-doc "Match function decorator omission of null cache control while retaining explicit false options.".
-spec wire_function_options(definition()) -> definition().
wire_function_options(#{cache_control := null} = Definition) ->
    maps:remove(cache_control, Definition);
wire_function_options(Definition) ->
    Definition.

-doc "Validate optional wire fields and the separate local input descriptor before registering a function.".
-spec valid_definition_options(definition()) -> boolean().
valid_definition_options(Definition) ->
    lists:all(
        fun
            ({Key, Value}) when
                Key =:= defer_loading; Key =:= eager_input_streaming; Key =:= strict
            ->
                is_boolean(Value);
            ({description, Value}) ->
                is_binary(Value);
            ({input_examples, Values}) when is_list(Values) -> lists:all(fun is_map/1, Values);
            ({allowed_callers, Values}) when is_list(Values) ->
                lists:all(fun allowed_caller/1, Values);
            ({cache_control, null}) ->
                true;
            ({cache_control, Value}) ->
                case
                    anthropic_serialization:serialize(
                        <<"BetaCacheControlEphemeralParam">>, Value, #{location => body}
                    )
                of
                    {ok, _} -> true;
                    {error, _} -> false
                end;
            ({input_descriptor, Id}) when is_binary(Id) ->
                case anthropic_schema:descriptor(Id) of
                    {ok, _} -> true;
                    {error, _} -> false
                end;
            ({on_close, Close}) ->
                is_function(Close, 1);
            ({Key, _}) ->
                Key =:= name orelse Key =:= input_schema
        end,
        maps:to_list(Definition)
    ).

-doc "Accept the pinned built-in caller identifiers without creating atoms from wire names.".
-spec allowed_caller(binary()) -> boolean().
allowed_caller(Value) ->
    lists:member(Value, [
        <<"direct">>,
        <<"code_execution_20250825">>,
        <<"code_execution_20260120">>,
        <<"code_execution_20260521">>
    ]).

-doc "Attach a local callback to the supplied built-in wire definition.".
-spec builtin(builtin_definition(), callback()) -> tool().
builtin(Definition, Execute) ->
    #{definition => Definition, execute => Execute}.

-doc "Return an explicitly supplied Session cleanup hook. Other tool instances remain borrowed.".
-spec close_callback(candidate()) -> [close_callback()].
close_callback(#{execute := _, on_close := Close}) when is_function(Close, 1) -> [Close];
close_callback(_) -> [].

-doc "Return the supplied wire tool definition without invoking a callable.".
-spec wire(candidate()) -> wire_definition().
wire(#{definition := Definition, execute := _}) ->
    Definition;
wire(#{session := _} = Tool) ->
    anthropic_mcp:definition(Tool);
wire(#{toolset_family := _} = Toolset) ->
    [Definition] = anthropic_beta_toolset:tools(Toolset),
    Definition;
wire(Definition) ->
    Definition.

-doc "Return the callable identity. An MCP-backed built-in uses its server name.".
-spec name(candidate()) -> binary() | undefined.
name(#{execute := _, definition := #{mcp_server_name := Server}}) when is_binary(Server) ->
    Server;
name(Tool) ->
    Definition = wire(Tool),
    case maps:get(name, Definition, maps:get(<<"name">>, Definition, undefined)) of
        Value when is_binary(Value) -> Value;
        _ -> undefined
    end.

-doc "Index callable tools in input order. The last callable for a name or toolset family wins.".
-spec registry([candidate()]) -> {ok, registry()} | {error, invalid_tool}.
registry(Tools) ->
    registry(Tools, #{}).

-doc "Record tool identity for validation while keeping wire-only definitions out of dispatch.".
-spec registry([candidate()], registry()) -> {ok, registry()} | {error, invalid_tool}.
registry([], Calls) ->
    {ok, Calls};
registry([#{toolset_family := Family} = Toolset | Rest], Calls) when
    Family =:= browser; Family =:= computer
->
    registry(Rest, Calls#{Family => Toolset});
registry([Tool | Rest], Calls) when is_map(Tool) ->
    case name(Tool) of
        Name when is_binary(Name), byte_size(Name) > 0 ->
            registry(Rest, include_tool(Name, Tool, Calls));
        undefined when not is_map_key(execute, Tool), not is_map_key(session, Tool) ->
            %% Server-side toolsets may have only a type discriminator.
            registry(Rest, Calls);
        _ ->
            {error, invalid_tool}
    end;
registry(_, _) ->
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
            case lookup(Registry, Call) of
                {ok, Tool} ->
                    identify_result(render(Id, execute(Tool, Call, Context)), Call);
                error ->
                    identify_result(
                        {ok, #{
                            type => tool_result,
                            tool_use_id => Id,
                            is_error => true,
                            content => <<"Error: Tool '", Name/binary, "' not found">>
                        }},
                        Call
                    )
            end;
        {error, timeout} ->
            interrupted(deadline, confirmed);
        {error, cancelled} ->
            interrupted(cancelled, confirmed)
    end.

-doc "Dispatch toolset members by family, so they cannot invoke a same-named plain tool.".
-spec lookup(registry(), call()) -> {ok, runnable()} | error.
lookup(Registry, #{toolset_name := <<"browser">>}) -> maps:find(browser, Registry);
lookup(Registry, #{toolset_name := <<"computer">>}) -> maps:find(computer, Registry);
lookup(_, #{toolset_name := _}) -> error;
lookup(Registry, #{name := Name}) -> maps:find(Name, Registry).

-doc "Echo the original family in both successful and failed tool results.".
-spec identify_result(result(), call()) -> result().
identify_result({ok, Block}, #{toolset_name := Family}) ->
    {ok, toolset_result_content(Block#{toolset_name => Family})};
identify_result(Result, _) ->
    Result.

-doc "Publish only text on toolset failure while preserving identity and a nonempty error body.".
-spec toolset_result_content(block()) -> block().
toolset_result_content(#{is_error := true, content := Blocks} = Block) when is_list(Blocks) ->
    case
        [
            Text#{text := bounded_error_text(Value)}
         || #{type := text, text := Value} = Text <- Blocks, Value =/= <<>>
        ]
    of
        [] -> Block#{content := <<"The tool call failed with an empty error message.">>};
        Text -> Block#{content := Text}
    end;
toolset_result_content(#{is_error := true, content := <<>>} = Block) ->
    Block#{content := <<"The tool call failed with an empty error message.">>};
toolset_result_content(Block) ->
    Block.

-doc "Limit each already repaired toolset error text block to the provider character budget.".
-spec bounded_error_text(binary()) -> binary().
bounded_error_text(Value) when byte_size(Value) =< 4096 ->
    Value;
bounded_error_text(Value) ->
    unicode:characters_to_binary(lists:sublist(unicode:characters_to_list(Value), 4096)).

-doc false.
-spec observed_call(#{binary() => json:decode_value()}) -> call().
observed_call(#{<<"id">> := Id, <<"name">> := Name, <<"input">> := Input} = Block) ->
    Call = #{id => Id, name => Name, input => Input, tool_use => Block},
    case maps:get(<<"toolset_name">>, Block, null) of
        Family when is_binary(Family) -> Call#{toolset_name => Family};
        _ -> Call
    end.

-doc "Execute observed client tool_use blocks in order and produce the next Messages user input.".
-spec message_result(registry(), anthropic_structured_output:message(), context()) ->
    {ok, user_message()} | none | {error, invalid_tool_use | workflow_failure()}.
message_result(Registry, Message, Context) ->
    message_result(Registry, Message, Context, #{}).

-doc false.
-spec message_result(registry(), anthropic_structured_output:message(), context(), #{
    binary() => block()
}) ->
    {ok, user_message()} | none | {error, invalid_tool_use | workflow_failure()}.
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
    {ok, user_message()} | none | {error, invalid_tool_use | workflow_failure()}.
collect([], _, []) ->
    none;
collect([], _, Blocks) ->
    {ok, #{role => <<"user">>, content => lists:reverse(Blocks)}};
collect(
    [
        #{<<"type">> := <<"tool_use">>, <<"id">> := Id, <<"name">> := Name, <<"input">> := Input} =
            ToolUse
        | Rest
    ],
    #{registry := Registry, context := Context, cached := Cached} = Collection,
    Blocks
) when is_binary(Id), is_binary(Name), is_map(Input) ->
    case maps:find(Id, Cached) of
        {ok, Block} ->
            collect(Rest, Collection, [Block | Blocks]);
        error ->
            case result(Registry, observed_call(ToolUse), Context) of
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
        | anthropic_beta_toolset:usage_error()
        | {protocol_error, integer()}
        | #{reason := interrupted(), cleanup := cleanup()}}.
execute(#{input_descriptor := Descriptor} = Tool, #{input := Input} = Call, Context) ->
    case anthropic_serialization:serialize(Descriptor, Input, #{location => body}) of
        {ok, Projected} when is_map(Projected) ->
            execute(maps:remove(input_descriptor, Tool), Call#{input := Projected}, Context);
        _ ->
            {error, {tool_error, <<"Invalid arguments for tool">>}}
    end;
execute(#{execute := Execute}, Call, #{ref := Ref, deadline := Deadline} = Context) ->
    case anthropic_callback:run(Ref, Deadline, fun() -> Execute(Call, Context) end) of
        {ok, Outcome} -> Outcome;
        {error, timeout} -> interrupted(deadline, confirmed);
        {error, cancelled} -> interrupted(cancelled, confirmed);
        {error, callback_failed} -> {error, callback_failed}
    end;
execute(#{session := _} = Tool, #{input := Input}, #{ref := Ref, deadline := Deadline}) ->
    anthropic_mcp:call_tool(Tool, Input, #{cancel_ref => Ref, deadline => Deadline});
execute(#{toolset_family := _} = Toolset, Call, Context) ->
    case anthropic_beta_toolset:execute(Toolset, Call, Context) of
        {error, closed} -> {error, {toolset_usage, closed}};
        Outcome -> Outcome
    end.

-doc "Build the wire result and preserve safe custom tool errors or a tagged workflow interruption.".
-spec render(binary(), term()) -> result().
render(Id, {ok, Content}) when is_binary(Content); is_list(Content) ->
    {ok, #{type => tool_result, tool_use_id => Id, content => valid_tool_text(Content)}};
render(Id, {error, {tool_error, Content}}) when is_binary(Content); is_list(Content) ->
    {ok, #{
        type => tool_result,
        tool_use_id => Id,
        content => valid_tool_text(Content),
        is_error => true
    }};
render(_, {error, #{reason := Reason, cleanup := Cleanup}}) when
    Reason =:= cancelled; Reason =:= deadline
->
    interrupted(Reason, Cleanup);
render(_, {error, deadline}) ->
    interrupted(deadline, confirmed);
render(_, {error, cancelled}) ->
    interrupted(cancelled, confirmed);
render(_, {error, {toolset_usage, _}} = Error) ->
    Error;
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

-doc "Repair malformed UTF-8 in tool text without truncating or reordering content blocks.".
-spec valid_tool_text(text()) -> text().
valid_tool_text(Text) when is_binary(Text) ->
    repair_utf8(Text, []);
valid_tool_text(Blocks) ->
    lists:map(
        fun
            (#{type := text, text := Value} = Block) when is_binary(Value) ->
                Block#{text := repair_utf8(Value, [])};
            (Block) ->
                Block
        end,
        Blocks
    ).

-doc "Replace invalid bytes and an incomplete trailing sequence with U+FFFD.".
-spec repair_utf8(binary(), [binary()]) -> binary().
repair_utf8(Text, Prefixes) ->
    Replacement = <<16#fffd/utf8>>,
    case unicode:characters_to_binary(Text, utf8, utf8) of
        Valid when is_binary(Valid), Prefixes =:= [] ->
            Valid;
        Valid when is_binary(Valid) ->
            iolist_to_binary(lists:reverse([Valid | Prefixes]));
        {incomplete, Valid, _} ->
            iolist_to_binary(lists:reverse([Replacement, Valid | Prefixes]));
        {error, Valid, <<_, Rest/binary>>} ->
            repair_utf8(Rest, [Replacement, Valid | Prefixes])
    end.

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
