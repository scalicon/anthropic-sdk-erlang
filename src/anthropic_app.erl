%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_app).

-moduledoc """
OTP application callback for the Anthropic SDK.

Starts the root supervisor without opening network connections. Client contexts
and their resources will be created explicitly by the public client API.
Use application:ensure_all_started(anthropic) to start the application.
""".

-behaviour(application).

-export([start/2, prep_stop/1, stop/1]).

-doc "Starts the root supervisor. Called by the OTP application controller.".
-spec start(application:start_type(), term()) ->
    {ok, pid()} | {error, term()}.
start(_StartType, _StartArgs) ->
    anthropic_sup:start_link().

-doc "Drain Client contexts concurrently before OTP stops their supervisor.".
-spec prep_stop(term()) -> term().
prep_stop(State) ->
    Deadline = erlang:monotonic_time(millisecond) + 5000,
    Requests = [
        gen_server:send_request(Client, shutdown_context)
     || {_, Client, worker, _} <- supervisor:which_children(anthropic_sup), is_pid(Client)
    ],
    lists:foreach(
        fun(Request) ->
            _ = gen_server:receive_response(
                Request, max(0, Deadline - erlang:monotonic_time(millisecond))
            )
        end,
        Requests
    ),
    State.

-doc "Completes application shutdown after OTP has stopped its supervision tree.".
-spec stop(term()) -> ok.
stop(_State) ->
    ok.
