%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_sup).

-moduledoc """
Root supervisor for the Anthropic SDK.

Client coordinators are dynamic temporary children under one_for_one supervision.
A failed context is not restarted with lost state. Application shutdown stops
all contexts. Network I/O and response processing do not belong here.
""".

-behaviour(supervisor).

-export([start_link/0, start_client/3, init/1]).

-doc "Starts and locally registers the root supervisor, linked to its caller.".
-spec start_link() ->
    {ok, pid()} | {error, {already_started, pid()}} | {error, term()}.
start_link() ->
    supervisor:start_link({local, ?MODULE}, ?MODULE, []).

-doc """
Start a temporary coordinator using its context and close marker.
The caller installs validated settings after startup, keeping credentials out
of supervisor child specifications and failure reports.
""".
-spec start_client(pid(), reference(), atomics:atomics_ref()) -> supervisor:startchild_ret().
start_client(Supervisor, Context, CloseStatus) ->
    supervisor:start_child(Supervisor, #{
        id => Context,
        start => {anthropic_client, start_link, [Context, CloseStatus]},
        restart => temporary,
        shutdown => 5000,
        type => worker,
        modules => [anthropic_client]
    }).

-doc "Initializes the dynamic supervision tree without opening connections.".
-spec init([]) -> {ok, {supervisor:sup_flags(), [supervisor:child_spec()]}}.
init([]) ->
    Flags = #{
        strategy => one_for_one,
        intensity => 3,
        period => 5
    },
    {ok, {Flags, []}}.
