%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_connection_events).

-moduledoc """
Internal Gun PID registration before networking, so worker failure cannot leave
an untracked connection. await_up would observe readiness too late for this role.
Only connect failures, socket ownership and stream cancellation cross the worker boundary.
Other callbacks delegate to Gun defaults.
""".

-behaviour(gun_event).

-export([
    init/2,
    domain_lookup_start/2,
    domain_lookup_end/2,
    connect_start/2,
    connect_end/2,
    tls_handshake_start/2,
    tls_handshake_end/2,
    request_start/2,
    request_headers/2,
    request_end/2,
    push_promise_start/2,
    push_promise_end/2,
    response_start/2,
    response_inform/2,
    response_headers/2,
    response_trailers/2,
    response_end/2,
    ws_upgrade/2,
    ws_recv_frame_start/2,
    ws_recv_frame_header/2,
    ws_recv_frame_end/2,
    ws_send_frame_start/2,
    ws_send_frame_end/2,
    protocol_changed/2,
    origin_changed/2,
    cancel/2,
    disconnect/2,
    terminate/2
]).

-doc "Gun cannot start networking unless the live attempt has registered its PID and monitor.".
-spec init(
    gun_event:init_event(),
    {pid(), reference(), reference(), pid()}
) -> pid().
init(_, {Coordinator, Attempt, Lease, Worker}) ->
    case gen_server:call(Coordinator, {connection_started, Attempt, Lease, Worker, self()}, 1000) of
        ok -> Worker;
        _ -> exit(shutdown)
    end.

-doc "Delegate domain lookup start to the default Gun handler.".
-spec domain_lookup_start(gun_event:domain_lookup_event(), pid()) -> pid().
domain_lookup_start(E, S) ->
    gun_default_event_h:domain_lookup_start(E, S).

-doc "Report DNS timeout before delegating.".
-spec domain_lookup_end(gun_event:domain_lookup_event(), pid()) -> pid().
domain_lookup_end(E, S) ->
    connect_error(maps:get(error, E, undefined), S),
    gun_default_event_h:domain_lookup_end(E, S).

-doc "Delegate connect start to the default Gun handler.".
-spec connect_start(gun_event:connect_event(), pid()) -> pid().
connect_start(E, S) ->
    gun_default_event_h:connect_start(E, S).

-doc "Remember the owned TCP socket and report a timeout.".
-spec connect_end(gun_event:connect_event(), pid()) -> pid().
connect_end(E, S) ->
    %% Gun exposes the pre-TLS TCP socket in this public event. Retaining its
    %% identity lets the owner abort a blocked physical connection without
    %% inspecting opaque SSL records or leaving a blocked TLS sender behind.
    case maps:find(socket, E) of
        {ok, Socket} -> notify_worker(S, {connection_socket, self(), Socket});
        error -> ok
    end,
    connect_error(maps:get(error, E, undefined), S),
    gun_default_event_h:connect_end(E, S).

-doc "Delegate tls handshake start to the default Gun handler.".
-spec tls_handshake_start(gun_event:tls_handshake_event(), pid()) -> pid().
tls_handshake_start(E, S) ->
    gun_default_event_h:tls_handshake_start(E, S).

-doc "Report the TLS alert or handshake timeout without raw event data.".
-spec tls_handshake_end(gun_event:tls_handshake_event(), pid()) -> pid().
tls_handshake_end(E, S) ->
    case maps:find(error, E) of
        {ok, {tls_alert, Alert}} -> notify_worker(S, {connection_tls_error, self(), Alert});
        _ -> ok
    end,
    connect_error(maps:get(error, E, undefined), S),
    gun_default_event_h:tls_handshake_end(E, S).

-doc "Delegate request start to the default Gun handler.".
-spec request_start(gun_event:request_start_event(), pid()) -> pid().
request_start(E, S) ->
    gun_default_event_h:request_start(E, S).

-doc "Record that Gun attempted a wire send, then invoke its default handler.".
-spec request_headers(gun_event:request_start_event(), pid()) -> pid().
request_headers(E, S) ->
    case maps:get(reply_to, E) of
        {_, [anthropic_wire, _, Sent | _]} -> ok = atomics:put(Sent, 1, 1);
        _ -> ok
    end,
    gun_default_event_h:request_headers(E, S).

-doc "Delegate request end to the default Gun handler.".
-spec request_end(gun_event:request_end_event(), pid()) -> pid().
request_end(E, S) ->
    gun_default_event_h:request_end(E, S).

-doc "Delegate push promise start to the default Gun handler.".
-spec push_promise_start(gun_event:push_promise_start_event(), pid()) -> pid().
push_promise_start(E, S) ->
    gun_default_event_h:push_promise_start(E, S).

-doc "Delegate push promise end to the default Gun handler.".
-spec push_promise_end(gun_event:push_promise_end_event(), pid()) -> pid().
push_promise_end(E, S) ->
    gun_default_event_h:push_promise_end(E, S).

-doc "Delegate response start to the default Gun handler.".
-spec response_start(gun_event:response_start_event(), pid()) -> pid().
response_start(E, S) ->
    gun_default_event_h:response_start(E, S).

-doc "Delegate response inform to the default Gun handler.".
-spec response_inform(gun_event:response_headers_event(), pid()) -> pid().
response_inform(E, S) ->
    gun_default_event_h:response_inform(E, S).

-doc "Delegate response headers to the default Gun handler.".
-spec response_headers(gun_event:response_headers_event(), pid()) -> pid().
response_headers(E, S) ->
    gun_default_event_h:response_headers(E, S).

-doc "Delegate response trailers to the default Gun handler.".
-spec response_trailers(gun_event:response_trailers_event(), pid()) -> pid().
response_trailers(E, S) ->
    gun_default_event_h:response_trailers(E, S).

-doc "Delegate response end to the default Gun handler.".
-spec response_end(gun_event:response_end_event(), pid()) -> pid().
response_end(E, S) ->
    gun_default_event_h:response_end(E, S).

-doc "Delegate ws upgrade to the default Gun handler.".
-spec ws_upgrade(gun_event:ws_upgrade_event(), pid()) -> pid().
ws_upgrade(E, S) ->
    gun_default_event_h:ws_upgrade(E, S).

-doc "Delegate ws recv frame start to the default Gun handler.".
-spec ws_recv_frame_start(gun_event:ws_recv_frame_start_event(), pid()) -> pid().
ws_recv_frame_start(E, S) ->
    gun_default_event_h:ws_recv_frame_start(E, S).

-doc "Delegate ws recv frame header to the default Gun handler.".
-spec ws_recv_frame_header(gun_event:ws_recv_frame_header_event(), pid()) -> pid().
ws_recv_frame_header(E, S) ->
    gun_default_event_h:ws_recv_frame_header(E, S).

-doc "Delegate ws recv frame end to the default Gun handler.".
-spec ws_recv_frame_end(gun_event:ws_recv_frame_end_event(), pid()) -> pid().
ws_recv_frame_end(E, S) ->
    gun_default_event_h:ws_recv_frame_end(E, S).

-doc "Delegate ws send frame start to the default Gun handler.".
-spec ws_send_frame_start(gun_event:ws_send_frame_event(), pid()) -> pid().
ws_send_frame_start(E, S) ->
    gun_default_event_h:ws_send_frame_start(E, S).

-doc "Delegate ws send frame end to the default Gun handler.".
-spec ws_send_frame_end(gun_event:ws_send_frame_event(), pid()) -> pid().
ws_send_frame_end(E, S) ->
    gun_default_event_h:ws_send_frame_end(E, S).

-doc "Delegate protocol changed to the default Gun handler.".
-spec protocol_changed(gun_event:protocol_changed_event(), pid()) -> pid().
protocol_changed(E, S) ->
    gun_default_event_h:protocol_changed(E, S).

-doc "Delegate origin changed to the default Gun handler.".
-spec origin_changed(gun_event:origin_changed_event(), pid()) -> pid().
origin_changed(E, S) ->
    gun_default_event_h:origin_changed(E, S).

-doc "Acknowledge cancellation of the identified stream.".
-spec cancel(gun_event:cancel_event(), pid()) -> pid().
cancel(#{stream_ref := Stream} = E, S) ->
    notify_worker(S, {stream_cancelled, self(), Stream}),
    gun_default_event_h:cancel(E, S).

-doc "Delegate disconnect to the default Gun handler.".
-spec disconnect(gun_event:disconnect_event(), pid()) -> pid().
disconnect(E, S) ->
    gun_default_event_h:disconnect(E, S).

-doc "Delegate terminate to the default Gun handler.".
-spec terminate(gun_event:terminate_event(), pid()) -> pid().
terminate(E, S) ->
    gun_default_event_h:terminate(E, S).

-doc "Forward a connect-phase timeout without exposing event payloads.".
-spec connect_error(term(), pid()) -> ok.
connect_error(Timeout, Worker) when Timeout =:= timeout; Timeout =:= {error, timeout} ->
    notify_worker(Worker, {connection_connect_timeout, self()});
connect_error(_, _) ->
    ok.

-type worker_event() ::
    {connection_socket, pid(), inet:socket()}
    | {connection_tls_error, pid(), {atom(), string()}}
    | {stream_cancelled, pid(), gun:stream_ref()}
    | {connection_connect_timeout, pid()}.

-doc "Deliver only the lifecycle identities or sanitized error needed by the connection worker.".
-spec notify_worker(pid(), worker_event()) -> ok.
notify_worker(Worker, Event) ->
    Worker ! Event,
    ok.
