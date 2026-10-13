%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT
%%
%% Licensed under the MIT License. See LICENSE in the project root.

-module(anthropic_http_server).
-export([start/0, start/3, stop/1]).

start() ->
    start(gen_tcp, [], [<<"HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok">>]).

start(Transport, Options, Response) ->
    {ok, Listen} = Transport:listen(0, [binary, {active, false},
        {packet, http_bin}, {ip, {127, 0, 0, 1}}, {reuseaddr, true} | Options]),
    {ok, {_, Port}} = case Transport of
        gen_tcp -> inet:sockname(Listen);
        ssl -> ssl:sockname(Listen)
    end,
    Pid = spawn(fun() ->
        receive start -> accept(Transport, Listen, Response) end
    end),
    ok = Transport:controlling_process(Listen, Pid),
    Pid ! start,
    {ok, {Transport, Listen, Pid}, Port}.

stop({Transport, Listen, Pid}) ->
    Transport:close(Listen),
    exit(Pid, shutdown),
    ok.

accept(Transport, Listen, Response) ->
    Result = case Transport of
        gen_tcp -> gen_tcp:accept(Listen);
        ssl ->
            case ssl:transport_accept(Listen) of
                {ok, Socket} ->
                    case ssl:handshake(Socket, 5000) of
                        {ok, _} = OK -> OK;
                        Error -> ssl:close(Socket), Error
                    end;
                Error -> Error
            end
    end,
    case Result of
        {ok, Connection} ->
            respond(Transport, Connection, Response),
            accept(Transport, Listen, Response);
        {error, closed} -> ok;
        {error, _} -> accept(Transport, Listen, Response)
    end.

%% Discard request headers and return the fixed response, then close.
respond(Transport, Socket, Response) ->
    case Transport:recv(Socket, 0, 5000) of
        {ok, http_eoh} ->
            lists:foreach(fun(Part) -> Transport:send(Socket, Part) end, Response),
            Transport:close(Socket);
        {ok, _} -> respond(Transport, Socket, Response);
        {error, _} -> Transport:close(Socket)
    end.
