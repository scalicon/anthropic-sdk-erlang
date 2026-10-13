%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT
%%
%% Licensed under the MIT License. See LICENSE in the project root.

-module(anthropic_stream_SUITE).
-export([all/0, init_per_suite/1, end_per_suite/1, response/1]).

all() -> [response].

init_per_suite(Config) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, Server, Port} = anthropic_stream_server:start(),
    [{server, Server}, {port, Port} | Config].

end_per_suite(Config) ->
    anthropic_stream_server:stop(proplists:get_value(server, Config)).

response(Config) ->
    URL = "http://127.0.0.1:" ++ integer_to_list(proplists:get_value(port, Config)) ++ "/",
    HTTPOptions = [{timeout, 5000}],
    {ok, Id} = httpc:request(get, {URL, []}, HTTPOptions,
        [{sync, false}, {stream, self}]),
    receive
        {http, {Id, stream_start, _}} -> ok
    after 5000 -> ct:fail(stream_start_timeout)
    end,
    <<"data: hello\n\ndata: done\n\n">> = collect(Id, []),
    ok.

collect(Id, Acc) ->
    receive
        {http, {Id, stream, Data}} -> collect(Id, [Data | Acc]);
        {http, {Id, stream_end, _}} -> iolist_to_binary(lists:reverse(Acc))
    after 5000 -> ct:fail(stream_timeout)
    end.
