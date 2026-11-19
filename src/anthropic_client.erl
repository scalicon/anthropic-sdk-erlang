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

-doc "Client configuration returned by `new/1`.".
-type client() :: #{
    api_key => string(),
    base_url => string(),
    version => string(),
    connect_timeout => non_neg_integer(),
    recv_timeout => non_neg_integer(),
    max_retries => non_neg_integer(),
    beta => [string()],
    anthropic_user_profile_id => string(),
    anthropic_workspace_id => string(),
    cacertfile => file:filename() | undefined
}.

-doc "Options accepted by `new/1`.".
-type opts() :: client().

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
`{error, Reason}` when no API key can be found, the API key is not a non-empty
string of visible ASCII characters (binaries are rejected), or `connect_timeout`,
`recv_timeout`, `max_retries` or `beta` has a value of the wrong shape.
""".
-spec new(Opts :: opts()) -> {ok, client()} | {error, binary()}.
new(Opts) ->
    case get_api_key(Opts) of
        {ok, ApiKey} ->
            check_opts(merge_defaults(ApiKey, Opts));
        Error ->
            Error
    end.

%% ===================
%% Internal functions
%% ===================

-doc """
Resolves the API key. The first match wins:

  1. `api_key` in `Opts`. If present it must be a non-empty string of visible
     ASCII characters, otherwise `{error, _}` is returned (no fallback to the
     source below).
  2. `ANTHROPIC_API_KEY` OS environment variable. An empty value counts as not
     set, any other value must pass the same check as `api_key`.

Returns `{error, Reason}` when the key is not found anywhere or fails the check.
""".
-spec get_api_key(Opts :: opts()) -> {ok, string()} | {error, binary()}.
get_api_key(#{api_key := ApiKey}) ->
    case is_header_value(ApiKey) of
        true -> {ok, ApiKey};
        false -> {error, <<"api_key MUST be a non-empty string of visible ASCII characters">>}
    end;
get_api_key(_) ->
    case os:getenv("ANTHROPIC_API_KEY", "") of
        "" ->
            {error, <<"api_key is not set in Opts or in the ANTHROPIC_API_KEY environment variable">>};
        ApiKey ->
            case is_header_value(ApiKey) of
                true -> {ok, ApiKey};
                false -> {error, <<"ANTHROPIC_API_KEY MUST be a string of visible ASCII characters">>}
            end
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

-doc """
Checks the shape of the options the requests depend on, so a wrong value is
reported by `new/1` instead of failing inside `httpc` later. Returns the first
failed check.
""".
-spec check_opts(Client :: client()) -> {ok, client()} | {error, binary()}.
check_opts(#{
    connect_timeout := ConnTimeout,
    recv_timeout := RecvTimeout,
    max_retries := MaxRetries,
    beta := Beta
} = Client) ->
    Errors = [Error || {false, Error} <- [
        {is_timeout(ConnTimeout), <<"connect_timeout MUST be a non-negative integer">>},
        {is_timeout(RecvTimeout), <<"recv_timeout MUST be a non-negative integer">>},
        {is_integer(MaxRetries) andalso MaxRetries >= 0, <<"max_retries MUST be a non-negative integer">>},
        {is_beta(Beta), <<"beta MUST be a list of non-empty strings of visible ASCII characters">>}
    ]],
    case Errors of
        [] -> {ok, Client};
        [Error | _] -> {error, Error}
    end.

%% Dialyzer trusts the opts() spec of new/1 and sees these checks of runtime
%% input as dead code.
-dialyzer({nowarn_function, [is_timeout/1, is_beta/1]}).

-spec is_timeout(Value :: term()) -> boolean().
is_timeout(Value) when is_integer(Value), Value >= 0 -> true;
is_timeout(_) -> false.

-spec is_beta(Value :: term()) -> boolean().
is_beta([]) -> true;
is_beta([Flag | Rest]) -> is_header_value(Flag) andalso is_beta(Rest);
is_beta(_) -> false.

-doc """
`true` for a non-empty proper list of visible ASCII characters (`$!`..`$~`),
the value an HTTP header can carry as is. Rejects binaries, atoms, improper
lists and control characters such as `\r\n`.
""".
-spec is_header_value(Value :: term()) -> boolean().
is_header_value([_ | _] = Value) -> is_visible_ascii(Value);
is_header_value(_) -> false.

-spec is_visible_ascii(Value :: term()) -> boolean().
is_visible_ascii([]) -> true;
is_visible_ascii([Char | Rest]) when is_integer(Char), Char >= $!, Char =< $~ -> is_visible_ascii(Rest);
is_visible_ascii(_) -> false.
