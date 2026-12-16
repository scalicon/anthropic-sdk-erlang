%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_https_fixture).

-moduledoc "Cowboy HTTPS fixture with complete sanitized captures and controlled HTTP cases.".

-behaviour(gen_server).

-include_lib("public_key/include/public_key.hrl").

-export([
    start/1,
    start_response/2,
    start_stream/2, start_stream/3,
    requests/1,
    stop/1,
    assert_complete/1,
    init/2
]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2, format_status/1]).
-export_type([routes/0, step/0]).

-type headers() :: #{binary() => binary()}.
-type response() :: #{
    status := 200..599,
    headers := headers(),
    body := binary(),
    cookies => [binary()],
    hold_open => boolean(),
    continuation => binary()
}.
-type expectation() :: #{
    method => binary(), query => binary(), headers => headers(), body => binary()
}.
-type step() :: #{expect => expectation(), response := response()}.
-type routes() :: #{binary() => [step()]}.
-type options() :: #{
    observer => pid(),
    routes => routes(),
    plain_http => boolean(),
    max_keepalive => pos_integer(),
    http1_only => boolean()
}.
-type fixture() :: #{
    listener := reference(),
    capture => ets:tid(),
    cacerts := [binary()] | undefined,
    url := <<_:64, _:_*8>>,
    wrong_host := <<_:64, _:_*8>>,
    scenario => pid(),
    tls := nonempty_list(
        {cacerts, nonempty_list(binary())}
        | {cert, binary()}
        | {key, {atom(), binary()}}
        | {certfile | keyfile, file:filename_all()}
    )
}.
-type request_info() :: #{
    method := binary(),
    path := binary(),
    query := binary(),
    headers := headers(),
    authorization := binary() | undefined,
    body := binary(),
    connection := pid(),
    client_certificate := boolean(),
    version => cowboy:http_version()
}.
-type diagnostic() :: #{
    kind := unknown_route | exhausted_route | request_mismatch,
    route => binary(),
    fields => [method | query | body | {headers, binary()}]
}.
-type scenario_state() :: #{
    routes := routes(), errors := [diagnostic()], listener_monitor := reference() | undefined
}.
-type settings() :: #{
    plain_http => boolean(),
    http1_only => boolean(),
    max_keepalive => pos_integer(),
    observer := pid() | undefined,
    scenario => pid(),
    capture => ets:tid(),
    replies => nonempty_list(canned()),
    script => [script_step()],
    owner => pid()
}.

-type canned() :: {200..599, [{atom() | string(), string()}], iodata()}.
-type script_step() ::
    binary() | headers | {delay, non_neg_integer()} | close | await_close | await_continue.
-type captured() :: #{
    method := string(),
    uri := string(),
    headers := [{string(), string()}],
    body := binary()
}.

-doc "Serve canned responses in order, repeating the final response if the case sends more requests.".
-spec start_response(file:filename_all(), canned() | nonempty_list(canned())) ->
    {ok, fixture(), inet:port_number()}.
start_response(Dir, Reply) when is_tuple(Reply) -> start_response(Dir, [Reply]);
start_response(Dir, Replies) -> start_canned(Dir, "cert.pem", #{replies => Replies}).

-doc "Run an SSE script with the trusted fixture certificate.".
-spec start_stream(file:filename_all(), [script_step()]) -> {ok, fixture(), inet:port_number()}.
start_stream(Dir, Script) -> start_stream(Dir, "cert.pem", Script).

-doc "Run an SSE script using the specified certificate chain for TLS negative tests.".
-spec start_stream(file:filename_all(), string(), [script_step()]) ->
    {ok, fixture(), inet:port_number()}.
start_stream(Dir, Cert, Script) -> start_canned(Dir, Cert, #{script => Script, owner => self()}).

-doc "Start a loopback TLS Cowboy listener with static test certificates and a capture table.".
-spec start_canned(
    file:filename_all(),
    string(),
    #{replies := nonempty_list(canned())} | #{script := [script_step()], owner := pid()}
) ->
    {ok, fixture(), inet:port_number()}.
start_canned(Dir, Cert, Mode) ->
    {ok, _} = application:ensure_all_started(cowboy),
    Table = ets:new(requests, [ordered_set, public]),
    Name = make_ref(),
    TLS = [{certfile, filename:join(Dir, Cert)}, {keyfile, filename:join(Dir, "key.pem")}],
    Fixture = start_listener(Name, TLS, Mode#{observer => undefined, capture => Table}, #{}),
    Port = ranch:get_port(Name),
    true = is_integer(Port),
    {ok, Fixture#{capture => Table}, Port}.

-doc "Return observed requests in receive order without disclosing them in logs.".
-spec requests(fixture()) -> [captured()].
requests(#{capture := Table}) ->
    [Request || {_, Request} <- ets:tab2list(Table)].

-doc """
Without routes, serves controlled hold and chunked cases. With routes, serves only
the supplied paths, consuming each path's response steps in order. Optional
expect fields match exactly; expected headers are a subset with lowercase names.
Mismatches do not consume a step. assert_complete/1 reports mismatches and unused
steps without printing request values. Use only fake credentials with this fixture.
Observer events contain raw request data for test assertions; do not log them.
The returned cacerts can be PEM-encoded for curl from a test-profile shell.
""".
-spec start(options()) -> fixture().
start(Options) ->
    ok = validate_options(Options),
    SAN = #'Extension'{
        extnID = ?'id-ce-subjectAltName',
        extnValue = [{dNSName, "localhost"}],
        critical = false
    },
    Key = {namedCurve, ?secp256r1},
    TLS = public_key:pkix_test_data(#{
        root => [{key, Key}, {digest, sha256}],
        peer => [{key, Key}, {digest, sha256}, {extensions, [SAN]}]
    }),
    Name = make_ref(),
    Settings0 = maps:merge(#{observer => undefined}, maps:remove(routes, Options)),
    Scenario = start_scenario(Options),
    Settings = maps:merge(Settings0, Scenario),
    try
        start_listener(Name, TLS, Settings, Scenario)
    catch
        Class:Reason:Stack ->
            _ = cowboy:stop_listener(Name),
            stop_scenario(Scenario),
            erlang:raise(Class, Reason, Stack)
    end.

-spec start_listener(reference(), list(), settings(), #{scenario => pid()}) -> fixture().
start_listener(Name, TLS, Settings, Scenario) ->
    Dispatch = cowboy_router:compile([{'_', [{"/[...]", ?MODULE, Settings}]}]),
    SocketOpts = [{ip, {127, 0, 0, 1}}, {port, 0} | TLS],
    {ok, Listener} =
        case Settings of
            #{plain_http := true} ->
                cowboy:start_clear(
                    Name,
                    #{socket_opts => [{ip, {127, 0, 0, 1}}, {port, 0}]},
                    #{
                        env => #{dispatch => Dispatch},
                        max_keepalive => maps:get(max_keepalive, Settings, 1000)
                    }
                );
            _ ->
                start_origin_listener(Name, SocketOpts, Dispatch, Settings)
        end,
    case Scenario of
        #{scenario := Pid} -> ok = gen_server:call(Pid, {listener, Listener});
        #{} -> ok
    end,
    Port = integer_to_binary(ranch:get_port(Name)),
    Scheme =
        case maps:get(plain_http, Settings, false) of
            true -> <<"http">>;
            false -> <<"https">>
        end,
    maps:merge(Scenario, #{
        listener => Name,
        cacerts => proplists:get_value(cacerts, TLS),
        tls => TLS,
        url => <<Scheme/binary, "://localhost:", Port/binary, "/">>,
        wrong_host => <<Scheme/binary, "://127.0.0.1:", Port/binary, "/">>
    }).

start_origin_listener(Name, SocketOptions, Dispatch, Settings) ->
    case maps:get(http1_only, Settings, false) of
        false ->
            cowboy:start_tls(Name, #{socket_opts => SocketOptions}, #{
                env => #{dispatch => Dispatch}
            });
        true ->
            ranch:start_listener(
                Name,
                ranch_ssl,
                #{
                    connection_type => supervisor,
                    socket_opts => [{alpn_preferred_protocols, [<<"http/1.1">>]} | SocketOptions]
                },
                cowboy_tls,
                #{
                    connection_type => supervisor,
                    dynamic_buffer => false,
                    env => #{dispatch => Dispatch}
                }
            )
    end.

-spec stop(fixture()) -> ok.
stop(#{listener := Name} = Fixture) ->
    try
        case cowboy:stop_listener(Name) of
            ok -> ok;
            {error, not_found} -> ok
        end
    after
        stop_scenario(Fixture),
        case maps:find(capture, Fixture) of
            {ok, Table} ->
                _ = ets:delete(Table),
                ok;
            error ->
                ok
        end
    end.

-doc "Fails for scenario errors or unused response steps; never prints request/header values.".
-spec assert_complete(fixture()) -> ok.
assert_complete(#{scenario := Pid}) ->
    case gen_server:call(Pid, complete) of
        ok -> ok;
        {error, Diagnostic} -> error({fixture_scenario, Diagnostic})
    end;
assert_complete(_) ->
    ok.

-spec init(cowboy_req:req(), settings()) -> {ok, cowboy_req:req(), settings()}.
init(Req0, Settings) ->
    {Body, Req} = read_body(Req0, []),
    Info = #{
        method => cowboy_req:method(Req),
        path => cowboy_req:path(Req),
        query => cowboy_req:qs(Req),
        headers => cowboy_req:headers(Req),
        authorization => cowboy_req:header(<<"authorization">>, Req),
        body => Body,
        connection => maps:get(pid, Req),
        client_certificate => maps:get(cert, Req, undefined) =/= undefined,
        version => cowboy_req:version(Req)
    },
    notify(Settings, {fixture_request, self(), Info}),
    Path = cowboy_req:path(Req),
    Response = respond(Path, Req, Info, Settings),
    {ok, Response, Settings}.

-doc "Capture each canned request and select the next buffered or streaming response.".
-spec respond(binary(), cowboy_req:req(), request_info(), settings()) -> cowboy_req:req().
respond(_, Req, Info, #{capture := Table, replies := Replies}) ->
    Seen = capture(Table, Info),
    {Status, Fields, Body} = lists:nth(min(Seen, length(Replies)), Replies),
    Headers = canned_headers(Fields),
    {Cookies, Other} = maps:take(<<"set-cookie">>, Headers#{
        <<"set-cookie">> => maps:get(<<"set-cookie">>, Headers, [])
    }),
    cowboy_req:reply(Status, Other, Body, add_cookies(Cookies, Req));
respond(_, Req, Info, #{capture := Table, script := Script, owner := Owner}) ->
    _ = capture(Table, Info),
    _ =
        case lists:member(await_close, Script) of
            true ->
                Connection = maps:get(pid, Req),
                _ = spawn(fun() ->
                    Monitor = monitor(process, Connection),
                    receive
                        {'DOWN', Monitor, process, Connection, _} ->
                            Owner ! {anthropic_https_fixture, peer_closed}
                    end
                end);
            false ->
                ok
        end,
    stream_script(Script, Req, false);
respond(_, Req, Info, #{scenario := Pid}) ->
    case gen_server:call(Pid, {request, Info}) of
        {ok, #{status := Status, headers := Headers, body := Body, hold_open := true} = Response} ->
            Stream = cowboy_req:stream_reply(
                Status, Headers, add_cookies(maps:get(cookies, Response, []), Req)
            ),
            Steps =
                case maps:find(continuation, Response) of
                    {ok, Tail} -> [Body, await_continue, Tail, await_close];
                    error -> [Body, await_close]
                end,
            stream_script(Steps, Stream, true);
        {ok, #{status := Status, headers := Headers, body := Body} = Response} ->
            cowboy_req:reply(
                Status, Headers, Body, add_cookies(maps:get(cookies, Response, []), Req)
            );
        {error, Diagnostic} ->
            Body = iolist_to_binary(io_lib:format("Fixture scenario: ~p", [Diagnostic])),
            cowboy_req:reply(500, #{<<"content-type">> => <<"text/plain">>}, Body, Req)
    end;
respond(<<"/v1/hold">>, Req, _, Settings) ->
    receive
        release -> cowboy_req:reply(200, #{}, <<"released">>, Req)
    after 10000 ->
        notify(Settings, {fixture_expired, self()}),
        cowboy_req:reply(504, Req)
    end;
respond(<<"/v1/messages">>, Req, _, Settings) ->
    Stream = cowboy_req:stream_reply(200, #{<<"content-type">> => <<"text/event-stream">>}, Req),
    chunks(Stream, Settings);
respond(<<"/v1/messages/batches/b">>, Req, _, _) ->
    cowboy_req:reply(
        200,
        #{<<"content-type">> => <<"application/json">>, <<"request-id">> => <<"batch-retrieve">>},
        <<"{\"id\":\"b\",\"results_url\":\"/v1/chunks\"}">>,
        Req
    );
respond(<<"/v1/chunks">>, Req, _, Settings) ->
    Stream = cowboy_req:stream_reply(200, #{}, Req),
    notify(Settings, {fixture_stream, self()}),
    chunks(Stream, Settings);
respond(_, Req, _, _) ->
    cowboy_req:reply(404, #{}, <<>>, Req).

-doc "Emit separate Set-Cookie fields through the same Cowboy reply path for route and canned fixtures.".
-spec add_cookies([binary()], cowboy_req:req()) -> cowboy_req:req().
add_cookies(Cookies, Req) ->
    lists:foldl(
        fun(Cookie, Acc) ->
            [Name, Value] = binary:split(Cookie, <<"=">>),
            cowboy_req:set_resp_cookie(Name, Value, Acc)
        end,
        Req,
        Cookies
    ).

read_body(Req, Acc) ->
    case cowboy_req:read_body(Req) of
        {ok, Body, Next} -> {iolist_to_binary(lists:reverse([Body | Acc])), Next};
        {more, Body, Next} -> read_body(Next, [Body | Acc])
    end.

-doc "Store method, target, headers and bytes in the same shape as the original fixture.".
-spec capture(ets:tid(), request_info()) -> pos_integer().
capture(Table, #{method := Method, path := Path, query := Query, headers := Headers, body := Body}) ->
    Target =
        case Query of
            <<>> -> Path;
            _ -> <<Path/binary, "?", Query/binary>>
        end,
    true = ets:insert(
        Table,
        {erlang:unique_integer([monotonic]), #{
            method => binary_to_list(Method),
            uri => binary_to_list(Target),
            headers => [{binary_to_list(K), binary_to_list(V)} || {K, V} <- maps:to_list(Headers)],
            body => Body
        }}
    ),
    ets:info(Table, size).

-doc "Translate canned headers and preserve Cowboy's repeated Set-Cookie values.".
-spec canned_headers([{atom() | string(), string()}]) -> cowboy:http_headers().
canned_headers(Fields) ->
    lists:foldl(
        fun({Key, Value}, Acc) ->
            Bytes = iolist_to_binary(Value),
            case Key of
                "set-cookie" ->
                    maps:update_with(<<"set-cookie">>, fun(V) -> V ++ [Bytes] end, [Bytes], Acc);
                content_type ->
                    Acc#{<<"content-type">> => Bytes};
                _ when is_atom(Key) -> Acc#{atom_to_binary(Key) => Bytes};
                _ ->
                    Acc#{iolist_to_binary(Key) => Bytes}
            end
        end,
        #{},
        Fields
    ).

-doc "Write each scripted chunk separately and retain delays, abrupt disconnect and peer-close scenarios.".
-spec stream_script([script_step()], cowboy_req:req(), boolean()) -> cowboy_req:req().
stream_script([{delay, Ms} | Rest], Req, Started) ->
    timer:sleep(Ms),
    stream_script(Rest, Req, Started);
stream_script([close | _], Req, _) ->
    exit(maps:get(pid, Req), kill),
    Req;
stream_script([await_close | _], Req, _) ->
    receive
        stop -> Req
    after 10000 -> Req
    end;
stream_script([await_continue | Rest], Req, Started) ->
    receive
        fixture_continue -> stream_script(Rest, Req, Started)
    after 8000 ->
        exit(missing_fixture_continuation)
    end;
stream_script(Steps, Req, false) ->
    Stream = cowboy_req:stream_reply(200, #{<<"content-type">> => <<"text/event-stream">>}, Req),
    stream_script(Steps, Stream, true);
stream_script([headers | Rest], Req, true) ->
    stream_script(Rest, Req, true);
stream_script([Bytes | Rest], Req, true) when is_binary(Bytes) ->
    ok = cowboy_req:stream_body(Bytes, nofin, Req),
    stream_script(Rest, Req, true);
stream_script([], Req, true) ->
    ok = cowboy_req:stream_body(<<>>, fin, Req),
    Req.

-spec chunks(cowboy_req:req(), settings()) -> cowboy_req:req().
chunks(Req, Settings) ->
    receive
        {barrier, Ref, Caller} ->
            Caller ! {fixture_waiting, self(), Ref},
            chunks(Req, Settings);
        {chunk, Body} ->
            ok = cowboy_req:stream_body(Body, nofin, Req),
            notify(Settings, {fixture_chunk, self()}),
            chunks(Req, Settings);
        {finish, Body} ->
            ok = cowboy_req:stream_body(Body, fin, Req),
            Req;
        abort ->
            exit(maps:get(pid, Req), kill),
            Req
    after 10000 ->
        ok = cowboy_req:stream_body(<<>>, fin, Req),
        Req
    end.

notify(#{observer := undefined}, _) ->
    ok;
notify(#{observer := Observer}, Message) ->
    Observer ! Message,
    ok.

-spec validate_options(options()) -> ok.
validate_options(Options) ->
    Valid =
        is_map(Options) andalso
            is_boolean(maps:get(plain_http, Options, false)) andalso
            is_boolean(maps:get(http1_only, Options, false)) andalso
            is_integer(maps:get(max_keepalive, Options, 1000)) andalso
            maps:get(max_keepalive, Options, 1000) > 0 andalso
            lists:all(
                fun(Key) ->
                    lists:member(Key, [routes, observer, plain_http, http1_only, max_keepalive])
                end,
                maps:keys(Options)
            ) andalso
            valid_routes(maps:get(routes, Options, #{})),
    case Valid of
        true -> ok;
        false -> error(invalid_fixture_options)
    end.

-spec valid_routes(term()) -> boolean().
valid_routes(Routes) when is_map(Routes) ->
    lists:all(
        fun
            ({<<"/", _/binary>>, Steps}) when is_list(Steps) ->
                lists:all(fun valid_step/1, Steps);
            (_) ->
                false
        end,
        maps:to_list(Routes)
    );
valid_routes(_) ->
    false.

-spec valid_step(term()) -> boolean().
valid_step(#{response := #{status := Status, headers := Headers, body := Body} = Response} = Step) ->
    lists:all(
        fun(K) ->
            lists:member(K, [expect, response])
        end,
        maps:keys(Step)
    ) andalso
        (maps:keys(Response) -- [status, headers, body, cookies, hold_open, continuation]) =:= [] andalso
        is_boolean(maps:get(hold_open, Response, false)) andalso
        valid_continuation(Response) andalso
        valid_cookies(maps:get(cookies, Response, [])) andalso is_integer(Status) andalso
        Status >= 200 andalso Status =< 599 andalso is_binary(Body) andalso
        valid_headers(Headers) andalso valid_expectation(maps:get(expect, Step, #{}));
valid_step(_) ->
    false.

-doc "Allow a controlled second streaming chunk only on an explicitly held response.".
-spec valid_continuation(response()) -> boolean().
valid_continuation(#{continuation := Tail, hold_open := true}) ->
    is_binary(Tail);
valid_continuation(Response) ->
    not maps:is_key(continuation, Response).

-doc "Validate the small test fixture cookie representation before starting a listener.".
-spec valid_cookies(term()) -> boolean().
valid_cookies(Cookies) when is_list(Cookies) ->
    lists:all(
        fun
            (Cookie) when is_binary(Cookie) ->
                case binary:split(Cookie, <<"=">>) of
                    [<<_, _/binary>>, _] -> true;
                    _ -> false
                end;
            (_) ->
                false
        end,
        Cookies
    );
valid_cookies(_) ->
    false.

-spec valid_expectation(term()) -> boolean().
valid_expectation(Expected) when is_map(Expected) ->
    lists:all(
        fun
            ({headers, Headers}) ->
                valid_headers(Headers);
            ({K, V}) ->
                lists:member(K, [method, query, body]) andalso is_binary(V)
        end,
        maps:to_list(Expected)
    );
valid_expectation(_) ->
    false.

-spec valid_headers(term()) -> boolean().
valid_headers(Headers) when is_map(Headers) ->
    lists:all(
        fun
            ({Name, Value}) when is_binary(Name), is_binary(Value), byte_size(Name) > 0 ->
                string:lowercase(Name) =:= Name andalso
                    binary:match(Name, [<<"\r">>, <<"\n">>]) =:= nomatch andalso
                    binary:match(Value, [<<"\r">>, <<"\n">>]) =:= nomatch;
            (_) ->
                false
        end,
        maps:to_list(Headers)
    );
valid_headers(_) ->
    false.

-spec start_scenario(options()) -> #{scenario => pid()}.
start_scenario(#{routes := Routes}) ->
    {ok, Pid} = gen_server:start(?MODULE, Routes, []),
    #{scenario => Pid};
start_scenario(_) ->
    #{}.

-spec stop_scenario(fixture() | #{scenario => pid()}) -> ok.
stop_scenario(#{scenario := Pid}) ->
    try
        gen_server:stop(Pid, normal, 1000)
    catch
        exit:noproc -> ok;
        %% Listener DOWN can win after the system termination request was queued.
        exit:{normal, {sys, terminate, [Pid, normal, 1000]}} -> ok
    end;
stop_scenario(_) ->
    ok.

-spec init(routes()) -> {ok, scenario_state()}.
init(Routes) ->
    {ok, #{routes => Routes, errors => [], listener_monitor => undefined}}.

-spec handle_call(term(), gen_server:from(), scenario_state()) ->
    {reply, term(), scenario_state()}.
handle_call({listener, Pid}, _, State) ->
    {reply, ok, State#{listener_monitor := monitor(process, Pid)}};
handle_call({request, Info}, _, #{routes := Routes, errors := Errors} = State) ->
    Path = maps:get(path, Info),
    case select_response(Path, Info, Routes) of
        {ok, Response, Next} -> {reply, {ok, Response}, State#{routes := Next}};
        {error, Diagnostic} -> {reply, {error, Diagnostic}, State#{errors := [Diagnostic | Errors]}}
    end;
handle_call(complete, _, #{routes := Routes, errors := Errors} = State) ->
    Remaining = maps:filtermap(
        fun(_, Steps) ->
            case length(Steps) of
                0 -> false;
                N -> {true, N}
            end
        end,
        Routes
    ),
    Result =
        case {Errors, map_size(Remaining)} of
            {[], 0} -> ok;
            _ -> {error, #{errors => lists:reverse(Errors), remaining => Remaining}}
        end,
    {reply, Result, State};
handle_call(_, _, State) ->
    {reply, {error, unsupported_scenario_call}, State}.

-spec handle_cast(term(), scenario_state()) -> {noreply, scenario_state()}.
handle_cast(_, State) ->
    {noreply, State}.

-spec handle_info(term(), scenario_state()) ->
    {stop, normal, scenario_state()} | {noreply, scenario_state()}.
handle_info({'DOWN', M, process, _, _}, #{listener_monitor := M} = State) ->
    {stop, normal, State};
handle_info(_, State) ->
    {noreply, State}.

-doc "Scenario settings and request values must not appear in OTP status/crash diagnostics.".
-spec format_status(map()) -> map().
format_status(Status) ->
    maps:map(
        fun(_, _) ->
            redacted
        end,
        Status
    ).

-spec select_response(binary(), request_info(), routes()) ->
    {ok, response(), routes()} | {error, diagnostic()}.
select_response(Path, Info, Routes) ->
    case maps:find(Path, Routes) of
        error ->
            {error, #{kind => unknown_route}};
        {ok, []} ->
            {error, #{kind => exhausted_route, route => Path}};
        {ok, [#{response := Response} = Step | Rest]} ->
            case mismatches(maps:get(expect, Step, #{}), Info) of
                [] -> {ok, Response, Routes#{Path := Rest}};
                Fields -> {error, #{kind => request_mismatch, route => Path, fields => Fields}}
            end
    end.

-spec mismatches(expectation(), request_info()) -> [method | query | body | {headers, binary()}].
mismatches(Expected, Info) ->
    lists:append([
        case K of
            headers ->
                [
                    {headers, Name}
                 || {Name, Value} <- lists:sort(maps:to_list(V)),
                    maps:get(Name, maps:get(headers, Info), undefined) =/= Value
                ];
            _ ->
                case maps:get(K, Info) =:= V of
                    true -> [];
                    false -> [K]
                end
        end
     || {K, V} <- lists:sort(maps:to_list(Expected))
    ]).
