%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_mcp_exchange_SUITE).

-moduledoc """
Exercise the borrowed adapter against the test-profile MCP client on loopback.
The fixture serves MCP HTTP POST with JSON responses. It provides no SSE
transport or peer cancellation.
""".

-include_lib("erlmcp/include/erlmcp.hrl").

-export([all/0, borrowed_http_session/1, init/2]).

-type json_object() :: #{binary() => json:decode_value()}.
-type rpc_response() :: #{binary() => json_object()}.
-type mcp_client() :: #{
    start := fun((tuple(), #{strict_mode := true}) -> {ok, pid()}),
    stop := fun((pid()) -> ok),
    initialize := fun((pid(), #mcp_client_capabilities{}) -> {ok, json_object()}),
    list := fun((pid()) -> {ok, json_object()}),
    call := fun((pid(), binary(), json_object()) -> {ok, json_object()} | {error, json_object()})
}.

-doc "List the local MCP exchange tests.".
-spec all() -> [borrowed_http_session, ...].
all() ->
    [borrowed_http_session].

-doc "Negotiate MCP, discover a tool, invoke it through the SDK and reuse the externally owned session.".
-spec borrowed_http_session(proplists:proplist()) -> ok.
borrowed_http_session(_) ->
    {ok, _} = application:ensure_all_started(cowboy),
    {ok, _} = application:ensure_all_started(erlmcp),
    API = mcp_api(erlmcp_client),
    #{start := Start, stop := Stop} = API,
    Listener = make_ref(),
    Routes = cowboy_router:compile([{'_', [{"/mcp", ?MODULE, self()}]}]),
    {ok, _} = cowboy:start_clear(Listener, [{ip, {127, 0, 0, 1}}, {port, 0}], #{
        env => #{dispatch => Routes}
    }),
    try
        Port = ranch:get_port(Listener),
        Url = "http://127.0.0.1:" ++ integer_to_list(Port) ++ "/mcp",
        {ok, Client} = Start(
            {http, #{
                url => Url,
                method => post,
                timeout => 3000,
                max_retries => 0,
                headers => [{"accept", "application/json, text/event-stream"}]
            }},
            #{strict_mode => true}
        ),
        try
            check_session(Client, API)
        after
            Monitor = monitor(process, Client),
            ok = Stop(Client),
            await_stop(Client, Monitor)
        end
    after
        ok = cowboy:stop_listener(Listener)
    end.

-doc "Use a borrowed adapter and assert exact content, errors and observed JSON-RPC arguments.".
-spec check_session(pid(), mcp_client()) -> ok.
check_session(Client, #{initialize := Initialize, list := List, call := Call}) ->
    {ok, #{<<"protocolVersion">> := <<"2025-06-18">>}} =
        Initialize(Client, #mcp_client_capabilities{}),
    {ok, #{<<"tools">> := [#{<<"name">> := Name, <<"inputSchema">> := Input}]}} =
        List(Client),
    {Adapter, Monitor} = spawn_monitor(fun() -> adapter(Client, Call) end),
    try
        {ok, Tool} = anthropic_mcp:mcp_tool(
            #{name => Name, input_schema => Input}, #{adapter => Adapter}, #{}
        ),
        Text = #{type => text, text => <<"fixture response">>},
        {ok, [Text]} = anthropic_mcp:call_tool(Tool, #{<<"case">> => <<"plain">>}, #{}),
        expect_call(Name, <<"plain">>),
        {error, {tool_error, [Text]}} =
            anthropic_mcp:call_tool(Tool, #{<<"case">> => <<"tool_error">>}, #{}),
        expect_call(Name, <<"tool_error">>),
        {ok, <<"{\"answer\":42}">>} =
            anthropic_mcp:call_tool(Tool, #{<<"case">> => <<"structured">>}, #{}),
        expect_call(Name, <<"structured">>),
        {ok, [
            Text,
            #{
                type := image,
                source := #{type := base64, data := <<"AA==">>, media_type := <<"image/png">>}
            }
        ]} = anthropic_mcp:call_tool(Tool, #{<<"case">> => <<"both">>}, #{}),
        expect_call(Name, <<"both">>),
        {error, {unsupported_mcp_value, audio}} =
            anthropic_mcp:call_tool(Tool, #{<<"case">> => <<"unsupported">>}, #{}),
        expect_call(Name, <<"unsupported">>),
        {error, {protocol_error, -32602}} =
            anthropic_mcp:call_tool(Tool, #{<<"case">> => <<"protocol_error">>}, #{}),
        expect_call(Name, <<"protocol_error">>),
        {ok, [Text]} = anthropic_mcp:call_tool(Tool, #{<<"case">> => <<"plain">>}, #{}),
        expect_call(Name, <<"plain">>)
    after
        Adapter ! stop,
        await_stop(Adapter, Monitor)
    end,
    {ok, #{<<"tools">> := [_]}} = List(Client),
    ok.

-doc "Translate the observed wire result to the native adapter envelope.".
-spec adapter(pid(), fun(
    (pid(), binary(), json_object()) -> {ok, json_object()} | {error, json_object()}
)) -> ok.
adapter(Client, Call) ->
    receive
        {mcp_call_tool, #{name := Name, arguments := Arguments}, #{ref := Ref, reply_to := Reply}} ->
            Outcome =
                case Call(Client, Name, Arguments) of
                    {ok, #{<<"content">> := Content, <<"isError">> := IsError} = Value} ->
                        Blocks = [protocol_block(Block) || Block <- Content],
                        {ok, #{
                            content => Blocks,
                            is_error => IsError,
                            structured_content => maps:get(<<"structuredContent">>, Value, null)
                        }};
                    {error, #{<<"code">> := Code}} ->
                        {error, {protocol_error, Code}}
                end,
            Reply ! {mcp_result, Ref, Outcome},
            adapter(Client, Call);
        stop ->
            ok
    end.

-doc "Translate only the wire content variants returned by this fixture, preserving order and values.".
-spec protocol_block(json_object()) -> anthropic_mcp:content().
protocol_block(#{<<"type">> := <<"text">>, <<"text">> := Text}) when is_binary(Text) ->
    #{type => text, text => Text};
protocol_block(#{<<"type">> := <<"image">>, <<"data">> := Data, <<"mimeType">> := Mime}) when
    is_binary(Data), is_binary(Mime)
->
    #{type => image, data => Data, mime_type => Mime};
protocol_block(#{<<"type">> := <<"audio">>}) ->
    #{type => audio}.

-doc "Check the test-only client exports and bind its callable API at the fixture boundary.".
-spec mcp_api(erlmcp_client) -> mcp_client().
mcp_api(Module) ->
    {module, Module} = code:ensure_loaded(Module),
    #{
        start => mcp_function(Module, start_link, 2),
        stop => mcp_function(Module, stop, 1),
        initialize => mcp_function(Module, initialize, 2),
        list => mcp_function(Module, list_tools, 1),
        call => mcp_function(Module, call_tool, 3)
    }.

-doc "Fail explicitly if the pinned external dependency no longer implements an expected function.".
-spec mcp_function(erlmcp_client, start_link | stop | initialize | list_tools | call_tool, 1..3) ->
    function().
mcp_function(Module, Name, Arity) ->
    true = erlang:function_exported(Module, Name, Arity),
    erlang:make_fun(Module, Name, Arity).

-doc "Confirm the actual tools/call body received by the Cowboy fixture.".
-spec expect_call(binary(), binary()) -> ok.
expect_call(Name, Case) ->
    receive
        {mcp_wire, #{<<"method">> := <<"tools/call">>, <<"params">> := Params}} ->
            #{<<"name">> := Name, <<"arguments">> := #{<<"case">> := Case}} = Params,
            ok
    after 3000 ->
        ct:fail(missing_tools_call)
    end.

-doc "Await process termination before releasing the owning fixture.".
-spec await_stop(pid(), reference()) -> ok.
await_stop(Pid, Monitor) ->
    receive
        {'DOWN', Monitor, process, Pid, normal} -> ok;
        {'DOWN', Monitor, process, Pid, Reason} -> ct:fail({teardown_failed, Reason})
    after 3000 ->
        ct:fail(teardown_timeout)
    end.

-doc "Serve the JSON subset of MCP POST on an isolated local endpoint.".
-spec init(cowboy_req:req(), pid()) -> {ok, cowboy_req:req(), pid()}.
init(#{method := <<"POST">>} = Req, Observer) ->
    {ok, Bytes, ReadReq} = cowboy_req:read_body(Req),
    Value = json:decode(Bytes),
    _ = Observer ! {mcp_wire, Value},
    Replied =
        case Value of
            #{<<"id">> := Id} ->
                Result = maps:merge(#{<<"jsonrpc">> => <<"2.0">>, <<"id">> => Id}, rpc(Value)),
                cowboy_req:reply(
                    200,
                    #{<<"content-type">> => <<"application/json">>},
                    json:encode(Result),
                    ReadReq
                );
            #{<<"method">> := <<"notifications/initialized">>} ->
                cowboy_req:reply(202, ReadReq)
        end,
    {ok, Replied, Observer}.

-doc "Provide the negotiated version, discovered tool and exact success or refusal variants.".
-spec rpc(json_object()) -> rpc_response().
rpc(#{<<"method">> := <<"initialize">>}) ->
    #{
        <<"result">> => #{
            <<"protocolVersion">> => <<"2025-06-18">>,
            <<"capabilities">> => #{<<"tools">> => #{}},
            <<"serverInfo">> => #{<<"name">> => <<"fixture">>, <<"version">> => <<"1">>}
        }
    };
rpc(#{<<"method">> := <<"tools/list">>}) ->
    #{
        <<"result">> => #{
            <<"tools">> => [
                #{
                    <<"name">> => <<"fixture_tool">>,
                    <<"inputSchema">> => #{<<"type">> => <<"object">>}
                }
            ]
        }
    };
rpc(#{
    <<"method">> := <<"tools/call">>,
    <<"params">> := #{
        <<"name">> := <<"fixture_tool">>, <<"arguments">> := #{<<"case">> := <<"both">>}
    }
}) ->
    #{
        <<"result">> => #{
            <<"content">> => [
                #{<<"type">> => <<"text">>, <<"text">> => <<"fixture response">>},
                #{
                    <<"type">> => <<"image">>,
                    <<"data">> => <<"AA==">>,
                    <<"mimeType">> => <<"image/png">>
                }
            ],
            <<"isError">> => false,
            <<"structuredContent">> => #{<<"ignore">> => <<"content has priority">>}
        }
    };
rpc(#{
    <<"method">> := <<"tools/call">>,
    <<"params">> := #{
        <<"name">> := <<"fixture_tool">>, <<"arguments">> := #{<<"case">> := <<"unsupported">>}
    }
}) ->
    #{
        <<"result">> => #{
            <<"content">> => [
                #{
                    <<"type">> => <<"audio">>,
                    <<"data">> => <<"AA==">>,
                    <<"mimeType">> => <<"audio/wav">>
                }
            ],
            <<"isError">> => false
        }
    };
rpc(#{
    <<"method">> := <<"tools/call">>,
    <<"params">> := #{
        <<"name">> := <<"fixture_tool">>, <<"arguments">> := #{<<"case">> := <<"protocol_error">>}
    }
}) ->
    #{<<"error">> => #{<<"code">> => -32602, <<"message">> => <<"fixture protocol error">>}};
rpc(#{
    <<"method">> := <<"tools/call">>,
    <<"params">> := #{
        <<"name">> := <<"fixture_tool">>, <<"arguments">> := #{<<"case">> := <<"structured">>}
    }
}) ->
    #{
        <<"result">> => #{
            <<"content">> => [],
            <<"isError">> => false,
            <<"structuredContent">> => #{<<"answer">> => 42}
        }
    };
rpc(#{
    <<"method">> := <<"tools/call">>,
    <<"params">> := #{
        <<"name">> := <<"fixture_tool">>, <<"arguments">> := #{<<"case">> := Case}
    }
}) when Case =:= <<"plain">>; Case =:= <<"tool_error">> ->
    #{
        <<"result">> => #{
            <<"content">> => [#{<<"type">> => <<"text">>, <<"text">> => <<"fixture response">>}],
            <<"isError">> => Case =:= <<"tool_error">>
        }
    }.
