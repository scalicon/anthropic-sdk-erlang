%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT
%%
%% Licensed under the MIT License. See LICENSE in the project root.

-module(anthropic_client_SUITE).

-moduledoc """
Common Test suite for `anthropic_client:new/1`.

Groups:
  `client_successfully_created` - the client is built when the API key comes
    from the options, or from the OS environment; the options win over it.
  `client_failure` - `{error, _}` is returned when the API key is not set
    anywhere, is not a string of visible ASCII characters, or another option
    has a value of the wrong shape.

`init_per_testcase/2` saves `ANTHROPIC_API_KEY`, clears it and sets only the
value under test; `end_per_testcase/2` restores the saved value.
""".

-compile(export_all).

-include_lib("common_test/include/ct.hrl").
-include_lib("stdlib/include/assert.hrl").

all() -> [
    {group, client_successfully_created},
    {group, client_failure}
].

groups() ->
    [
        {client_successfully_created, [], [
            api_key_from_opts,
            api_key_from_os_env,
            api_key_opts_over_os_env,
            opts_valid
        ]},
        {client_failure, [], [
            api_key_missing,
            api_key_empty_os_env,
            api_key_not_string,
            api_key_invalid_no_os_env_fallback,
            api_key_invalid_os_env,
            opts_invalid
        ]}
    ].

init_per_testcase(TestCase, Config) ->
    OrigApiKey = os:getenv("ANTHROPIC_API_KEY"),
    os:unsetenv("ANTHROPIC_API_KEY"),
    case os_env_api_key(TestCase) of
        undefined -> ok;
        ApiKey -> true = os:putenv("ANTHROPIC_API_KEY", ApiKey)
    end,
    [{orig_api_key, OrigApiKey} | Config].

end_per_testcase(_, Config) ->
    case ?config(orig_api_key, Config) of
        false -> os:unsetenv("ANTHROPIC_API_KEY");
        OrigApiKey -> os:putenv("ANTHROPIC_API_KEY", OrigApiKey)
    end.

%% API key passed in Opts is used; explicit opts (timeout) override defaults,
%% untouched keys keep their default values.
api_key_from_opts(_) ->
    {ok, Client} = anthropic_client:new(#{api_key => "sk-ant-opts"}),
    ?assertEqual("sk-ant-opts", maps:get(api_key, Client)),
    ?assertEqual(60000, maps:get(recv_timeout, Client)),
    ?assertEqual(5000, maps:get(connect_timeout, Client)),
    ?assertEqual("https://api.anthropic.com", maps:get(base_url, Client)),
    ?assertEqual("2023-06-01", maps:get(version, Client)),
    ?assertEqual([], maps:get(beta, Client)),
    ?assertEqual(2, maps:get(max_retries, Client)),
    ?assertEqual("", maps:get(anthropic_user_profile_id, Client)),
    ?assertEqual("", maps:get(anthropic_workspace_id, Client)).

%% No api_key in Opts: the key is taken from the OS environment
%% (set in init_per_testcase via os:putenv/2) as is, a string.
api_key_from_os_env(_) ->
    ?assertMatch({ok, #{api_key := "sk-ant-os-env"}}, anthropic_client:new(#{})).

%% api_key in Opts wins over the OS environment.
api_key_opts_over_os_env(_) ->
    ?assertMatch({ok, #{api_key := "sk-ant-opts"}}, anthropic_client:new(#{api_key => "sk-ant-opts"})).

%% Edge values of the checked options are accepted and kept as given.
opts_valid(_) ->
    Opts = #{
        api_key => "sk-ant-opts",
        connect_timeout => 0,
        recv_timeout => 1,
        max_retries => 0,
        beta => ["files-api-2025-04-14", "user-profiles-2026-03-24"]
    },
    {ok, Client} = anthropic_client:new(Opts),
    ?assertEqual(Opts, maps:with(maps:keys(Opts), Client)).

%% The key is not set anywhere: new/1 returns {error, _}.
api_key_missing(_) ->
    ?assertEqual(
        {error, <<"api_key is not set in Opts or in the ANTHROPIC_API_KEY environment variable">>},
        anthropic_client:new(#{})
    ).

%% ANTHROPIC_API_KEY set to "" counts as not set.
api_key_empty_os_env(_) ->
    ?assertEqual(
        {error, <<"api_key is not set in Opts or in the ANTHROPIC_API_KEY environment variable">>},
        anthropic_client:new(#{})
    ).

%% api_key in Opts that is not a non-empty string of visible ASCII characters.
api_key_not_string(_) ->
    Error = {error, <<"api_key MUST be a non-empty string of visible ASCII characters">>},
    [
        ?assertEqual(Error, anthropic_client:new(#{api_key => ApiKey}), ApiKey)
     || ApiKey <- [
            "",
            [wrong],
            [$s, $k | wrong],
            1,
            sk_ant,
            <<"sk-ant-binary">>,
            "sk-ant key",
            "sk-ant\r\nx-injected: 1",
            "sk-ant-ключ"
        ]
    ].

%% An invalid api_key in Opts is an error even when the OS environment has a
%% valid key: there is no fallback.
api_key_invalid_no_os_env_fallback(_) ->
    ?assertEqual(
        {error, <<"api_key MUST be a non-empty string of visible ASCII characters">>},
        anthropic_client:new(#{api_key => ""})
    ).

%% ANTHROPIC_API_KEY that is set but not visible ASCII is rejected.
api_key_invalid_os_env(_) ->
    ?assertEqual(
        {error, <<"ANTHROPIC_API_KEY MUST be a string of visible ASCII characters">>},
        anthropic_client:new(#{})
    ).

%% Options of the wrong shape: new/1 returns {error, _} naming the option.
opts_invalid(_) ->
    [
        ?assertEqual({error, Reason}, anthropic_client:new(Opts#{api_key => "sk-ant-opts"}), Opts)
     || {Opts, Reason} <- [
            {#{connect_timeout => -1}, <<"connect_timeout MUST be a non-negative integer">>},
            {#{connect_timeout => infinity}, <<"connect_timeout MUST be a non-negative integer">>},
            {#{connect_timeout => "5000"}, <<"connect_timeout MUST be a non-negative integer">>},
            {#{recv_timeout => 1.5}, <<"recv_timeout MUST be a non-negative integer">>},
            {#{max_retries => -1}, <<"max_retries MUST be a non-negative integer">>},
            {#{max_retries => two}, <<"max_retries MUST be a non-negative integer">>},
            {#{beta => "files-api-2025-04-14"}, <<"beta MUST be a list of non-empty strings of visible ASCII characters">>},
            {#{beta => [""]}, <<"beta MUST be a list of non-empty strings of visible ASCII characters">>},
            {#{beta => [<<"files-api-2025-04-14">>]}, <<"beta MUST be a list of non-empty strings of visible ASCII characters">>},
            {#{beta => ["files-api-2025-04-14" | bad]}, <<"beta MUST be a list of non-empty strings of visible ASCII characters">>}
        ]
    ].

%% ===================
%% Helper functions
%% ===================

%% The ANTHROPIC_API_KEY value a test case runs with, undefined to leave it unset.
os_env_api_key(api_key_from_os_env) -> "sk-ant-os-env";
os_env_api_key(api_key_opts_over_os_env) -> "sk-ant-os-env";
os_env_api_key(api_key_empty_os_env) -> "";
os_env_api_key(api_key_invalid_no_os_env_fallback) -> "sk-ant-os-env";
os_env_api_key(api_key_invalid_os_env) -> "sk-ant key";
os_env_api_key(_) -> undefined.
