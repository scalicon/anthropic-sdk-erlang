%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_limits).

-moduledoc "Normalize capacity, idle retention and waiting limits for a Client connection pool.".

-export([normalize/1]).

-export_type([options/0, settings/0]).

%% Request and connection capacities share this module-local default.
-define(DEFAULT_CAPACITY, 8).
%% Idle retention is independent, bounded by configured connection capacity.
-define(DEFAULT_MAX_IDLE_CONNECTIONS, 8).

-type options() :: #{
    max_requests => pos_integer(),
    max_connections => pos_integer(),
    max_idle_connections => non_neg_integer(),
    keepalive_expiry_ms => non_neg_integer() | null,
    pool_wait => boolean(),
    max_waiters => non_neg_integer()
}.
-type settings() :: #{
    max_requests := pos_integer(),
    max_connections := pos_integer(),
    max_idle_connections := non_neg_integer(),
    keepalive_expiry_ms := non_neg_integer() | null,
    pool_wait := boolean(),
    max_waiters := non_neg_integer()
}.

-doc "Apply the pool defaults and check that idle retention and waiting fit the limits.".
-spec normalize(term()) -> {ok, settings()} | {error, {invalid_option, transport_limits}}.
normalize(Options) when is_map(Options) ->
    try
        Defaults = #{
            max_requests => ?DEFAULT_CAPACITY,
            max_connections => ?DEFAULT_CAPACITY,
            keepalive_expiry_ms => null,
            pool_wait => false,
            max_waiters => 0
        },
        true = lists:all(
            fun(Key) ->
                lists:member(Key, [max_idle_connections | maps:keys(Defaults)])
            end,
            maps:keys(Options)
        ),
        Settings0 = maps:merge(Defaults, Options),
        Connections = maps:get(max_connections, Settings0),
        true = is_integer(Connections) andalso Connections > 0,
        Settings = Settings0#{
            max_idle_connections => maps:get(
                max_idle_connections, Options, min(?DEFAULT_MAX_IDLE_CONNECTIONS, Connections)
            )
        },
        Requests = maps:get(max_requests, Settings),
        Idle = maps:get(max_idle_connections, Settings),
        Wait = maps:get(pool_wait, Settings),
        Waiters = maps:get(max_waiters, Settings),
        true = is_integer(Requests) andalso Requests > 0,
        true = is_integer(Idle) andalso Idle >= 0 andalso Idle =< Connections,
        true = is_boolean(Wait),
        true = is_integer(Waiters) andalso Waiters >= 0,
        true = not Wait orelse maps:is_key(max_waiters, Options),
        true = valid_expiry(maps:get(keepalive_expiry_ms, Settings)),
        {ok, Settings}
    catch
        _:_ -> invalid()
    end;
normalize(_) ->
    invalid().

-doc "Return the common option error for invalid pool settings.".
-spec invalid() -> {error, {invalid_option, transport_limits}}.
invalid() ->
    {error, {invalid_option, transport_limits}}.

-doc "Validate the optional idle connection lease duration in milliseconds.".
-spec valid_expiry(term()) -> boolean().
valid_expiry(null) -> true;
valid_expiry(Ms) -> is_integer(Ms) andalso Ms >= 0 andalso Ms =< 4294967295.
