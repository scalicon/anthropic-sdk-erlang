%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT
%%
%% Licensed under the MIT License. See LICENSE in the project root.

-module(anthropic_stream_server).
-export([start/1, stop/1]).

start(DataDir) ->
    anthropic_https_server:start(DataDir, {raw, [
        <<"HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n">>,
        chunk(<<"data: hello\n\n">>),
        chunk(<<"data: done\n\n">>),
        <<"0\r\n\r\n">>
    ]}).

stop(Server) -> anthropic_https_server:stop(Server).

chunk(Data) ->
    [integer_to_list(byte_size(Data), 16), "\r\n", Data, "\r\n"].
