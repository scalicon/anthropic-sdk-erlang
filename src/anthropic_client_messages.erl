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

-export_type([message_params/0]).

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
    {Request, Opts} = anthropic_http_client:build_request(
        Client, "/v1/messages", Params, [{"accept", "text/event-stream"}]),
    anthropic_retry:run(Client, fun() -> anthropic_stream:open(Request, Opts) end);
create(Client, #{model := _, max_tokens := _, messages := _} = Params) ->
    {Request, Opts} = anthropic_http_client:build_request(Client, "/v1/messages", Params, []),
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
