%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT

-module(anthropic_stream_server).
-behaviour(httpd).

-moduledoc """
Local `anthropic_https_server` that answers every request with a
`text/event-stream` body delivered as a script says, one write at a time.

`httpd` sends a body whole, so this module writes the answer itself from
`do/1`, with `httpd_socket:deliver/3`, and tells `httpd` it is already sent.
The script is a list of steps, run in order for each request:

  * a binary is sent as one chunk of the body, with the response headers
    before it when they have not been sent yet;
  * `headers` sends the response headers now, so that a pause can follow
    them before the first chunk;
  * `{delay, Ms}` waits before the next step;
  * `close` ends the request without ending the body, so `httpd` closes
    the connection;
  * `await_close` keeps the answer open until the client closes the
    connection, then sends `{anthropic_stream_server, peer_closed}` to the
    process that started the server.

When the script ends the body is ended and the connection closed. How the
chunks are split into TLS records and `httpc` messages is not guaranteed, so
assert on the decoded events, not on how they arrived.
""".

-export([start/2, start/3, stop/1]).
-export([do/1, store/2]).

-include_lib("inets/include/httpd.hrl").

-doc "`start(CertsDir, Script)` with the certificate of the positive cases, `cert.pem`.".
start(CertsDir, Script) ->
    start(CertsDir, "cert.pem", Script).

-doc """
Starts a server with `CertFile` of `CertsDir` that runs `Script` for every
request. Returns `{ok, Server, Port}`.
""".
start(CertsDir, CertFile, Script) ->
    anthropic_https_server:start(CertsDir, ?MODULE, [
        {certfile, CertFile}, {script, Script}, {owner, self()}
    ]).

-doc "Stops a server started by this module.".
stop(Server) ->
    anthropic_https_server:stop(Server).

%% ===================
%% httpd callbacks
%% ===================

store({script, _} = Option, _) ->
    {ok, Option};
store({owner, _} = Option, _) ->
    {ok, Option};
store({requests, _} = Option, _) ->
    {ok, Option}.

%% The published httpd callback also supports a legacy property-list input.
%% That form supplies no request socket or config database for this fixture.
do(Props) when is_list(Props) ->
    {proceed, proplists:get_value(data, Props, [])};
do(#mod{config_db = ConfigDB, socket_type = SocketType, socket = Socket, data = Data} = Mod) ->
    _ = anthropic_https_server:record_request(Mod),
    Headers = <<
        "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\n"
        "Transfer-Encoding: chunked\r\nConnection: close\r\n\r\n"
    >>,
    run(
        {SocketType, Socket},
        httpd_util:lookup(ConfigDB, script),
        Headers,
        httpd_util:lookup(ConfigDB, owner)
    ),
    {proceed, [{response, {already_sent, 200, 0}} | Data]}.

%% ===================
%% Internal functions
%% ===================

%% `Headers` is what is still to be sent before the first chunk: the response
%% headers, then nothing. They go in a write of their own. Note that `httpc`
%% holds back body bytes it reads together with the headers until more
%% arrive, so a script that must get a chunk through before a pause or a
%% close sends `headers`, waits, then the chunk. A send that fails because
%% the client has gone ends the script.
run(Socket, [Chunk | Rest], Headers, Owner) when is_binary(Chunk) ->
    Size = integer_to_binary(byte_size(Chunk), 16),
    case send(Socket, [Headers, [Size, "\r\n", Chunk, "\r\n"]]) of
        ok -> run(Socket, Rest, <<>>, Owner);
        socket_closed -> ok
    end;
run(Socket, [headers | Rest], Headers, Owner) ->
    case send(Socket, [Headers]) of
        ok -> run(Socket, Rest, <<>>, Owner);
        socket_closed -> ok
    end;
run(Socket, [{delay, Ms} | Rest], Headers, Owner) ->
    timer:sleep(Ms),
    run(Socket, Rest, Headers, Owner);
run(_, [close | _], _, _) ->
    ok;
run({{ssl, _}, Socket}, [await_close | _], _, Owner) ->
    %% The socket is passive while `do/1` runs; the close of the client is
    %% a message once it is active.
    ok = ssl:setopts(Socket, [{active, once}]),
    receive
        {ssl_closed, Socket} -> ok
    end,
    Owner ! {?MODULE, peer_closed},
    ok;
run(Socket, [], Headers, _) ->
    _ = send(Socket, [Headers, "0\r\n\r\n"]),
    ok.

%% Sends each non-empty part of `Parts` as a write of its own.
send({SocketType, Socket}, Parts) ->
    lists:foldl(
        fun
            (<<>>, Result) ->
                Result;
            (Part, ok) ->
                httpd_socket:deliver(SocketType, Socket, Part);
            (_, Error) ->
                Error
        end,
        ok,
        Parts
    ).
