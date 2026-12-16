%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_connection_worker).

-moduledoc """
Owns one direct Gun connection. The coordinator links to and monitors the
worker. The worker observes both the coordinator and Gun and retires Gun
before terminating. Request payloads belong to the request driver.
""".

-export([start_link/1, init/1]).
-export_type([opening/0]).

-type opening() :: #{
    coordinator_pid := pid(),
    attempt_ref := reference(),
    lease_ref := reference(),
    url := binary(),
    connect_ms := timeout(),
    protocols := [http | http2, ...],
    tls_opts := [ssl:tls_client_option()]
}.
-type state() :: #{
    coordinator := pid(),
    monitor := reference(),
    attempt := reference(),
    lease := reference(),
    gun := pid(),
    gun_monitor := reference(),
    ready := boolean(),
    stopping := boolean(),
    connect_deadline := integer() | infinity,
    tcp_socket => inet:socket()
}.

-doc "Link the worker to the coordinator and acknowledge registration before opening Gun.".
-spec start_link(opening()) -> {ok, pid()} | {error, term()}.
start_link(Opening) ->
    proc_lib:start_link(?MODULE, init, [Opening], infinity).

-doc "Monitor the coordinator before opening the network connection.".
-spec init(opening()) -> no_return().
init(#{coordinator_pid := Coordinator, attempt_ref := Attempt, lease_ref := Lease} = Opening) ->
    process_flag(trap_exit, true),
    Monitor = monitor(process, Coordinator),
    proc_lib:init_ack({ok, self()}),
    Deadline = connect_deadline(maps:get(connect_ms, Opening)),
    case open(Opening) of
        {ok, Gun} ->
            loop(#{
                coordinator => Coordinator,
                monitor => Monitor,
                attempt => Attempt,
                lease => Lease,
                gun => Gun,
                gun_monitor => monitor(process, Gun),
                ready => false,
                stopping => false,
                connect_deadline => Deadline
            });
        {error, timeout} ->
            Coordinator ! {connection_timeout, Attempt, Lease, self(), connect},
            exit(normal);
        {error, _} ->
            Coordinator ! {connection_failed, Attempt, Lease, self()},
            exit(normal)
    end.

-doc "Start a single connect budget covering DNS, TCP, and TLS phases.".
-spec connect_deadline(timeout()) -> integer() | infinity.
connect_deadline(infinity) -> infinity;
connect_deadline(Ms) -> erlang:monotonic_time(millisecond) + Ms.

-doc "Wait only as long as remains before connection readiness.".
-spec connect_wait(state()) -> timeout().
connect_wait(#{ready := true}) ->
    infinity;
connect_wait(#{stopping := true}) ->
    infinity;
connect_wait(#{connect_deadline := infinity}) ->
    infinity;
connect_wait(#{connect_deadline := Deadline}) ->
    max(0, Deadline - erlang:monotonic_time(millisecond)).

-doc "Open a direct connection with Gun replay disabled and explicit TLS verification.".
-spec open(opening()) -> {ok, pid()} | {error, term()}.
open(#{connect_ms := 0}) ->
    {error, timeout};
open(#{
    coordinator_pid := Coordinator,
    attempt_ref := Attempt,
    lease_ref := Lease,
    url := URL,
    connect_ms := Connect,
    protocols := Protocols,
    tls_opts := TLS
}) ->
    #{host := Host, scheme := Scheme} = URI = uri_string:parse(URL),
    case socket_options(Scheme, Connect, Protocols, TLS) of
        {error, _} = Error ->
            Error;
        {DefaultPort, SocketOptions} ->
            Options = #{
                supervise => false,
                retry => 0,
                domain_lookup_timeout => Connect,
                connect_timeout => Connect,
                http2_opts => #{
                    notify_settings_changed => true,
                    initial_stream_window_size => 65536,
                    stream_window_margin_size => 16384,
                    initial_connection_window_size => 262144,
                    max_frame_size_received => 16384
                },
                event_handler =>
                    {anthropic_connection_events, {Coordinator, Attempt, Lease, self()}}
            },
            gun:open(
                binary_to_list(Host),
                maps:get(port, URI, DefaultPort),
                maps:merge(Options, SocketOptions)
            )
    end.

-doc "Require TLS for HTTP/2, with mandatory peer verification and no h2c upgrade.".
-spec socket_options(binary(), timeout(), [http | http2, ...], [ssl:tls_client_option()]) ->
    {inet:port_number(), gun:opts()} | {error, unsupported_protocol}.
socket_options(<<"http">>, _, [http], _) ->
    {80, #{transport => tcp, protocols => [http]}};
socket_options(<<"http">>, _, _, _) ->
    {error, unsupported_protocol};
socket_options(<<"https">>, Connect, Protocols, TLS) ->
    {443, #{
        transport => tls,
        protocols => Protocols,
        tls_opts => [{verify, verify_peer} | proplists:delete(verify, TLS)],
        tls_handshake_timeout => Connect
    }}.

-doc "Relay Gun lifecycle identities and wait for process termination during retirement.".
-spec loop(state()) -> no_return().
loop(
    #{
        coordinator := Coordinator,
        monitor := Monitor,
        attempt := Attempt,
        lease := Lease,
        gun := Gun,
        gun_monitor := GunMonitor,
        stopping := Stopping
    } = State
) ->
    receive
        {gun_up, Gun, Protocol} when
            not Stopping, Protocol =:= http; not Stopping, Protocol =:= http2
        ->
            Coordinator ! {connection_ready, Attempt, Lease, self(), Gun, #{protocol => Protocol}},
            loop(State#{ready := true});
        {gun_notify, Gun, settings_changed, Settings} ->
            Coordinator ! {connection_settings, Attempt, self(), Settings},
            loop(State);
        {stream_cancelled, Gun, Stream} ->
            Coordinator ! {connection_stream_done, Attempt, self(), {cancelled, Stream}},
            loop(State);
        {cancel_stream, Stream} ->
            ok = gun:cancel(Gun, Stream),
            loop(State);
        {gun_error, Gun, Stream, {badstate, "The stream cannot be found."}} when
            map_get(ready, State)
        ->
            Coordinator ! {connection_stream_done, Attempt, self(), {cancelled, Stream}},
            loop(State);
        {connection_tls_error, Gun, Alert} when not Stopping ->
            Coordinator ! {connection_tls_error, Attempt, Lease, self(), Alert},
            loop(stop(State));
        {gun_down, Gun, _, _, _} ->
            Coordinator ! {connection_failed, Attempt, Lease, self()},
            loop(stop(State));
        {gun_error, Gun, _} ->
            Coordinator ! {connection_failed, Attempt, Lease, self()},
            loop(stop(State));
        {connection_connect_timeout, Gun} when not Stopping, not map_get(ready, State) ->
            Coordinator ! {connection_timeout, Attempt, Lease, self(), connect},
            loop(stop(State));
        {connection_socket, Gun, Socket} ->
            case Stopping of
                true -> close_socket(Socket);
                false -> ok
            end,
            loop(State#{tcp_socket => Socket});
        {'DOWN', GunMonitor, process, Gun, _} ->
            close_socket(maps:get(tcp_socket, State, undefined)),
            exit(normal);
        {'DOWN', Monitor, process, Coordinator, _} ->
            loop(stop(State));
        {'EXIT', Coordinator, _} ->
            loop(stop(State));
        stop ->
            loop(stop(State));
        {force_close, Gun} ->
            exit(Gun, kill),
            loop(State);
        _ ->
            loop(State)
    after connect_wait(State) ->
        Coordinator ! {connection_timeout, Attempt, Lease, self(), connect},
        loop(stop(State))
    end.

-doc "Retire the physical connection once and bound the wait for Gun shutdown.".
-spec stop(state()) -> state().
stop(#{stopping := true} = State) ->
    State;
stop(#{gun := Gun} = State) ->
    Socket = maps:get(tcp_socket, State, undefined),
    close_socket(Socket),
    ok = gun:shutdown(Gun),
    _ =
        case Socket of
            undefined -> _ = erlang:send_after(1000, self(), {force_close, Gun});
            _ -> exit(Gun, kill)
        end,
    State#{stopping := true}.

-doc "Abort a retired TCP connection using its pre-TLS socket identity.".
-spec close_socket(undefined | inet:socket()) -> ok.
close_socket(undefined) ->
    ok;
close_socket(Socket) ->
    _ = inet:setopts(Socket, [{linger, {true, 0}}]),
    _ = gen_tcp:close(Socket),
    ok.
