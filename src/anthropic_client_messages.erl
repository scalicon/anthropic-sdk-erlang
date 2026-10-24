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
  * `HttpOpts` is `[{timeout, RecvTimeout}, {connect_timeout, ConnectTimeout}]`.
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
    HttpOpts :: [{timeout | connect_timeout, timeout()}]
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
    {{Url, Headers, "application/json", json:encode(Body)}, [{timeout, Timeout}, {connect_timeout, ConnTimeout}]}.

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
