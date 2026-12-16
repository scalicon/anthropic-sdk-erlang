%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_http_comparison).

-moduledoc "Native HTTP fixtures, SDK captures and comparison of observed trace coverage.".

-export([main/1, with_peer/1, compare/2, bytes/1, comparison/3, run_adapter/3]).

-type trace() :: #{binary() => term()}.

-type record_map() :: #{binary() => term()}.

-doc "Compare the SDKs in separate native fixture runs and save both observed traces.".
-spec main([string()]) -> ok | different.
main(["--reference", Reference, "--python", Python, "--adapter", Adapter, "--output", Out]) ->
    main([
        "--reference",
        Reference,
        "--python",
        Python,
        "--adapter",
        Adapter,
        "--flavor",
        "sync",
        "--output",
        Out
    ]);
main([
    "--reference",
    Reference,
    "--python",
    Python,
    "--adapter",
    Adapter,
    "--flavor",
    Flavor,
    "--output",
    Out
]) when Flavor =:= "sync"; Flavor =:= "async" ->
    anthropic_inventory:check_output(Out),
    #{<<"commit">> := Pin} = anthropic_inventory:read_json(
        filename:join(Reference, "manifest.json")
    ),
    pin(Pin),
    true = filelib:is_regular(Python) andalso filelib:is_regular(Adapter),
    Base = os:getenv("REBAR_BASE_DIR", "_build"),
    {Result, Evidence} = comparison(
        Pin,
        fun() ->
            compile_test_profile(),
            capture(binary_to_list(Pin), filename:join([Base, "test", "lib", "anthropic", "ebin"]))
        end,
        fun() ->
            reference_capture(#{
                interpreter => Python, reference => Reference, adapter => Adapter, flavor => Flavor
            })
        end
    ),
    anthropic_inventory:write_outputs(Out, [
        {Name, anthropic_inventory:encode(Value)}
     || {Name, Value} <- Evidence
    ]),
    Result;
main(_) ->
    throw(
        {diagnostic,
            "Usage: compare_http.escript --reference ROOT --python PYTHON --adapter ADAPTER [--flavor sync|async] --output NEW_DIR"}
    ).

-doc "Collect actual captures and always return a safe report for a completed comparison attempt.".
-spec comparison(binary(), fun(() -> trace()), fun(() -> trace())) ->
    {ok | different, [{string(), map()}]}.
comparison(Pin, CaptureErlang, CaptureReference) ->
    try validate(CaptureErlang()) of
        Erlang ->
            reference_evidence(Pin, Erlang, CaptureReference)
    catch
        _:_ -> failure(Pin, <<"erlang">>, <<"capture_failed">>, [])
    end.

-spec reference_evidence(binary(), trace(), fun(() -> trace())) ->
    {ok | different, [{string(), map()}]}.
reference_evidence(Pin, Erlang, CaptureReference) ->
    Evidence = [{"erlang.json", Erlang}],
    try validate(CaptureReference()) of
        Python ->
            Both = Evidence ++ [{"python.json", Python}],
            try compare(Erlang, Python) of
                #{<<"mismatches">> := Differences} = Report ->
                    Result =
                        case Differences of
                            [] -> ok;
                            _ -> different
                        end,
                    {Result, [{"report.json", Report#{<<"reference">> => <<"executed">>}} | Both]}
            catch
                _:_ -> failure(Pin, <<"comparison">>, <<"incompatible_captures">>, Both)
            end
    catch
        throw:{adapter_failure, Reason} ->
            failure(Pin, <<"reference">>, Reason, Evidence);
        throw:{adapter_failure, Reason, Fixture} ->
            failure(Pin, <<"reference">>, Reason, Evidence ++ [{"python-fixture.json", Fixture}]);
        _:_ ->
            failure(Pin, <<"reference">>, <<"invalid_or_unavailable_capture">>, Evidence)
    end.

-spec failure(binary(), binary(), term(), [{string(), map()}]) ->
    {different, [{string(), map()}]}.
failure(Pin, Stage, Reason, Evidence) ->
    Report = #{
        <<"status">> => <<"failed">>,
        <<"reference_pin">> => Pin,
        <<"stage">> => Stage,
        <<"failure">> => safe_failure(Reason)
    },
    {different, [{"report.json", Report} | Evidence]}.

-spec safe_failure(term()) -> map().
safe_failure({adapter_exit, Status}) when is_integer(Status), Status >= 0, Status =< 255 ->
    #{<<"reason">> => <<"adapter_exit">>, <<"exit_status">> => Status};
safe_failure(Reason) when
    Reason =:= <<"adapter_timeout">>;
    Reason =:= <<"malformed_adapter_output">>;
    Reason =:= <<"adapter_output_limit">>;
    Reason =:= <<"capture_failed">>;
    Reason =:= <<"invalid_or_unavailable_capture">>;
    Reason =:= <<"incompatible_captures">>
->
    #{<<"reason">> => Reason};
safe_failure(_) ->
    #{<<"reason">> => <<"capture_failed">>}.

-spec compile_test_profile() -> ok.
compile_test_profile() ->
    Local = os:find_executable("./rebar3"),
    Rebar =
        case Local of
            false -> os:find_executable("rebar3");
            _ -> Local
        end,
    case Rebar of
        false ->
            throw({diagnostic, "Missing rebar3"});
        _ ->
            Port = open_port({spawn_executable, filename:absname(Rebar)}, [
                binary, exit_status, use_stdio, stderr_to_stdout, {args, ["as", "test", "compile"]}
            ]),
            wait_compile(Port, erlang:monotonic_time(millisecond) + 120000)
    end.

-spec wait_compile(port(), integer()) -> ok.
wait_compile(Port, Deadline) ->
    receive
        {Port, {data, _}} -> wait_compile(Port, Deadline);
        {Port, {exit_status, 0}} -> ok;
        {Port, {exit_status, _}} -> throw({diagnostic, "rebar3 as test compile failed"})
    after max(0, Deadline - erlang:monotonic_time(millisecond)) ->
        erlang:port_close(Port),
        throw({diagnostic, "rebar3 as test compile timed out"})
    end.

-doc "Capture the public SDK's parsed value and the peer's actual wire observations.".
-spec capture(string(), file:filename()) -> record_map().
capture(PinString, BeamDir) ->
    Pin = list_to_binary(PinString),
    pin(Pin),
    SDKPath = filename:absname(BeamDir),
    BuildLib = filename:dirname(filename:dirname(SDKPath)),
    ok = code:add_paths(filelib:wildcard(filename:join([BuildLib, "*", "ebin"]))),
    true = code:add_patha(SDKPath),
    {ok, _} = application:ensure_all_started(anthropic),
    {Value, Exchange} = with_peer(fun(URL) ->
        sdk_call(URL)
    end),
    {ok, Beam} = file:read_file(code:which(anthropic_client_messages)),
    Revision = revision(),
    Exchange#{
        <<"trace_version">> => 1,
        <<"reference_pin">> => Pin,
        <<"scenario">> => <<"stable-messages-create">>,
        <<"api_version">> => <<"2026-10-21">>,
        <<"producer">> => #{
            <<"sdk">> => <<"erlang">>,
            <<"revision">> => Revision,
            <<"messages_beam_sha256">> => anthropic_inventory:hash(Beam)
        },
        <<"fixture_expected">> => #{<<"status">> => 200, <<"parsed_id">> => <<"msg_fixture">>},
        <<"parsed">> => Value,
        <<"client_response">> => #{<<"metadata">> => <<"unsupported">>}
    }.

-doc "Run an explicit reference adapter against the same native peer after verifying SDK source hashes.".
-spec reference_capture(#{
    interpreter := string(), reference := string(), adapter := string(), flavor := string()
}) ->
    record_map().
reference_capture(#{
    interpreter := Python, reference := Reference, adapter := Adapter, flavor := Flavor
}) when
    Flavor =:= "sync"; Flavor =:= "async"
->
    Manifest = anthropic_inventory:read_json(filename:join(Reference, "manifest.json")),
    Pin = maps:get(<<"commit">>, Manifest),
    pin(Pin),
    Source = filename:absname(filename:join(Reference, "source")),
    Files = lists:sort([
        {File, Digest}
     || {<<"src/anthropic/", _/binary>> = File, Digest} <-
            maps:to_list(maps:get(<<"files_sha256">>, Manifest))
    ]),
    true = Files =/= [],
    lists:foreach(
        fun({File, Digest}) ->
            {ok, Bytes} = file:read_file(filename:join(Source, binary_to_list(File))),
            Digest = anthropic_inventory:hash(Bytes)
        end,
        Files
    ),
    ActualPython = lists:sort([
        list_to_binary(File)
     || File <-
            filelib:wildcard("src/anthropic/**/*.py", Source)
    ]),
    ExpectedPython = [File || {File, _} <- Files, filename:extension(File) =:= <<".py">>],
    ExpectedPython = ActualPython,
    {Value, Exchange} = with_peer(fun(URL) ->
        Args = [
            "-i",
            "PYTHONPATH=" ++ filename:join(Source, "src"),
            filename:absname(Python),
            "-B",
            filename:absname(Adapter),
            URL,
            Flavor
        ],
        Observed = run_adapter("/usr/bin/env", Args, 3000),
        try client_response(maps:get(<<"client_response">>, Observed)) of
            Metadata -> Observed#{<<"client_response">> := Metadata}
        catch
            _:_ -> throw({adapter_failure, <<"malformed_adapter_output">>})
        end
    end),
    Exchange#{
        <<"trace_version">> => 1,
        <<"reference_pin">> => Pin,
        <<"scenario">> => <<"stable-messages-create">>,
        <<"api_version">> => <<"2026-10-21">>,
        <<"producer">> => #{
            <<"sdk">> => <<"python">>,
            <<"revision">> => Pin,
            <<"source_sha256">> => anthropic_inventory:hash(term_to_binary(Files)),
            <<"flavor">> => list_to_binary(Flavor)
        },
        <<"fixture_expected">> => #{<<"status">> => 200, <<"parsed_id">> => <<"msg_fixture">>},
        <<"parsed">> => maps:get(<<"parsed">>, Value),
        <<"client_response">> => maps:get(<<"client_response">>, Value)
    }.

-doc "Read bounded adapter JSON with an absolute deadline. Child output never enters failure evidence.".
-spec run_adapter(file:filename(), [string()], pos_integer()) -> map().
run_adapter(Executable, Args, Timeout) ->
    Port = open_port({spawn_executable, Executable}, [
        binary, exit_status, use_stdio, stderr_to_stdout, {args, Args}
    ]),
    Bytes = adapter_bytes(Port, <<>>, erlang:monotonic_time(millisecond) + Timeout),
    try json:decode(Bytes) of
        #{<<"parsed">> := _, <<"client_response">> := #{<<"metadata">> := _}} = Value -> Value;
        _ -> throw({adapter_failure, <<"malformed_adapter_output">>})
    catch
        error:_ -> throw({adapter_failure, <<"malformed_adapter_output">>})
    end.

-spec adapter_bytes(port(), binary(), integer()) -> binary().
adapter_bytes(Port, Acc, Deadline) ->
    Remaining = Deadline - erlang:monotonic_time(millisecond),
    case Remaining > 0 of
        true -> receive_adapter(Port, Acc, Deadline, Remaining);
        false -> adapter_timeout(Port)
    end.

-spec receive_adapter(port(), binary(), integer(), pos_integer()) -> binary().
receive_adapter(Port, Acc, Deadline, Remaining) ->
    receive
        {Port, {data, Bytes}} when byte_size(Acc) + byte_size(Bytes) =< 1048576 ->
            adapter_bytes(Port, <<Acc/binary, Bytes/binary>>, Deadline);
        {Port, {data, _}} ->
            stop_adapter(Port),
            throw({adapter_failure, <<"adapter_output_limit">>});
        {Port, {exit_status, 0}} ->
            Acc;
        {Port, {exit_status, Status}} ->
            throw({adapter_failure, {adapter_exit, Status}})
    after Remaining -> adapter_timeout(Port)
    end.

-spec adapter_timeout(port()) -> no_return().
adapter_timeout(Port) ->
    stop_adapter(Port),
    throw({adapter_failure, <<"adapter_timeout">>}).

-spec stop_adapter(port()) -> ok.
stop_adapter(Port) ->
    case {erlang:port_info(Port, os_pid), os:find_executable("kill")} of
        {{os_pid, Pid}, Kill} when is_list(Kill) ->
            Signal = open_port({spawn_executable, Kill}, [
                exit_status, use_stdio, stderr_to_stdout, {args, ["-KILL", integer_to_list(Pid)]}
            ]),
            receive
                {Signal, {exit_status, _}} -> ok
            after 1000 -> close_adapter_port(Signal)
            end;
        _ ->
            ok
    end,
    close_adapter_port(Port).

-spec close_adapter_port(port()) -> ok.
close_adapter_port(Port) ->
    try erlang:port_close(Port) of
        true -> ok
    catch
        error:badarg -> ok
    end.

-spec sdk_call(string()) -> term().
sdk_call(URL) ->
    {ok, Client} = anthropic_client:new(#{
        api_key => "fixture-key",
        base_url => URL,
        version => "2026-10-21",
        max_retries => 0,
        recv_timeout => 3000
    }),
    {ok, Parsed} = anthropic_client_messages:create(Client, #{
        model => <<"fixture-model">>,
        max_tokens => 8,
        messages => [#{role => <<"user">>, content => <<"Hello">>}]
    }),
    Parsed.

-spec revision() -> binary().
revision() ->
    Git = os:find_executable("git"),
    Port = open_port({spawn_executable, Git}, [
        binary, exit_status, use_stdio, {args, ["rev-parse", "HEAD"]}
    ]),
    Result = port_result(Port, <<>>),
    Pin = string:trim(Result),
    pin(Pin),
    Pin.

-spec port_result(port(), binary()) -> binary().
port_result(Port, Acc) ->
    receive
        {Port, {data, Bytes}} -> port_result(Port, <<Acc/binary, Bytes/binary>>);
        {Port, {exit_status, 0}} -> Acc;
        {Port, {exit_status, _}} -> error(adapter_exit)
    after 3000 ->
        erlang:port_close(Port),
        error(port_timeout)
    end.

-doc "Run one client callback with a local fixture and await both worker exits.".
-spec with_peer(fun((string()) -> term())) -> {term(), record_map()}.
with_peer(Client) ->
    {ok, Listen} = gen_tcp:listen(0, [binary, {active, false}, {ip, {127, 0, 0, 1}}]),
    {ok, {_, Port}} = inet:sockname(Listen),
    URL = "http://127.0.0.1:" ++ integer_to_list(Port),
    Parent = self(),
    Tag = make_ref(),
    Peer = worker(Parent, #{tag => Tag, role => fixture}, fun() ->
        serve(Listen)
    end),
    Caller = worker(Parent, #{tag => Tag, role => client}, fun() ->
        Client(URL)
    end),
    try
        Value = await(Tag, client, Caller),
        Captured = await(Tag, fixture, Peer),
        {Value, Captured#{
            <<"lifecycle">> => #{
                <<"fixture_down">> => true,
                <<"client_worker_down">> => true,
                <<"sdk_cleanup">> => <<"unsupported">>
            }
        }}
    catch
        throw:{adapter_failure, Reason} ->
            gen_tcp:close(Listen),
            try await(Tag, fixture, Peer) of
                Observed -> throw({adapter_failure, Reason, Observed})
            catch
                _:_ -> throw({adapter_failure, Reason})
            end
    after
        gen_tcp:close(Listen),
        stop(Peer),
        stop(Caller)
    end.

-spec worker(pid(), #{tag := reference(), role := atom()}, fun(() -> term())) ->
    {pid(), reference()}.
worker(Parent, #{tag := Tag, role := Role}, Run) ->
    spawn_monitor(fun() ->
        try Run() of
            Value -> Parent ! {Tag, Role, Value}
        catch
            throw:{adapter_failure, Reason} -> exit({adapter_failure, Reason});
            _:_ -> exit({fixture_worker_failed, Role})
        end
    end).

-spec await(reference(), atom(), {pid(), reference()}) -> term().
await(Tag, Role, {Pid, Monitor}) ->
    receive
        {Tag, Role, Value} ->
            receive
                {'DOWN', Monitor, process, Pid, normal} -> Value
            after 1000 -> error(worker_exit_timeout)
            end;
        {'DOWN', Monitor, process, Pid, {adapter_failure, Reason}} ->
            throw({adapter_failure, Reason});
        {'DOWN', Monitor, process, Pid, _} ->
            error({fixture_worker_failed, Role})
    after 5000 -> error({fixture_worker_timeout, Role})
    end.

-spec stop({pid(), reference()}) -> ok.
stop({Pid, Monitor}) ->
    case erlang:demonitor(Monitor, [info]) of
        false ->
            receive
                {'DOWN', Monitor, process, Pid, _} -> ok
            after 0 -> ok
            end;
        true ->
            Cleanup = monitor(process, Pid),
            exit(Pid, kill),
            receive
                {'DOWN', Cleanup, process, Pid, _} -> ok
            after 1000 -> error(cleanup_timeout)
            end
    end.

-spec serve(gen_tcp:socket()) -> record_map().
serve(Listen) ->
    {ok, Socket} = gen_tcp:accept(Listen, 3000),
    try
        {Head, Remainder} = read_head(Socket, <<>>),
        [RequestLine | HeaderLines] = binary:split(Head, <<"\r\n">>, [global]),
        [<<"POST">> = Method, Destination, <<"HTTP/1.1">>] = binary:split(RequestLine, <<" ">>, [
            global
        ]),
        Pairs = [header_pair(Line) || Line <- HeaderLines],
        [{CredentialName, CredentialValue}] = lists:filter(
            fun({Name, _}) ->
                credential_header(Name)
            end,
            Pairs
        ),
        true = fixture_credential(CredentialName, CredentialValue),
        Length = binary_to_integer(proplists:get_value(<<"content-length">>, Pairs)),
        true = Length > 0 andalso Length =< 65536,
        Body = read_body(Socket, Remainder, Length),
        #{path := <<"/v1/messages">> = Path} = Target = uri_string:parse(Destination),
        Query = uri_string:dissect_query(maps:get(query, Target, <<>>)),
        Sent = send_response(Socket),
        #{
            <<"request">> => #{
                <<"method">> => Method,
                <<"path">> => Path,
                <<"query">> => [#{<<"name">> => K, <<"value">> => V} || {K, V} <- Query],
                <<"headers">> => headers(selected_headers(Pairs)),
                <<"body">> => bytes(Body),
                <<"decoded_json">> => json:decode(Body)
            },
            <<"fixture_sent">> => Sent
        }
    after
        gen_tcp:close(Socket)
    end.

-spec selected_headers([{binary(), binary()}]) -> [{binary(), binary()}].
selected_headers(Pairs) ->
    [
        Pair
     || {Name, _} = Pair <- Pairs,
        lists:member(Name, [
            <<"content-type">>,
            <<"content-encoding">>,
            <<"anthropic-version">>,
            <<"anthropic-beta">>,
            <<"authorization">>,
            <<"proxy-authorization">>,
            <<"x-api-key">>,
            <<"api-key">>,
            <<"cookie">>
        ])
    ].

-spec read_head(gen_tcp:socket(), binary()) -> {binary(), binary()}.
read_head(Socket, Bytes) when byte_size(Bytes) =< 16384 ->
    case binary:split(Bytes, <<"\r\n\r\n">>) of
        [Head, Tail] ->
            {Head, Tail};
        [_] ->
            {ok, More} = gen_tcp:recv(Socket, 0, 3000),
            read_head(Socket, <<Bytes/binary, More/binary>>)
    end.

-spec read_body(gen_tcp:socket(), binary(), pos_integer()) -> binary().
read_body(_, Body, Length) when byte_size(Body) =:= Length ->
    Body;
read_body(Socket, Body, Length) when byte_size(Body) < Length ->
    {ok, Rest} = gen_tcp:recv(Socket, Length - byte_size(Body), 3000),
    <<Body/binary, Rest/binary>>.

-spec header_pair(binary()) -> {binary(), binary()}.
header_pair(Line) ->
    [Name, Value] = binary:split(Line, <<":">>),
    {string:lowercase(Name), string:trim(Value)}.

-spec send_response(gen_tcp:socket()) -> record_map().
send_response(Socket) ->
    Body = iolist_to_binary(
        json:encode(#{
            id => <<"msg_fixture">>,
            type => <<"message">>,
            role => <<"assistant">>,
            model => <<"fixture-model">>,
            content => [#{type => <<"text">>, text => <<"Hello">>}],
            stop_reason => <<"end_turn">>,
            stop_sequence => null,
            usage => #{input_tokens => 1, output_tokens => 1}
        })
    ),
    Pairs = [
        {<<"content-type">>, <<"application/json">>},
        {<<"request-id">>, <<"req_fixture">>},
        {<<"content-length">>, integer_to_binary(byte_size(Body))},
        {<<"connection">>, <<"close">>}
    ],
    ok = gen_tcp:send(Socket, [
        <<"HTTP/1.1 200 OK\r\n">>,
        [[K, <<": ">>, V, <<"\r\n">>] || {K, V} <- Pairs],
        <<"\r\n">>,
        Body
    ]),
    #{
        <<"status">> => 200,
        <<"headers">> => headers(Pairs),
        <<"body">> => bytes(Body)
    }.

-doc "Compare observations with the same reference pin, scenario and wire version.".
-spec compare(trace(), trace()) -> #{binary() => [binary()] | [trace()]}.
compare(Left, Right) ->
    A = validate(Left),
    B = validate(Right),
    true = maps:with(identity_keys(), A) =:= maps:with(identity_keys(), B),
    PA = maps:get(<<"producer">>, A),
    PB = maps:get(<<"producer">>, B),
    true =
        maps:get(<<"sdk">>, PA) =/= maps:get(<<"sdk">>, PB) orelse
            maps:remove(<<"flavor">>, PA) =:= maps:remove(<<"flavor">>, PB),
    Observations = [
        {Key, maps:get(Key, A), maps:get(Key, B)}
     || Key <- [<<"request">>, <<"fixture_sent">>, <<"client_response">>, <<"parsed">>]
    ],
    LifecycleA = maps:get(<<"lifecycle">>, A),
    LifecycleB = maps:get(<<"lifecycle">>, B),
    Cleanup = <<"sdk_cleanup">>,
    compare_observations(
        Observations ++
            [
                {<<"lifecycle">>, maps:remove(Cleanup, LifecycleA),
                    maps:remove(Cleanup, LifecycleB)},
                {Cleanup, maps:get(Cleanup, LifecycleA), maps:get(Cleanup, LifecycleB)}
            ]
    ).

-spec identity_keys() -> [binary()].
identity_keys() ->
    [<<"trace_version">>, <<"reference_pin">>, <<"scenario">>, <<"api_version">>].

-spec compare_observations([{binary(), term(), term()}]) -> map().
compare_observations(Observations) ->
    Classified = [{Key, A, B, coverage(Key, A, B)} || {Key, A, B} <- Observations],
    #{
        <<"matched">> => [Key || {Key, A, A, supported} <- Classified],
        <<"mismatches">> => [Key || {Key, A, B, supported} <- Classified, A =/= B],
        <<"unsupported">> => [Gap || {_, _, _, #{<<"section">> := _} = Gap} <- Classified]
    }.

-spec coverage(binary(), term(), term()) -> supported | trace().
coverage(<<"client_response">> = Key, #{<<"metadata">> := Left}, #{<<"metadata">> := Right}) ->
    coverage_status(Key, Left, Right);
coverage(<<"sdk_cleanup">> = Key, Left, Right) ->
    coverage_status(Key, Left, Right);
coverage(_, _, _) ->
    supported.

-spec coverage_status(binary(), binary(), binary()) -> supported | trace().
coverage_status(Key, Left, Right) when Left =:= <<"unsupported">>; Right =:= <<"unsupported">> ->
    #{<<"section">> => Key, <<"left">> => Left, <<"right">> => Right};
coverage_status(_, _, _) ->
    supported.

-spec validate(trace()) -> trace().
validate(
    #{
        <<"trace_version">> := 1,
        <<"reference_pin">> := Pin,
        <<"scenario">> := Scenario,
        <<"api_version">> := Version,
        <<"producer">> := #{<<"sdk">> := SDK, <<"revision">> := Revision} = Producer,
        <<"request">> := #{<<"method">> := Method, <<"path">> := Path, <<"query">> := Query} =
            Request,
        <<"fixture_sent">> := #{<<"status">> := Status} = Sent,
        <<"client_response">> := ClientResponse,
        <<"parsed">> := _,
        <<"lifecycle">> := #{
            <<"fixture_down">> := FixtureDown,
            <<"client_worker_down">> := WorkerDown,
            <<"sdk_cleanup">> := Cleanup
        }
    } = Trace
) when
    is_binary(Scenario),
    byte_size(Scenario) > 0,
    is_binary(Version),
    byte_size(Version) > 0,
    is_binary(Method),
    is_binary(Path),
    is_integer(Status),
    Status >= 100,
    Status < 600,
    is_boolean(FixtureDown),
    is_boolean(WorkerDown)
->
    pin(Pin),
    pin(Revision),
    true = (SDK =:= <<"erlang">>) orelse (SDK =:= <<"python">> andalso Revision =:= Pin),
    verify_producer(SDK, Producer),
    pairs(Query),
    true = lists:member(Cleanup, [<<"unsupported">>, <<"observed_closed">>]),
    Wire = validate_wire(Request),
    verify_fixture_auth(Scenario, Wire),
    Trace#{
        <<"request">> := Wire,
        <<"fixture_sent">> := validate_wire(Sent),
        <<"client_response">> := client_response(ClientResponse)
    }.

-spec verify_fixture_auth(binary(), trace()) -> ok.
verify_fixture_auth(<<"stable-messages-create">>, #{<<"headers">> := Headers}) ->
    [#{<<"marker">> := <<"fixture_valid">>}] =
        [H || #{<<"name">> := Name} = H <- Headers, credential_header(Name)],
    ok;
verify_fixture_auth(_, _) ->
    ok.

-spec verify_producer(binary(), trace()) -> ok.
verify_producer(<<"erlang">>, #{<<"messages_beam_sha256">> := Hash}) ->
    verify_hash(Hash);
verify_producer(<<"python">>, #{<<"source_sha256">> := Hash}) ->
    verify_hash(Hash).

-spec verify_hash(binary()) -> ok.
verify_hash(Hash) ->
    match = re:run(Hash, <<"^[0-9a-f]{64}$">>, [{capture, none}]),
    ok.

-spec client_response(trace()) -> trace().
client_response(#{<<"metadata">> := <<"unsupported">>}) ->
    #{<<"metadata">> => <<"unsupported">>};
client_response(#{<<"metadata">> := <<"observed">>, <<"status">> := Status} = Record) when
    is_integer(Status), Status >= 100, Status < 600
->
    validate_wire(Record).

-spec validate_wire(trace()) -> trace().
validate_wire(
    #{<<"headers">> := Headers, <<"body">> := #{<<"base64">> := Base64, <<"sha256">> := Digest}} =
        Record
) ->
    Digest = anthropic_inventory:hash(base64:decode(Base64)),
    Record#{<<"headers">> := lists:sort(fun header_order/2, validate_headers(Headers))}.

-spec header_order(trace(), trace()) -> boolean().
header_order(#{<<"name">> := A}, #{<<"name">> := B}) ->
    A =< B.

-spec pairs([trace()]) -> ok.
pairs(Pairs) when is_list(Pairs) ->
    lists:foreach(
        fun(#{<<"name">> := Name, <<"value">> := Value}) when is_binary(Name), is_binary(Value) ->
            ok
        end,
        Pairs
    ).

-spec validate_headers([trace()]) -> [trace()].
validate_headers(Headers) ->
    lists:map(
        fun
            (#{<<"name">> := Name, <<"marker">> := Marker} = Header) ->
                Lower = string:lowercase(Name),
                true = sensitive(Lower),
                false = maps:is_key(<<"value">>, Header),
                true = lists:member(Marker, [<<"fixture_valid">>, <<"present_redacted">>]),
                true = Marker =/= <<"fixture_valid">> orelse credential_header(Lower),
                #{<<"name">> => Lower, <<"marker">> => Marker};
            (#{<<"name">> := Name, <<"value">> := Value}) when is_binary(Value) ->
                Lower = string:lowercase(Name),
                false = sensitive(Lower),
                #{<<"name">> => Lower, <<"value">> => Value}
        end,
        Headers
    ).

-doc "Keep synthetic wire bytes and a digest separately from decoded values.".
-spec bytes(binary()) -> trace().
bytes(Bytes) ->
    #{<<"base64">> => base64:encode(Bytes), <<"sha256">> => anthropic_inventory:hash(Bytes)}.

-doc "Redact sensitive values before writing and mark verified fixture credentials.".
-spec headers([{binary(), binary()}]) -> [trace()].
headers(Pairs) ->
    [header(string:lowercase(Name), Value) || {Name, Value} <- Pairs].

-spec header(binary(), binary()) -> trace().
header(Name, Value) ->
    case {fixture_credential(Name, Value), sensitive(Name)} of
        {true, _} -> #{<<"name">> => Name, <<"marker">> => <<"fixture_valid">>};
        {false, true} -> #{<<"name">> => Name, <<"marker">> => <<"present_redacted">>};
        {false, false} -> #{<<"name">> => Name, <<"value">> => Value}
    end.

-spec credential_header(binary()) -> boolean().
credential_header(Name) ->
    Name =:= <<"x-api-key">> orelse Name =:= <<"authorization">>.

-spec fixture_credential(binary(), binary()) -> boolean().
fixture_credential(<<"x-api-key">>, <<"fixture-key">>) -> true;
fixture_credential(<<"authorization">>, <<"Bearer fixture-key">>) -> true;
fixture_credential(_, _) -> false.

-spec sensitive(binary()) -> boolean().
sensitive(Name) ->
    lists:member(Name, [
        <<"authorization">>,
        <<"proxy-authorization">>,
        <<"x-api-key">>,
        <<"api-key">>,
        <<"cookie">>,
        <<"set-cookie">>
    ]).

-doc "Validate a full Git commit identifier without authenticating it.".
-spec pin(binary()) -> ok.
pin(Value) ->
    match = re:run(Value, <<"^[0-9a-f]{40}$">>, [{capture, none}]),
    ok.
