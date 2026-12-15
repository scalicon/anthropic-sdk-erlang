%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT

-module(anthropic_mcp_SUITE).

-moduledoc "Exercise MCP projections and an isolated borrowed adapter protocol.".

-export([all/0, convert_resources/1, convert_tool_results/1, borrowed_call/1, borrowed_owner_down/1]).
-export([description_presence/1]).

-doc "Return the isolated conversion cases.".
-spec all() ->
    [
        convert_resources
        | convert_tool_results
        | borrowed_call
        | borrowed_owner_down
        | description_presence,
        ...
    ].
all() ->
    [
        convert_resources,
        convert_tool_results,
        borrowed_call,
        borrowed_owner_down,
        description_presence
    ].

-doc "A beta MCP tool may send a null description, and omission has distinct presence.".
-spec description_presence(list()) -> ok.
description_presence(_) ->
    Id = <<"BetaMCPTool">>,
    Data = #{<<"name">> => <<"fixture">>, <<"input_schema">> => #{}},
    {ok, Omitted} = anthropic_model:construct(Id, Data, #{validation => strict}),
    {ok, Data} = anthropic_model:model_dump(Omitted, #{exclude_unset => true}),
    {ok, #{<<"description">> := null}} = anthropic_model:model_dump(Omitted, #{}),
    Explicit = Data#{<<"description">> => null},
    {ok, Model} = anthropic_model:construct(Id, Explicit, #{validation => strict}),
    {ok, Explicit} = anthropic_model:model_dump(Model, #{exclude_unset => true}),
    {error, {model_error, #{path := [<<"name">>], reason := invalid_type}}} =
        anthropic_model:construct(Id, Data#{<<"name">> := <<>>}, #{validation => strict}),
    ok.

-doc "Check resource selection, byte decoding, UTF-8 and unmodified media payloads.".
-spec convert_resources(list()) -> ok.
convert_resources(_) ->
    Unknown = #{
        uri => <<"file:///a/first.dat">>, mime_type => <<"unknown/type">>, blob => <<"AA==">>
    },
    Text = #{uri => <<"file:///a/t.txt">>, blob => <<"Y Q===unused">>},
    {ok, #{
        type := document, source := #{type := text, data := <<"a">>, media_type := <<"text/plain">>}
    }} =
        anthropic_mcp:mcp_resource_to_content(#{contents => [Unknown, Text]}),
    {ok, #{bytes := <<0>>, filename := <<"first.dat">>, media_type := <<"unknown/type">>}} =
        anthropic_mcp:mcp_resource_to_file(#{contents => [Unknown, Text]}),
    BadText = Text#{blob := <<"/w==">>},
    {error, {invalid_mcp_value, utf8}} =
        anthropic_mcp:mcp_resource_to_content(#{contents => [BadText, Text]}),
    {error, {invalid_mcp_value, base64}} =
        anthropic_mcp:mcp_resource_to_file(#{contents => [Text#{blob := <<"aGk">>}]}),
    Pdf = Text#{mime_type => <<"application/pdf">>, blob := <<"fixture pass-through">>},
    {ok, #{type := document, source := #{type := base64, data := <<"fixture pass-through">>}}} =
        anthropic_mcp:mcp_resource_to_content(#{contents => [Pdf]}),
    {error, {unsupported_mcp_value, empty_contents}} =
        anthropic_mcp:mcp_resource_to_file(#{contents => []}),
    ok.

-doc "Check exact blocks and ordering, structured fallback and distinct tool versus conversion errors.".
-spec convert_tool_results(list()) -> ok.
convert_tool_results(_) ->
    Text = #{type => text, text => <<"first">>},
    Image = #{type => image, data => <<"second">>, mime_type => <<"image/png">>},
    ExpectedImage = #{
        type => image,
        source => #{type => base64, data => <<"second">>, media_type => <<"image/png">>}
    },
    Result = #{content => [Text, Image], is_error => false, structured_content => #{<<"x">> => 3}},
    {ok, [Text, ExpectedImage]} = anthropic_mcp:tool_result(Result),
    {ok, <<"{\"x\":3}">>} = anthropic_mcp:tool_result(Result#{content := []}),
    {ok, <<"{}">>} = anthropic_mcp:tool_result(Result#{content := [], structured_content := #{}}),
    {error, {tool_error, [Text, ExpectedImage]}} = anthropic_mcp:tool_result(Result#{
        is_error := true
    }),
    {error, {unsupported_mcp_value, audio}} =
        anthropic_mcp:tool_result(Result#{is_error := true, content := [#{type => audio}]}),
    {ok, #{role := <<"assistant">>, content := [Text]}} =
        anthropic_mcp:mcp_message(#{role => <<"assistant">>, content => Text}),
    ok.

-doc "Dispatch exact name and arguments, report protocol errors, then reuse the adapter after deadline cleanup.".
-spec borrowed_call(list()) -> ok.
borrowed_call(_) ->
    Owner = self(),
    Adapter = spawn_link(fun() -> adapter(Owner) end),
    Definition = #{name => <<"fixture_tool">>, input_schema => #{<<"type">> => <<"object">>}},
    {ok, Tool} = anthropic_mcp:mcp_tool(Definition, #{adapter => Adapter}, #{strict => false}),
    try
        {ok, <<"{\"seen\":true}">>} = anthropic_mcp:call_tool(Tool, #{<<"mode">> => <<"ok">>}, #{}),
        {error, {protocol_error, -32602}} =
            anthropic_mcp:call_tool(Tool, #{<<"mode">> => <<"error">>}, #{}),
        Stop = erlang:monotonic_time(millisecond) + 500,
        {error, #{reason := deadline, cleanup := confirmed}} =
            anthropic_mcp:call_tool(Tool, #{<<"mode">> => <<"wait">>}, #{deadline => Stop}),
        receive
            {cancelled, Adapter} -> ok
        after 1000 ->
            ct:fail(missing_adapter_cancellation)
        end,
        {ok, <<"{\"seen\":true}">>} = anthropic_mcp:call_tool(Tool, #{<<"mode">> => <<"ok">>}, #{}),
        true = is_process_alive(Adapter)
    after
        Ref = monitor(process, Adapter),
        Adapter ! stop,
        receive
            {'DOWN', Ref, process, Adapter, normal} -> ok
        after 1000 ->
            ct:fail(adapter_cleanup_timeout)
        end
    end,
    ok.

-doc "A dead operation owner cancels only its own borrowed invocation and the same adapter handles a later call.".
-spec borrowed_owner_down(list()) -> ok.
borrowed_owner_down(_) ->
    Parent = self(),
    {Adapter, AdapterMonitor} = spawn_monitor(fun() -> owner_adapter(Parent) end),
    Definition = #{name => <<"fixture_tool">>, input_schema => #{}},
    {ok, Tool} = anthropic_mcp:mcp_tool(Definition, #{adapter => Adapter}, #{}),
    {Caller, Monitor} = spawn_monitor(fun() ->
        _ = anthropic_mcp:call_tool(Tool, #{<<"mode">> => <<"wait">>}, #{})
    end),
    try
        Ref =
            receive
                {entered, Adapter, CallRef} -> CallRef
            after 1000 ->
                ct:fail(adapter_not_entered)
            end,
        exit(Caller, kill),
        receive
            {'DOWN', Monitor, process, Caller, killed} -> ok
        after 1000 ->
            ct:fail(owner_not_terminated)
        end,
        receive
            {owner_cancelled, Adapter, Ref} -> ok
        after 1000 ->
            ct:fail(owner_cancel_not_observed)
        end,
        {ok, <<"{}">>} = anthropic_mcp:call_tool(Tool, #{<<"mode">> => <<"next">>}, #{}),
        true = is_process_alive(Adapter),
        ok
    after
        Adapter ! stop,
        receive
            {'DOWN', AdapterMonitor, process, Adapter, normal} -> ok
        after 1000 ->
            ct:fail(owner_adapter_cleanup_timeout)
        end
    end.

-doc "Delay the first call until matching owner cancellation and verify fresh follow-up identity.".
-spec owner_adapter(pid()) -> ok.
owner_adapter(Parent) ->
    receive
        {mcp_call_tool, #{arguments := #{<<"mode">> := <<"wait">>}}, #{
            ref := Ref, reply_to := Relay
        }} ->
            Parent ! {entered, self(), Ref},
            receive
                {mcp_cancel, Ref, owner_down} ->
                    Relay ! {mcp_cancelled, Ref, confirmed},
                    Parent ! {owner_cancelled, self(), Ref},
                    owner_adapter(Parent)
            after 1000 ->
                exit(missing_owner_cancel)
            end;
        {mcp_call_tool, #{arguments := #{<<"mode">> := <<"next">>}}, #{
            ref := Ref, reply_to := Relay
        }} ->
            Relay !
                {mcp_result, Ref,
                    {ok, #{content => [], is_error => false, structured_content => #{}}}},
            owner_adapter(Parent);
        stop ->
            ok
    end.

-doc "Validate actual adapter calls and simulate success, protocol failure and confirmed cancellation.".
-spec adapter(pid()) -> ok.
adapter(Owner) ->
    receive
        {mcp_call_tool, #{name := <<"fixture_tool">>, arguments := #{<<"mode">> := <<"ok">>}}, #{
            ref := Ref, reply_to := Reply
        }} ->
            Reply !
                {mcp_result, Ref,
                    {ok, #{
                        is_error => false,
                        content => [],
                        structured_content => #{<<"seen">> => true}
                    }}},
            adapter(Owner);
        {mcp_call_tool, #{name := <<"fixture_tool">>, arguments := #{<<"mode">> := <<"error">>}}, #{
                ref := Ref, reply_to := Reply
            }} ->
            Reply ! {mcp_result, Ref, {error, {protocol_error, -32602}}},
            adapter(Owner);
        {mcp_call_tool, #{name := <<"fixture_tool">>, arguments := #{<<"mode">> := <<"wait">>}}, #{
            ref := Ref, reply_to := Reply
        }} ->
            receive
                {mcp_cancel, Ref, deadline} ->
                    Owner ! {cancelled, self()},
                    Reply ! {mcp_cancelled, Ref, confirmed},
                    adapter(Owner)
            after 5000 ->
                exit(missing_cancel)
            end;
        stop ->
            ok
    end.
