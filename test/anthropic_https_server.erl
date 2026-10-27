%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT
%%
%% Licensed under the MIT License. See LICENSE in the project root.

-module(anthropic_https_server).
-export([start/1, start/2, stop/1]).

start(DataDir) ->
    start(DataDir, [<<"HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok">>]).

start(DataDir, Response) ->
    {ok, Listen} = ssl:listen(0, [
        binary, {active, false}, {packet, http_bin}, {ip, {127, 0, 0, 1}}, {reuseaddr, true},
        {certfile, filename:join(DataDir, "cert.pem")},
        {keyfile, filename:join(DataDir, "key.pem")}
    ]),
    {ok, {_, Port}} = ssl:sockname(Listen),
    Pid = spawn(fun() ->
        receive start -> accept(Listen, Response) end
    end),
    ok = ssl:controlling_process(Listen, Pid),
    Pid ! start,
    {ok, {Listen, Pid}, Port}.

stop({Listen, Pid}) ->
    ssl:close(Listen),
    exit(Pid, shutdown),
    ok.

accept(Listen, Response) ->
    case ssl:transport_accept(Listen) of
        {ok, Socket} ->
            case ssl:handshake(Socket, 5000) of
                {ok, Connection} ->
                    respond(Connection, Response),
                    accept(Listen, Response);
                {error, _} ->
                    ssl:close(Socket),
                    accept(Listen, Response)
            end;
        {error, closed} -> ok;
        {error, _} -> accept(Listen, Response)
    end.

%% Discard request headers and return the fixed response, then close.
respond(Socket, Response) ->
    case ssl:recv(Socket, 0, 5000) of
        {ok, http_eoh} ->
            lists:foreach(fun(Part) -> ssl:send(Socket, Part) end, Response),
            ssl:close(Socket);
        {ok, _} -> respond(Socket, Response);
        {error, _} -> ssl:close(Socket)
    end.