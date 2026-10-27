%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT
%%
%% Licensed under the MIT License. See LICENSE in the project root.

-module(anthropic_https_server).
-export([start/1, start/2, stop/1]).

start(DataDir) ->
    start(DataDir, [<<"HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok">>]).

start(DataDir, Response) ->
    anthropic_http_server:start(ssl, [
        {certfile, filename:join(DataDir, "cert.pem")},
        {keyfile, filename:join(DataDir, "key.pem")}
    ], Response).

stop(Server) -> anthropic_http_server:stop(Server).
