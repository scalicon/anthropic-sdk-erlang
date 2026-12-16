%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_mcp_SUITE).

-moduledoc "Exercise MCP projections and an isolated borrowed adapter protocol.".

-export([all/0, convert_resources/1, convert_tool_results/1, borrowed_call/1, borrowed_owner_down/1]).
-export([description_presence/1, content_and_file_boundaries/1]).

-doc "Return the isolated conversion cases.".
-spec all() ->
    [
        convert_resources
        | convert_tool_results
        | borrowed_call
        | borrowed_owner_down
        | description_presence
        | content_and_file_boundaries,
        ...
    ].
all() ->
    [
        convert_resources,
        convert_tool_results,
        borrowed_call,
        borrowed_owner_down,
        description_presence,
        content_and_file_boundaries
    ].

-doc "Preserve every supported image MIME and cache marker, and reject unsupported values without fallback.".
-spec content_and_file_boundaries(list()) -> ok.
content_and_file_boundaries(_) ->
    Cache = #{type => <<"ephemeral">>, ttl => <<"5m">>},
    Options = #{cache_control => Cache},
    Mimes = [<<"image/png">>, <<"image/jpeg">>, <<"image/gif">>, <<"image/webp">>],
    lists:foreach(
        fun(Mime) ->
            Image = #{type => image, data => <<"pass-through">>, mime_type => Mime},
            Resource = #{uri => <<"file:///image">>, mime_type => Mime, blob => <<"pass-through">>},
            Projected = #{
                type => image,
                cache_control => Cache,
                source => #{type => base64, data => <<"pass-through">>, media_type => Mime}
            },
            {ok, Projected} = anthropic_mcp:mcp_content(Image, Options),
            {ok, #{role := <<"user">>, content := [Projected]}} =
                anthropic_mcp:mcp_message(#{role => <<"user">>, content => Image}, Options),
            {ok, Projected} = anthropic_mcp:mcp_resource_to_content(
                #{contents => [Resource]}, Options
            ),
            Uncached = maps:remove(cache_control, Projected),
            Null = #{cache_control => null},
            {ok, Uncached} = anthropic_mcp:mcp_content(Image, Null),
            {ok, #{role := <<"user">>, content := [Uncached]}} =
                anthropic_mcp:mcp_message(#{role => <<"user">>, content => Image}, Null),
            {ok, Uncached} = anthropic_mcp:mcp_resource_to_content(#{contents => [Resource]}, Null),
            {error, {invalid_mcp_value, resource_payload}} = anthropic_mcp:mcp_resource_to_content(
                #{
                    contents => [
                        #{uri => <<"file:///image">>, mime_type => Mime, text => <<"not a blob">>}
                    ]
                }
            )
        end,
        Mimes
    ),
    {error, {unsupported_mcp_value, resource_link}} = anthropic_mcp:mcp_content(#{
        type => resource_link
    }),
    {error, {unsupported_mcp_value, mime_type}} = anthropic_mcp:mcp_content(#{
        type => image, data => <<"fixture">>, mime_type => <<"image/svg+xml">>
    }),
    {error, {invalid_mcp_value, utf8}} =
        anthropic_mcp:mcp_content(#{type => text, text => <<255>>}),
    {error, {unsupported_mcp_value, no_supported_resource}} = anthropic_mcp:mcp_resource_to_content(
        #{
            contents => [
                #{uri => <<"file:///audio">>, mime_type => <<"audio/wav">>, blob => <<"AA==">>}
            ]
        }
    ),
    {error, {unsupported_mcp_value, empty_contents}} =
        anthropic_mcp:mcp_resource_to_content(#{contents => []}),
    {ok, #{bytes := <<"raw">>, filename := <<"a%20b">>} = File} =
        anthropic_mcp:mcp_resource_to_file(#{
            contents => [
                #{uri => <<"file:///a%20b#fragment">>, text => <<"raw">>},
                #{uri => <<"file:///unused">>, text => <<"wrong">>}
            ]
        }),
    false = maps:is_key(media_type, File),
    {ok, #{bytes := <<"raw">>} = Nameless} =
        anthropic_mcp:mcp_resource_to_file(#{
            contents => [#{uri => <<"https://fixture.invalid">>, text => <<"raw">>}]
        }),
    false = maps:is_key(filename, Nameless),
    ok.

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
    {ok, Tool} = anthropic_mcp:mcp_tool(Definition, #{adapter => Adapter}, #{
        strict => false,
        defer_loading => null,
        cache_control => null,
        allowed_callers => null,
        eager_input_streaming => null,
        input_examples => null
    }),
    try
        Wire = Definition#{description => <<>>, strict => false},
        Wire = anthropic_mcp:definition(Tool),
        Cache = #{type => <<"ephemeral">>, ttl => <<"5m">>},
        Callers = [
            direct, code_execution_20250825, code_execution_20260120, code_execution_20260521
        ],
        ToolOptions = #{
            cache_control => Cache,
            allowed_callers => Callers,
            defer_loading => true,
            eager_input_streaming => false,
            input_examples => [#{<<"mode">> => <<"ok">>}],
            strict => true
        },
        Documented = Definition#{description => <<"fixture description">>},
        {ok, Configured} = anthropic_mcp:mcp_tool(Documented, #{adapter => Adapter}, ToolOptions),
        ExpectedCallers = [atom_to_binary(Value) || Value <- Callers],
        Expected = maps:merge(Documented, ToolOptions#{allowed_callers := ExpectedCallers}),
        Expected = anthropic_mcp:definition(Configured),
        {ok, Empty} = anthropic_mcp:mcp_tool(Definition, #{adapter => Adapter}, #{
            allowed_callers => [], input_examples => []
        }),
        #{allowed_callers := [], input_examples := []} = anthropic_mcp:definition(Empty),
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
