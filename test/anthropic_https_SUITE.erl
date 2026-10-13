%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT
%%
%% Licensed under the MIT License. See LICENSE in the project root.

-module(anthropic_https_SUITE).
-export([all/0, init_per_suite/1, end_per_suite/1, response/1]).

all() -> [response].

init_per_suite(Config) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, Server, Port} = anthropic_https_server:start(proplists:get_value(data_dir, Config)),
    [{server, Server}, {port, Port} | Config].

end_per_suite(Config) ->
    anthropic_https_server:stop(proplists:get_value(server, Config)).

response(Config) ->
    URL = "https://127.0.0.1:" ++ integer_to_list(proplists:get_value(port, Config)) ++ "/",
    HTTPOptions = [{ssl, [{verify, verify_none}]}, {timeout, 5000}],
    {ok, {{_, 200, _}, _Headers, <<"ok">>}} =
        httpc:request(get, {URL, []}, HTTPOptions, [{body_format, binary}]),
    ok.
