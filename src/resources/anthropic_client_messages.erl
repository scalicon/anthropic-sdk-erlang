%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT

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

`Client` is an opaque handle returned by `anthropic_client:new/1` or a Client
view created by `anthropic_client:copy/2`.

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
a `text/event-stream`; a failed connection gives `{error, Reason}` from the transport;
missing required parameters give `{error, Reason}`. A streamed answer can also
fail with `{error, timeout}` when it does not start within `recv_timeout`.
""".
-spec create(
    Client :: anthropic_client:client(),
    Params :: message_params()
) -> {ok, #{binary() => json:decode_value()} | anthropic_stream:stream()} | {error, term()}.
create(Client, #{model := Model, max_tokens := _, messages := _, stream := true} = Params) ->
    warn_deprecated_model(Model),
    anthropic_http:open_stream(Client, "/v1/messages", Params);
create(Client, #{model := Model, max_tokens := _, messages := _} = Params) ->
    warn_deprecated_model(Model),
    anthropic_client:post(Client, #{path => <<"/v1/messages">>, body => #{json => Params}});
create(_, _) ->
    {error,
        <<"Missed required fields for message API. Please provide model, max_tokens, messages.">>}.

-doc "Warn for the model IDs in the pinned SDK's deprecation table while leaving request dispatch unchanged.".
-spec warn_deprecated_model(binary()) -> ok.
warn_deprecated_model(Model) ->
    Dates = #{
        <<"claude-mythos-preview">> => <<"2026-06-30">>,
        <<"claude-opus-4-5">> => <<"2027-01-22">>,
        <<"claude-opus-4-5-20251101">> => <<"2027-01-22">>
    },
    case maps:find(Model, Dates) of
        {ok, Date} ->
            logger:warning(#{
                event => anthropic_model_deprecated, model => Model, end_of_life => Date
            });
        error ->
            ok
    end.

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
