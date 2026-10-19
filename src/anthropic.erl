%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT
%%
%% Licensed under the MIT License. See LICENSE in the project root.

-module(anthropic).

-export([message/2]).

-doc """
Creates a message: sends `POST /v1/messages` and returns the decoded response.

`Client` is a map from `client:new/1`; it must contain the keys `api_key`,
`base_url`, `version`, `beta`, `recv_timeout` and `connect_timeout`.

`Params` is the request body: `model`, `max_tokens` and `messages` are required
by the API, everything else (`system`, `tools`, `thinking`, ...) is optional.

Returns `{ok, Response}`, where `Response` is the JSON body decoded into a map
with binary keys. A non-2xx answer gives
`{error, {http_error, #{status, request_id, body}}}`; a failed connection gives
`{error, Reason}` from `httpc`.
""".
-spec message(
    Client :: client:client(),
    Params :: #{atom() | binary() | integer() => json:encode_value()}
) -> {ok, #{binary() => json:decode_value()}} | {error, term()}.
message(Client, Params) ->
    {Request, Opts} = build_request(Client, Params),
    anthropic_http_client:request(post, Request, Opts).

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
  * `HttpOpts` is `[{timeout, RecvTimeout}, {connect_timeout, ConnectTimeout}]`.
""".
-spec build_request(
    Client :: client:client(),
    Body :: map()
) -> {
    {
        Url :: string(),
        Headers :: [{string(), string()}],
        ContentType :: string(),
        Body :: iodata()
    },
    HttpOpts :: [{timeout | connect_timeout, timeout()}]
}.
build_request(#{
    api_key := ApiKey,
    base_url := BaseUrl,
    version := Version,
    recv_timeout := Timeout,
    connect_timeout := ConnTimeout
}, Body) ->
    DecodedBody = json:encode(Body),
    Headers = [
        {"anthropic-version", Version},
        {"x-api-key", ApiKey}
    ],
    Url = BaseUrl ++ "/v1/messages",
    {{Url, Headers, "application/json", DecodedBody}, [{timeout, Timeout}, {connect_timeout, ConnTimeout}]}.
