%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT
%%
%% Licensed under the MIT License. See LICENSE in the project root.

-module(anthropic_client_SUITE).

-moduledoc """
Common Test suite for `anthropic:client_new/1`.

Groups:
  `client_successfully_created` - the client is built when the API key comes
    from the options, from the application env, or from the OS environment.
  `client_failure` - `{error, _}` is returned when the API key is not set
    anywhere or user provide api_key as integer.

`init_per_testcase/2` clears every key source before each case and sets only
the one under test; `end_per_testcase/2` cleans up again.
""".

-compile(export_all).

-include_lib("stdlib/include/assert.hrl").

all() -> [
    {group, client_successfully_created},
    {group, client_failure}
].

groups() ->
    [
        {client_successfully_created, [], [
            api_key_from_opts,
            api_key_from_app_env, api_key_from_os_env
        ]},
        {client_failure, [], [
            api_key_missing,
            api_key_not_binary
        ]}
    ].

init_per_testcase(api_key_from_app_env, Config) ->
    clean(),
    ok = application:set_env('anthropic-sdk-erlang', 'ANTHROPIC_API_KEY', <<"sk-ant-app-env">>),
    Config;
init_per_testcase(api_key_from_os_env, Config) ->
    clean(),
    true = os:putenv("ANTHROPIC_API_KEY", "sk-ant-os-env"),
    Config;
init_per_testcase(_, Config) ->
    clean(),
    Config.

end_per_testcase(_, _) ->
    clean().

%% API key passed in Opts is used; explicit opts (timeout) override defaults,
%% untouched keys keep their default values.
api_key_from_opts(_) ->
    {ok, Client} = anthropic:client_new(#{api_key => <<"sk-ant-opts">>}),
    ?assertEqual(<<"sk-ant-opts">>, maps:get(api_key, Client)),
    ?assertEqual(60000, maps:get(recv_timeout, Client)),
    ?assertEqual(5000, maps:get(connect_timeout, Client)),
    ?assertEqual(<<"https://api.anthropic.com">>, maps:get(base_url, Client)),
    ?assertEqual(<<"2023-06-01">>, maps:get(version, Client)),
    ?assertEqual(2, maps:get(max_retries, Client)).

%% No api_key in Opts: the key is taken from the application env
%% (set in init_per_testcase via application:set_env/3).
api_key_from_app_env(_) ->
    ?assertMatch({ok, #{api_key := <<"sk-ant-app-env">>}}, anthropic:client_new(#{})).

%% No api_key in Opts or app env: the key is taken from the OS environment
%% (set in init_per_testcase via os:putenv/2) and converted to a binary.
api_key_from_os_env(_) ->
    ?assertMatch({ok, #{api_key := <<"sk-ant-os-env">>}}, anthropic:client_new(#{})).

%% The key is not set anywhere: client_new/1 returns {error, _}.
api_key_missing(_) ->
    ?assertMatch({error, _}, anthropic:client_new(#{})).

%% The api_key in Opts but it is not binary.
api_key_not_binary(_) ->
    ?assertMatch({error, _}, anthropic:client_new(#{api_key => 1})).

%% ===================
%% Helper functions
%% ===================

clean() ->
    application:unset_env('anthropic-sdk-erlang', 'ANTHROPIC_API_KEY'),
    os:unsetenv("ANTHROPIC_API_KEY"),
    ok.
