%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_messages).

-moduledoc """
Messages API of the Anthropic API.

Every function takes a client from `anthropic_client:new/1` as its first
argument.
""".

-export([create/2, create/3, count_tokens/2, count_tokens/3, parse/2, parse/3, stream/2, stream/3]).
-export([invoke_beta/4]).

-export_type([
    message_params/0,
    count_params/0,
    options/0,
    messages_create_options/0,
    messages_count_options/0,
    messages_parse_options/0,
    messages_stream_options/0,
    message_param/0,
    result/0
]).

-type options() :: anthropic_resource_request:options().
-type messages_create_options() :: anthropic_resource_request:messages_create_options().
-type messages_count_options() :: anthropic_resource_request:messages_count_options().
-type messages_parse_options() :: anthropic_resource_request:messages_parse_options().
-type messages_stream_options() :: anthropic_resource_request:messages_stream_options().
-type count_params() :: #{
    model := binary(),
    messages := [message_param()],
    cache_control => map() | null,
    output_config => map(),
    speed => binary() | null,
    system => binary() | [map()] | omit,
    thinking => map(),
    tool_choice => map(),
    tools => [map()]
}.
-type effect() :: create | count_tokens | parse | stream.
-type variant() :: stable | beta.
-type wire_params() :: #{model := binary(), messages := [message_param()], atom() => term()}.
-type result() ::
    anthropic_http:dispatch_result()
    | {ok,
        anthropic_stream:stream()
        | anthropic_message_stream:stream()
        | anthropic_structured_output:parsed_message()
        | #{
            value := anthropic_structured_output:parsed_message(),
            metadata := anthropic_http:metadata()
        }}.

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
    system => binary() | [map()] | omit,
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
create(Client, #{model := _, max_tokens := _, messages := _} = Params) ->
    create(Client, Params, #{});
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
stream(Client, #{model := _, max_tokens := _, messages := _} = Params) ->
    stream(Client, Params, #{});
stream(Client, Params) ->
    case create(Client, Params#{stream => true}) of
        {ok, Raw} -> {ok, anthropic_message_stream:new(Raw)};
        {error, _} = Error -> Error
    end.

-doc "Create buffered, SSE, raw response or lazy Body output with explicit resource options.".
-spec create(anthropic_client:client(), message_params(), messages_create_options()) -> result().
create(Client, #{model := _, max_tokens := _, messages := _} = Params, Options) ->
    invoke(Client, create, Params, Options);
create(_, _, _) ->
    {error, {invalid_option, message_params}}.

-doc "Count tokens using the default resource options.".
-spec count_tokens(anthropic_client:client(), count_params()) -> result().
count_tokens(Client, Params) ->
    count_tokens(Client, Params, #{}).

-doc "Count tokens through the Messages serializer and optional wire-format synthesis.".
-spec count_tokens(anthropic_client:client(), count_params(), messages_count_options()) -> result().
count_tokens(Client, #{model := _, messages := _} = Params, Options) ->
    invoke(Client, count_tokens, Params, Options);
count_tokens(_, _, _) ->
    {error, {invalid_option, count_params}}.

-doc "Create a structured response using the default local output selection.".
-spec parse(anthropic_client:client(), message_params()) -> result().
parse(Client, Params) ->
    parse(Client, Params, #{}).

-doc "Create a buffered response and project text blocks without mutating the wire Message.".
-spec parse(anthropic_client:client(), message_params(), messages_parse_options()) -> result().
parse(Client, #{model := _, max_tokens := _, messages := _} = Params, Options) ->
    invoke(Client, parse, Params, Options);
parse(_, _, _) ->
    {error, {invalid_option, message_params}}.

-doc "Eagerly open an owned typed stream with optional output format and snapshot limits.".
-spec stream(anthropic_client:client(), message_params(), messages_stream_options()) -> result().
stream(Client, #{model := _, max_tokens := _, messages := _} = Params, Options) ->
    invoke(Client, stream, Params#{stream => true}, Options);
stream(_, _, _) ->
    {error, {invalid_option, message_params}}.

-doc "Resolve the named consumer independently of the final wire stream flag.".
-spec invoke(anthropic_client:client(), effect(), message_params() | count_params(), options()) ->
    result().
invoke(Client, Effect, Params, Options) ->
    invoke_variant(Client, stable, Effect, Params, Options).

-doc false.
-spec invoke_beta(anthropic_client:client(), effect(), wire_params(), options()) -> result().
invoke_beta(Client, Effect, Params, Options) ->
    invoke_variant(Client, beta, Effect, Params, Options).

-doc "Run shared Messages preprocessing and bind version-specific request descriptors and headers.".
-spec invoke_variant(anthropic_client:client(), variant(), effect(), wire_params(), options()) ->
    result().
invoke_variant(Client, Variant, Effect, Params, Options) when is_map(Options) ->
    Mode = maps:get(mode, Options, parsed),
    Streaming =
        maps:get(stream, Params, false) =:= true andalso
            (Effect =:= create orelse Effect =:= stream),
    case validate_mode(Variant, Effect, Streaming, Mode, Options) of
        ok ->
            Target = target_variant(Variant, Effect, Mode, Streaming),
            case anthropic_resource_request:build(Client, Target, Params, Options) of
                {ok, Request} ->
                    _ = warn(
                        Effect, maps:get(model, Params), maps:get(thinking, Params, undefined)
                    ),
                    Prepared = Request#{
                        response_descriptor => response_descriptor(Variant, Effect)
                    },
                    dispatch_resource(Client, Prepared, #{
                        effect => Effect,
                        mode => Mode,
                        streaming => Streaming,
                        options => Options,
                        variant => Variant
                    });
                {error, _} = Error ->
                    Error
            end;
        {error, _} = Error ->
            Error
    end;
invoke_variant(_, _, _, _, _) ->
    {error, {invalid_option, resource_options}}.

-doc "Select the response model separately from the outbound request descriptor.".
-spec response_descriptor(variant(), effect()) -> anthropic_schema:descriptor_id().
response_descriptor(stable, count_tokens) -> <<"MessageTokensCount">>;
response_descriptor(beta, count_tokens) -> <<"BetaMessageTokensCount">>;
response_descriptor(stable, _) -> <<"Message">>;
response_descriptor(beta, _) -> <<"BetaMessage">>.

-doc "Reject representation and format options unsupported by the selected resource operation.".
-spec validate_mode(variant(), effect(), boolean(), anthropic_resource_request:mode(), options()) ->
    ok | {error, {invalid_option, atom()}}.
validate_mode(Variant, Effect, Streaming, Mode, Options) ->
    Modes =
        case Effect of
            stream -> [parsed];
            parse when Variant =:= beta -> [parsed, with_metadata, raw];
            parse -> [parsed, with_metadata];
            create when Streaming -> [parsed, raw, lazy];
            _ -> [parsed, with_metadata, raw, lazy]
        end,
    Keys = [
        mode, headers, query, extra_json, timeout, max_retries, validation, inline_source_limits
    ],
    ModeKeys =
        case lists:member(Mode, [raw, lazy]) of
            true -> [limits];
            false -> []
        end,
    Specific =
        case {Variant, Effect} of
            {_, create} -> [workspace_id, user_profile_id];
            {stable, parse} -> [output_format];
            {beta, parse} -> [output_format, workspace_id, user_profile_id];
            {stable, count_tokens} -> [output_format, workspace_id, user_profile_id];
            {beta, count_tokens} -> [workspace_id, user_profile_id];
            {_, stream} -> [output_format, workspace_id, user_profile_id, snapshot_limits]
        end,
    ValidLimits = anthropic_message_stream:valid_snapshot_limits(
        maps:get(snapshot_limits, Options, #{})
    ),
    case
        {
            lists:member(Mode, Modes),
            maps:keys(Options) -- (Keys ++ ModeKeys ++ Specific),
            ValidLimits
        }
    of
        {false, _, _} -> {error, {invalid_option, mode}};
        {true, [Key | _], _} -> {error, {invalid_option, Key}};
        {true, [], false} -> {error, {invalid_option, snapshot_limits}};
        {true, [], true} -> ok
    end.

-doc "Apply beta-only descriptors and helper headers while reusing the stable HTTP targets.".
-spec target_variant(variant(), effect(), anthropic_resource_request:mode(), boolean()) ->
    anthropic_resource_request:target().
target_variant(stable, Effect, Mode, Streaming) ->
    target(Effect, Mode, Streaming);
target_variant(beta, count_tokens, Mode, Streaming) ->
    (target(count_tokens, Mode, Streaming))#{descriptor := <<"Beta.MessageCountTokensParams">>};
target_variant(beta, parse, Mode, Streaming) ->
    WireMode =
        case Mode of
            raw -> raw;
            _ -> with_metadata
        end,
    (target(parse, Mode, Streaming))#{
        mode := WireMode,
        descriptor := <<"Beta.ParseMessageCreateParamsBase">>,
        headers := [#{name => <<"x-stainless-helper">>, value => <<"beta.messages.parse">>}]
    };
target_variant(beta, stream, Mode, Streaming) ->
    (target(stream, Mode, Streaming))#{
        descriptor := <<"Beta.Messages.CreateWireParams">>,
        headers := [
            #{name => <<"x-stainless-helper-method">>, value => <<"stream">>},
            #{name => <<"x-stainless-stream-helper">>, value => <<"beta.messages">>}
        ]
    };
target_variant(beta, create, Mode, Streaming) ->
    (target(create, Mode, Streaming))#{descriptor := <<"Beta.Messages.CreateWireParams">>}.

-doc "Select the pinned Messages path and named request descriptor.".
-spec target(effect(), anthropic_resource_request:mode(), boolean()) ->
    anthropic_resource_request:target().
target(count_tokens, Mode, _) ->
    #{
        method => post,
        path => <<"/v1/messages/count_tokens">>,
        mode => Mode,
        descriptor => <<"MessageCountTokensParams">>
    };
target(parse, _, _) ->
    #{
        method => post,
        path => <<"/v1/messages">>,
        mode => with_metadata,
        headers => [#{name => <<"x-stainless-helper">>, value => <<"messages.parse">>}],
        descriptor => <<"Messages.ParseWireParams">>
    };
target(stream, Mode, _) ->
    #{
        method => post,
        path => <<"/v1/messages">>,
        mode => Mode,
        descriptor => <<"Messages.CreateWireParams">>,
        headers => [
            #{name => <<"x-stainless-helper-method">>, value => <<"stream">>},
            #{name => <<"x-stainless-stream-helper">>, value => <<"messages">>}
        ]
    };
target(_, Mode, _) ->
    #{
        method => post,
        path => <<"/v1/messages">>,
        mode => Mode,
        descriptor => <<"Messages.CreateWireParams">>
    }.

-type dispatch_options() :: #{
    effect := effect(),
    variant := variant(),
    mode := anthropic_resource_request:mode(),
    streaming := boolean(),
    options := options()
}.

-doc "Dispatch the prepared request through the selected resource consumer.".
-spec dispatch_resource(
    anthropic_client:client(), anthropic_http:api_request(), dispatch_options()
) ->
    result().
dispatch_resource(Client, Request, #{effect := stream, options := Options, variant := Variant}) ->
    case anthropic_http:open_stream(Client, maps:remove(response_descriptor, Request)) of
        {ok, Raw} ->
            case
                anthropic_message_stream:new(
                    Raw,
                    maps:get(snapshot_limits, Options, #{}),
                    maps:get(output_format, Options, omit),
                    stream_dialect(Variant, Raw)
                )
            of
                {ok, _} = Result ->
                    Result;
                {error, _} = Error ->
                    _ = anthropic_stream:close(Raw),
                    Error
            end;
        {error, _} = Error ->
            Error
    end;
dispatch_resource(Client, Request, #{effect := create, mode := parsed, streaming := true}) ->
    anthropic_http:open_stream(Client, maps:remove(response_descriptor, Request));
dispatch_resource(Client, Request, #{effect := parse, mode := raw, options := Options}) ->
    case anthropic_client:request(Client, Request) of
        {ok, Response} ->
            {ok,
                anthropic_response:with_output_format(
                    Response, maps:get(output_format, Options, omit)
                )};
        {error, _} = Error ->
            Error
    end;
dispatch_resource(Client, Request, #{effect := parse, mode := Mode, options := Options}) ->
    case anthropic_client:request(Client, Request) of
        {ok, #{value := Message, metadata := Metadata}} ->
            case
                anthropic_structured_output:project(
                    Message, maps:get(output_format, Options, omit), Metadata
                )
            of
                {ok, Parsed} when Mode =:= with_metadata ->
                    {ok, #{value => Parsed, metadata => Metadata}};
                Result ->
                    Result
            end;
        {error, _} = Error ->
            Error
    end;
dispatch_resource(Client, Request, _) ->
    anthropic_client:request(Client, Request).

-doc "Bind the beta event accumulator and the mode negotiated by the request's beta option.".
-spec stream_dialect(variant(), anthropic_stream:stream()) ->
    #{dialect := variant(), tool_mode := anthropic_partial_json:mode()}.
stream_dialect(stable, _) ->
    #{dialect => stable, tool_mode => partial};
stream_dialect(beta, Raw) ->
    #{dialect => beta, tool_mode => anthropic_stream:tool_mode(Raw)}.

-doc "Emit pinned deprecation warnings for resource calls that generate a message.".
-spec warn(effect(), binary(), term()) -> ok.
warn(count_tokens, _, _) ->
    ok;
warn(_, Model, Thinking) ->
    ok = warn_deprecated_model(Model),
    case {lists:member(Model, [<<"claude-opus-4-6">>, <<"claude-mythos-preview">>]), Thinking} of
        {true, #{type := <<"enabled">>}} -> warn_adaptive(Model);
        {true, #{<<"type">> := <<"enabled">>}} -> warn_adaptive(Model);
        _ -> ok
    end.

-doc "Warn about an allowlisted model's deprecated thinking mode without recording request data.".
-spec warn_adaptive(binary()) -> ok.
warn_adaptive(Model) ->
    logger:warning(#{event => anthropic_thinking_adaptive_recommended, model => Model}).
