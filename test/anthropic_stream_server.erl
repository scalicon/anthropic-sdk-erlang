%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT
%%
%% Licensed under the MIT License. See LICENSE in the project root.

-module(anthropic_stream_server).
-export([start/1, stop/1]).

start(DataDir) ->
    anthropic_https_server:start(DataDir,
        {200, [{content_type, "text/event-stream"}], <<"data: hello\n\ndata: done\n\n">>}).

stop(Server) -> anthropic_https_server:stop(Server).
