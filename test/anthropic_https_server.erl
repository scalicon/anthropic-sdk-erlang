%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT
%%
%% Licensed under the MIT License. See LICENSE in the project root.

-module(anthropic_https_server).

-export([start/2, stop/1]).
-export([do/1]).

-include_lib("inets/include/httpd.hrl").

start(DataDir, Response) ->
    Root = filename:absname(DataDir),
    {ok, Pid} = inets:start(httpd, [
        {server_name, "localhost"},
        {server_root, Root},
        {document_root, Root},
        {bind_address, {127, 0, 0, 1}},
        {port, 0},
        {keep_alive, false},
        {modules, [?MODULE]},
        {socket_type, {ssl, [
            {certfile, filename:join(Root, "cert.pem")},
            {keyfile, filename:join(Root, "key.pem")}
        ]}}
    ]),
    ets:new(?MODULE, [named_table, public, ordered_set]),
    ets:insert(?MODULE, {default, Response}),
    [{port, Port}] = httpd:info(Pid, [port]),
    {ok, Pid, Port}.

stop(Pid) ->
    ets:delete(?MODULE),
    inets:stop(httpd, Pid).

%% Every request gets the Response given to start/2: {Code, Headers, Body}, or
%% {raw, iodata()} to send those bytes as they are (chunked streams, malformed answers).
do(#mod{socket_type = SocketType, socket = Socket, data = Data}) ->
    case ets:lookup_element(?MODULE, default, 2) of
        {raw, Bytes} ->
            httpd_socket:deliver(SocketType, Socket, Bytes),
            {proceed, [{response, {already_sent, 200, iolist_size(Bytes)}} | Data]};
        {Code, RespHeaders, Body} ->
            All = [{code, Code}, {content_length, integer_to_list(byte_size(Body))} | RespHeaders],
            {proceed, [{response, {response, All, Body}} | Data]}
    end.
