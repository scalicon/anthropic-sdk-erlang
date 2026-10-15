%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT
%%
%% Licensed under the MIT License. See LICENSE in the project root.

-module(anthropic).

-moduledoc "anthropic-sdk-erlang - an Erlang open-source client for Anthropic SDK.".

-export([client_new/1]).

-doc """
Builds a client map holding the connection settings for the Anthropic API.

`Opts` is merged over the defaults.

Opts:
  `api_key` - API key. If missing, falls back to the `ANTHROPIC_API_KEY`
    application env of `anthropic-sdk-erlang`, then to the `ANTHROPIC_API_KEY`
    OS environment variable.
  `base_url` - API base URL, default `<<"https://api.anthropic.com">>`.
  `version` - `anthropic-version` header, default `<<"2023-06-01">>`.
  `connect_timeout` - connect timeout in ms, default `5000`.
  `recv_timeout` - request timeout in ms, default `60000`.
  `max_retries` - retries for transient errors, default `2`.

Returns `{ok, Client}` where `Client` is a map with atom keys, or
`{error, Reason}` when API key is integer, or no API key can be found.
""".
-spec client_new(Opts :: map()) -> {ok, map()} | {error, binary()}.
client_new(Opts) ->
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

  1. `api_key` in `Opts`. If present it must be a non-empty binary, otherwise
     `{error, _}` is returned (no fallback to the sources below).
  2. `ANTHROPIC_API_KEY` in the `anthropic-sdk-erlang` application env
     (non-empty binary).
  3. `ANTHROPIC_API_KEY` OS environment variable (a string, converted to a
     binary).

Returns `{error, Reason}` when the key is not found anywhere or is retrieved as a non-empty binary.
""".
-spec get_api_key(Opts :: map()) -> {ok, binary()} | {error, binary()}.
get_api_key(#{api_key := ApiKey}) when is_binary(ApiKey), ApiKey =/= <<>> ->
    {ok, ApiKey};
get_api_key(#{api_key := _}) ->
    {error, <<"api_key must be a non-empty binary">>};
get_api_key(_) ->
    case application:get_env('anthropic-sdk-erlang', 'ANTHROPIC_API_KEY') of
        {ok, ApiKey} when is_binary(ApiKey), ApiKey =/= <<>> ->
            {ok, ApiKey};
        _ ->
            case os:getenv("ANTHROPIC_API_KEY") of
                [_ | _] = ApiKey ->
                    {ok, list_to_binary(ApiKey)};
                _ ->
                    {error, <<"ANTHROPIC_API_KEY is not set in config, app env, or environment">>}
            end
    end.

-doc """
Builds the client map: the default settings with the resolved `ApiKey`,
overridden by every key in `Opts`. Keys in `Opts` that are not defaults are
kept as is.
""".
-spec merge_defaults(ApiKey :: binary(), Opts :: map()) -> map().
merge_defaults(ApiKey, Opts) ->
    Defaults = #{
        api_key => ApiKey,
        base_url => <<"https://api.anthropic.com">>,
        version => <<"2023-06-01">>,
        connect_timeout => 5000,
        recv_timeout => 60000,
        max_retries => 2
    },
    maps:merge(Defaults, Opts).
