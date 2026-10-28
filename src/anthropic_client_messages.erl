%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT
%%
%% Licensed under the MIT License. See LICENSE in the project root.

-module(anthropic_client_messages).

-moduledoc """
Messages API of the Anthropic API.

Every function takes a client from `anthropic_client:new/1` as its first
argument.
""".

-export([create/2]).

-doc "One input message.".
-type message_param() :: #{
    role := binary(),
    content := binary() | [map()]
}.

-doc """
Params of `message/2`. Fields `model`, `max_tokens` and `messages` are required.
""".
-type message_params() :: #{
    model := binary(),
    max_tokens := pos_integer(),
    messages := [message_param()],
    cache_control => map() | null,
    container => map() | binary() | null,
    diagnostics => map() | null,
    inference_geo => binary() | null,
    metadata => map(),
    output_config => map(),
    service_tier => binary(),
    speed => binary() | null,
    stop_sequences => [binary()],
    system => binary() | [map()],
    thinking => map(),
    tool_choice => map(),
    tools => [map()]
}.

-doc """
Creates a message: sends `POST /v1/messages` and returns the decoded response.

`Client` is a map from `anthropic_client:new/1`; it must contain the keys `api_key`,
`base_url`, `version`, `recv_timeout` and `connect_timeout`.

`Params` is the request body: `model`, `max_tokens` and `messages` are required
by the API, everything else (`system`, `tools`, `thinking`, ...) is optional.

Returns `{ok, Response}`, where `Response` is the JSON body decoded into a map
with binary keys. A non-2xx answer gives
`{error, {http_error, #{status, request_id, body}}}`; a failed connection gives
`{error, Reason}` from `httpc`; missed required paramters gives {error, Reason}.
""".
-spec create(
    Client :: anthropic_client:client(),
    Params :: message_params()
) -> {ok, #{binary() => json:decode_value()}} | {error, term()}.
create(Client, #{model := _, max_tokens := _, messages := _} = Params) ->
    {Request, Opts} = build_request(Client, Params),
    anthropic_http_client:request(post, Request, Opts);
create(_, _) ->
    {error, <<"Missed required fields for message API. Please provide model, max_tokens, messages.">>}.

%% ===================
%% Internal functions
%% ===================

-doc """
Builds the `httpc` request from the client settings and the request body.

Returns `{Request, HttpOpts}`:

  * `Request` is `{Url, Headers, ContentType, Body}`. `Url` is
    `base_url ++ "/v1/messages"`. `Headers` holds `anthropic-version`,
    `x-api-key` and, when `beta` is not empty, `anthropic-beta`.
    `ContentType` is `"application/json"`.
  * `HttpOpts` is `[{timeout, RecvTimeout}, {connect_timeout, ConnectTimeout}]`,
    followed by the `ssl` option when the client has a `cacertfile`.
""".
-spec build_request(
    Client :: anthropic_client:client(),
    Body :: map()
) -> {
    {
        Url :: string(),
        Headers :: [{string(), string()}],
        ContentType :: string(),
        Body :: iodata()
    },
    HttpOpts :: [{timeout | connect_timeout, timeout()} | {ssl, [tuple()]}]
}.
build_request(#{
    api_key := ApiKey,
    base_url := BaseUrl,
    version := Version,
    recv_timeout := Timeout,
    connect_timeout := ConnTimeout
} = Client, Body) ->
    Headers = [{"anthropic-version", Version}, {"x-api-key", ApiKey} | optional_headers(Client)],
    Url = BaseUrl ++ "/v1/messages",
    HttpOpts = [{timeout, Timeout}, {connect_timeout, ConnTimeout} | ssl_opts(Client)],
    {{Url, Headers, "application/json", json:encode(Body)}, HttpOpts}.

-doc """
The `ssl` HTTP option built from `cacertfile`, or `[]` when it is `undefined`.

A `cacertfile` is verified against: `httpc` is given `{verify, verify_peer}`,
that file as the trusted store and the hostname check of `https`. Without one
no `ssl` option is passed, so the defaults of `httpc` apply, which verify the
server against the trust store of the operating system from OTP 26 and verify
nothing up to OTP 25.
""".
-spec ssl_opts(Client :: anthropic_client:client()) -> [{ssl, [tuple()]}].
ssl_opts(Client) ->
    case maps:get(cacertfile, Client, undefined) of
        [_ | _] = CaCertFile ->
            [
                {ssl, [
                    {verify, verify_peer},
                    {cacertfile, CaCertFile},
                    {customize_hostname_check, [
                        {match_fun, public_key:pkix_verify_hostname_match_fun(https)}
                    ]}
                ]}
            ];
        _ ->
            []
    end.

-doc "Headers set from client keys; a key that is missing or `\"\"` adds no header.".
-spec optional_headers(Client :: anthropic_client:client()) -> [{string(), string()}].
optional_headers(Client) ->
    [
        {Header, Value}
     || {Key, Header} <- [
            {anthropic_user_profile_id, "anthropic-user-profile-id"},
            {anthropic_workspace_id, "anthropic-workspace-id"}
        ],
        Value <- [maps:get(Key, Client, "")],
        Value =/= ""
    ].
