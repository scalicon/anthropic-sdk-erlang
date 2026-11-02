%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT
%%
%% Licensed under the MIT License. See LICENSE in the project root.

-module(anthropic_stream_SUITE).

-compile(export_all).

all() -> [response].

init_per_suite(Config) ->
    {ok, _} = application:ensure_all_started(anthropic),
    Config.

end_per_suite(_) -> ok.

init_per_testcase(_, Config) ->
    CertsDir = filename:join(filename:dirname(code:which(?MODULE)), "anthropic_https_SUITE_data"),
    {ok, Server, Port} = anthropic_stream_server:start(CertsDir),
    [{server, Server}, {port, Port}, {certs_dir, CertsDir} | Config].

end_per_testcase(_, Config) ->
    anthropic_stream_server:stop(proplists:get_value(server, Config)).

response(Config) ->
    URL = "https://localhost:" ++ integer_to_list(proplists:get_value(port, Config)) ++ "/",
    CaCertFile = filename:join(proplists:get_value(certs_dir, Config), "ca.pem"),
    HTTPOptions = [{ssl, [{verify, verify_peer}, {cacertfile, CaCertFile}]}, {timeout, 5000}],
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
