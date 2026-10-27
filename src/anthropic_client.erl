%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT
%%
%% Licensed under the MIT License. See LICENSE in the project root.

-module(anthropic_client).

-moduledoc """
Client configuration for the Anthropic API.
""".

-export([new/1]).

-export_type([opts/0, client/0]).

-doc "Options accepted by `new/1`. Every key is optional.".
-type opts() :: #{
    api_key => string(),
    base_url => string(),
    version => string(),
    connect_timeout => timeout(),
    recv_timeout => timeout(),
    max_retries => non_neg_integer(),
    beta => [string()],
    anthropic_user_profile_id => string(),
    anthropic_workspace_id => string(),
    cacertfile => file:filename() | undefined
}.

-doc "Client configuration returned by `new/1`. Every key is always present.".
-type client() :: #{
    api_key := string(),
    base_url := string(),
    version := string(),
    connect_timeout := timeout(),
    recv_timeout := timeout(),
    max_retries := non_neg_integer(),
    beta := [string()],
    anthropic_user_profile_id := string(),
    anthropic_workspace_id := string(),
    cacertfile := file:filename() | undefined
}.

-doc """
Builds a client map holding the connection settings for the Anthropic API.

`Opts` is merged over the defaults.

Opts:
  `api_key` - API key, a string. If missing, falls back to the `ANTHROPIC_API_KEY`
    OS environment variable.
  `base_url` - API base URL, default `"https://api.anthropic.com"`.
  `version` - `anthropic-version` header, default `"2023-06-01"`.
  `connect_timeout` - connect timeout in ms, default `5000`.
  `recv_timeout` - request timeout in ms, default `60000`.
  `max_retries` - retries for transient errors, default `2`.
  `beta` - list of beta feature flags sent as the `anthropic-beta` header,
    default `[]`.
  `anthropic_user_profile_id` - the user profile ID to attribute this request to.
    Use when acting on behalf of a party other than your organization.
    Requires the user-profiles beta header.
  `anthropic_workspace_id` - header to select the Workspace for this request.
  `cacertfile` - path to a PEM file with the CA certificates used to verify the
    server, default `undefined`. When set, requests are made with
    `{verify, verify_peer}`, that file as the trusted store and a hostname
    check. When `undefined`, no `ssl` option is passed and the defaults of
    `httpc` apply: from OTP 26 that is `{verify, verify_peer}` with the trust
    store of the operating system, up to OTP 25 it is `{verify, verify_none}`,
    which accepts any certificate.

Returns `{ok, Client}` where `Client` is a map with atom keys, or
`{error, Reason}` when `api_key` is not a non-empty string, or no API key can be found.
""".
-spec new(Opts :: opts()) -> {ok, client()} | {error, binary()}.
new(Opts) ->
    case get_api_key(Opts) of
        {ok, ApiKey} ->
            {ok, merge_defaults(ApiKey, Opts)};
        Error ->
            Error
    end.

%% ===================
%% Internal functions
%% ===================

-doc """
Resolves the API key. The first match wins:

  1. `api_key` in `Opts`. If present it must be a non-empty string, otherwise
     `{error, _}` is returned (no fallback to the sources below).
  2. `ANTHROPIC_API_KEY` OS environment variable (a string).

Returns `{error, Reason}` when the key is not found anywhere or `api_key` in
`Opts` is not a non-empty string.
""".
-spec get_api_key(Opts :: opts()) -> {ok, string()} | {error, binary()}.
get_api_key(#{api_key := ApiKey}) when is_list(ApiKey), ApiKey =/= [] ->
    {ok, ApiKey};
get_api_key(#{api_key := _}) ->
    {error, <<"api_key must be a non-empty string">>};
get_api_key(_) ->
    %%TODO  get from application env
    case os:getenv("ANTHROPIC_API_KEY") of
        [_ | _] = ApiKey ->
            {ok, ApiKey};
        _ ->
            {error, <<"ANTHROPIC_API_KEY is not set in config, app env, or environment">>}
    end.

-doc """
Builds the client map: the default settings with the resolved `ApiKey`,
overridden by every key in `Opts`. Keys in `Opts` that are not defaults are
kept as is.
""".
-spec merge_defaults(ApiKey :: string(), Opts :: opts()) -> client().
merge_defaults(ApiKey, Opts) ->
    Defaults = #{
        api_key => ApiKey,
        base_url => "https://api.anthropic.com",
        version => "2023-06-01",
        connect_timeout => 5000,
        recv_timeout => 60000,
        max_retries => 2,
        beta => [],
        anthropic_user_profile_id => "",
        anthropic_workspace_id => "",
        cacertfile => undefined
    },
    maps:merge(Defaults, Opts).
