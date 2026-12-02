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

-export([create/2, stream/2]).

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
    stream => boolean(),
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

`stream` selects how the answer is received, as in the Python SDK, and
defaults to `false`:

  * `false` - the API answers with the whole message at once, and the result
    is `{ok, Response}`, the JSON body decoded into a map with binary keys;
  * `true` - the API answers with a stream of server-sent events, and the
    result is `{ok, Stream}`, an `anthropic_stream:stream()` to read the raw
    events from with `anthropic_stream:next/1`. `stream/2` sends the same
    request and accumulates the events into the message.

Transient failures are retried up to `max_retries` times, see `anthropic_retry`.
A stream is retried only while it is being opened; once `{ok, Stream}` is
returned it is never restarted.

A non-2xx answer gives `{error, {http_error, #{status, request_id, headers, body}}}`,
streamed or not. A 2xx answer that is not what was asked for gives
`{error, {invalid_response, Body}}` when the body is not a JSON object, or
`{error, {invalid_content_type, ContentType}}` when a streamed answer is not
a `text/event-stream`; a failed connection gives `{error, Reason}` from `httpc`;
missing required parameters give `{error, Reason}`. A streamed answer can also
fail with `{error, timeout}` when it does not start within `recv_timeout`.
""".
-spec create(
    Client :: anthropic_client:client(),
    Params :: message_params()
) -> {ok, #{binary() => json:decode_value()} | anthropic_stream:stream()} | {error, term()}.
create(Client, #{model := _, max_tokens := _, messages := _, stream := true} = Params) ->
    {Request, Opts} = build_request(Client, Params, [{"accept", "text/event-stream"}]),
    anthropic_retry:run(Client, fun() -> anthropic_stream:open(Request, Opts) end);
create(Client, #{model := _, max_tokens := _, messages := _} = Params) ->
    {Request, Opts} = build_request(Client, Params, []),
    anthropic_retry:run(Client, fun() -> anthropic_http_client:request(post, Request, Opts) end);
create(_, _) ->
    {error, <<"Missed required fields for message API. Please provide model, max_tokens, messages.">>}.

-doc """
Streams a message that is accumulated while it is read.

This is the equivalent of `client.messages.stream` in the Python SDK: it
sends the same request as `create/2` with `stream => true` and wraps the raw
stream into an `anthropic_message_stream:stream()`, whose `next/1` hands out
the raw events together with the events derived from them and whose
`get_final_message/1` and `get_final_text/1` return the message they describe
and its text.

```erlang
{ok, Stream} = anthropic_client_messages:stream(Client, Params),
{ok, Message} = anthropic_message_stream:get_final_message(Stream).
```

`Client` and `Params` are the same as for `create/2`; `stream` is set by this
function and need not be given. `recv_timeout` of the client is the time
allowed between two chunks of the answer, not for the answer as a whole.

Returns `{ok, Stream}` or an error of `create/2`.
""".
-spec stream(
    Client :: anthropic_client:client(),
    Params :: message_params()
) -> {ok, anthropic_message_stream:stream()} | {error, term()}.
stream(Client, Params) ->
    case create(Client, Params#{stream => true}) of
        {ok, Raw} -> {ok, anthropic_message_stream:new(Raw)};
        {error, _} = Error -> Error
    end.

%% ===================
%% Internal functions
%% ===================

-doc """
Builds the `httpc` request from the client settings and the request body.

Returns `{Request, HttpOpts}`:

  * `Request` is `{Url, Headers, ContentType, Body}`. `Url` is
    `base_url ++ "/v1/messages"`. `Headers` holds `anthropic-version`,
    `x-api-key`, `ExtraHeaders`, and `anthropic-user-profile-id` and
    `anthropic-workspace-id` when they are not empty.
    `ContentType` is `"application/json"`.
  * `HttpOpts` is `[{timeout, RecvTimeout}, {connect_timeout, ConnectTimeout}]`,
    followed by the `ssl` option when the client has a `cacertfile`.
""".
-spec build_request(
    Client :: anthropic_client:client(),
    Body :: map(),
    ExtraHeaders :: [{string(), string()}]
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
} = Client, Body, ExtraHeaders) ->
    Headers = ExtraHeaders ++
        [{"anthropic-version", Version}, {"x-api-key", ApiKey} | optional_headers(Client)],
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
-spec ssl_opts(Client :: anthropic_client:client()) -> [{ssl, [{atom(), term()}, ...]}].
ssl_opts(#{cacertfile := [_ | _] = CaCertFile})->
    [
        {ssl, [
            {verify, verify_peer},
            {cacertfile, CaCertFile},
            {customize_hostname_check, [
                {match_fun, public_key:pkix_verify_hostname_match_fun(https)}
            ]}
        ]}
    ];
ssl_opts(_) ->
    [].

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
