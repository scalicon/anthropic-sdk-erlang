%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_response).

-moduledoc "Immutable HTTP metadata, entity bytes and an optional parsed projection.".

-export([from_wire/3, metadata/1, body/1, parse/2]).
-export([with_output_format/2, with_default_validation/2, validate_model/3]).
-export_type([response/0, target/0, parsed_value/0, response_error/0]).

-type target() ::
    bytes
    | text
    | json
    | structured_output
    | #{descriptor := anthropic_schema:descriptor_id(), validation => tolerant | strict}.
-type parsed_value() ::
    json:decode_value() | anthropic_model:model() | anthropic_structured_output:parsed_message().
-type metadata() :: anthropic_http:metadata().
-type response_error() ::
    {response_error, #{
        reason :=
            invalid_json
            | invalid_utf8
            | {validation, anthropic_model:model_error()}
            | invalid_target,
        metadata := metadata(),
        body := binary()
    }}
    | anthropic_structured_output:failure().
-opaque response() :: #{
    metadata := metadata(),
    bytes := binary(),
    max_cache_bytes := non_neg_integer(),
    default_validation => tolerant | strict,
    output_format => anthropic_structured_output:format(),
    cache => #{key := target(), value := parsed_value()}
}.

-doc "Wrap bytes and metadata obtained from a completed transport response.".
-spec from_wire(metadata(), binary(), non_neg_integer()) -> response().
from_wire(Metadata, Bytes, MaxCache) ->
    #{metadata => Metadata, bytes => Bytes, max_cache_bytes => MaxCache}.

-doc "Return the observed status and headers, preserving repeated values.".
-spec metadata(response()) -> metadata().
metadata(#{metadata := Metadata}) -> Metadata.

-doc "Return the original entity bytes without parsing or transport activity.".
-spec body(response()) -> binary().
body(#{bytes := Bytes}) -> Bytes.

-doc false.
-spec with_output_format(response(), anthropic_structured_output:format()) -> response().
with_output_format(Response, Format) ->
    maps:remove(cache, Response#{output_format => Format}).

-doc "Carry the Client default into deferred model parsing. An explicit target option still wins.".
-spec with_default_validation(response(), tolerant | strict) -> response().
with_default_validation(Response, Validation) ->
    maps:remove(cache, Response#{default_validation => Validation}).

-doc "Apply inherited strict validation to already decoded data while preserving the wire value.".
-spec validate_model(response(), anthropic_schema:descriptor_id(), json:decode_value()) ->
    ok | {error, {response_validation, anthropic_model:model_error()}}.
validate_model(#{default_validation := strict}, Descriptor, Value) ->
    case anthropic_model:construct(Descriptor, Value, #{validation => strict}) of
        {ok, _} -> ok;
        {error, Reason} -> {error, {response_validation, Reason}}
    end;
validate_model(_, _, _) ->
    ok.

-doc "Parse as bytes, UTF-8 text, JSON, or a specific model; retain at most one bounded cache entry.".
-spec parse(response(), target()) -> {ok, parsed_value(), response()} | {error, response_error()}.
parse(Response, Target) ->
    Key =
        case Target of
            #{descriptor := _} ->
                maps:merge(
                    #{validation => maps:get(default_validation, Response, tolerant)}, Target
                );
            _ ->
                Target
        end,
    case Response of
        #{cache := #{key := Key, value := Value}} ->
            {ok, Value, Response};
        #{bytes := Bytes, max_cache_bytes := Limit, metadata := Metadata} ->
            case decode_target(Key, Response) of
                {ok, Value} ->
                    Cached =
                        case erlang:external_size(Value) =< Limit of
                            true -> Response#{cache => #{key => Key, value => Value}};
                            false -> maps:remove(cache, Response)
                        end,
                    {ok, Value, Cached};
                {error, {structured_output_error, _}} = Error ->
                    Error;
                {error, Reason} ->
                    {error,
                        {response_error, #{reason => Reason, metadata => Metadata, body => Bytes}}}
            end
    end.

-doc "Run the deferred structured projection using the original request descriptor and response metadata.".
-spec decode_target(target(), response()) ->
    {ok, parsed_value()}
    | {error,
        invalid_json
        | invalid_utf8
        | invalid_target
        | {validation, anthropic_model:model_error()}
        | anthropic_structured_output:failure()}.
decode_target(structured_output, #{output_format := Format, bytes := Bytes, metadata := Metadata}) ->
    case decode(json, Bytes) of
        {ok, Message} when is_map(Message) ->
            anthropic_structured_output:project(Message, Format, Metadata);
        _ ->
            {error, invalid_json}
    end;
decode_target(Target, #{bytes := Bytes}) ->
    decode(Target, Bytes).

-doc "Decode explicitly without runtime coercion and preserve descriptor validation errors.".
-spec decode(target(), binary()) ->
    {ok, parsed_value()}
    | {error,
        invalid_json | invalid_utf8 | invalid_target | {validation, anthropic_model:model_error()}}.
decode(bytes, Bytes) ->
    {ok, Bytes};
decode(text, Bytes) ->
    case unicode:characters_to_binary(Bytes) of
        Bytes -> {ok, Bytes};
        _ -> {error, invalid_utf8}
    end;
decode(json, Bytes) ->
    try json:decode(Bytes) of
        Value -> {ok, Value}
    catch
        error:_ -> {error, invalid_json}
    end;
decode(#{descriptor := Id, validation := Mode} = Target, Bytes) when
    is_binary(Id), map_size(Target) =:= 2, (Mode =:= strict orelse Mode =:= tolerant)
->
    case decode(json, Bytes) of
        {ok, Value} ->
            case anthropic_model:construct(Id, Value, #{validation => Mode}) of
                {ok, _} = Result -> Result;
                {error, Reason} -> {error, {validation, Reason}}
            end;
        {error, _} = Error ->
            Error
    end;
decode(_, _) ->
    {error, invalid_target}.
