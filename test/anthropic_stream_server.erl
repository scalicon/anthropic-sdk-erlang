%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT
%%
%% Licensed under the MIT License. See LICENSE in the project root.

-module(anthropic_stream_server).

-moduledoc """
Local `anthropic_https_server` that answers with a `text/event-stream` body.

`httpd` sends the body whole, so how it is split into chunks is up to TLS.
Events split across chunks are covered by the `sse_split_chunks` case of
`anthropic_client_stream_SUITE`.
""".

-export([start/2, stop/1]).

-doc "Starts a server that answers every request with `Body`, and returns `{ok, Server, Port}`.".
start(DataDir, Body) ->
    anthropic_https_server:start(DataDir, {200, [{content_type, "text/event-stream"}], Body}).

-doc "Stops a server started by this module.".
stop(Server) -> anthropic_https_server:stop(Server).
