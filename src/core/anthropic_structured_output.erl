%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_structured_output).

-moduledoc "Format synthesis and local projections for structured Messages output.".

-export([prepare/2, project/3, value/2]).
-export_type([format/0, message/0, parsed_message/0, projection/0, failure/0, reason/0]).

-type id() :: anthropic_schema:descriptor_id().
-type format() :: #{descriptor := id()} | null | omit.
-type message() :: #{binary() => json:decode_value()}.
-type projection() :: #{index := non_neg_integer(), value := json:decode_value()}.
-type parsed_message() :: #{message := message(), parsed_output := [projection()]}.
-type reason() :: invalid_json | null_expected | anthropic_model:model_error().
-type failure() ::
    {structured_output_error, #{
        index := non_neg_integer(),
        reason := reason(),
        metadata := anthropic_http:metadata(),
        partial := parsed_message(),
        cleanup := confirmed | unconfirmed
    }}.

-doc "Apply a selected schema to the named output config before the caller merges extras.".
-spec prepare(format(), map()) -> {ok, map()} | {error, term()}.
prepare(Format, Body) when Format =:= omit; Format =:= null ->
    {ok, Body};
prepare(#{descriptor := Id} = Format, Body) when is_binary(Id), map_size(Format) =:= 1 ->
    case maps:get(<<"output_config">>, Body, #{}) of
        Config when is_map(Config) ->
            case anthropic_serialization:transform_schema(Id) of
                {ok, Schema} ->
                    WireFormat = #{<<"type">> => <<"json_schema">>, <<"schema">> => Schema},
                    {ok, Body#{<<"output_config">> => Config#{<<"format">> => WireFormat}}};
                {error, _} = Error ->
                    Error
            end;
        _ ->
            {error, {invalid_option, output_config}}
    end;
prepare(_, _) ->
    {error, {invalid_option, output_format}}.

-doc "Validate a text block against the local descriptor and return its native JSON projection.".
-spec value(binary(), #{descriptor := id()} | null) ->
    {ok, json:decode_value()} | {error, reason()}.
value(Text, Format) ->
    try json:decode(Text) of
        Json -> validate(Json, Format)
    catch
        error:_ -> {error, invalid_json}
    end.

-doc "Use native strict model validation or require null for an explicit null stream format.".
-spec validate(json:decode_value(), #{descriptor := id()} | null) ->
    {ok, json:decode_value()} | {error, reason()}.
validate(null, null) ->
    {ok, null};
validate(_, null) ->
    {error, null_expected};
validate(Json, #{descriptor := Id}) ->
    case anthropic_model:construct(Id, Json, #{validation => strict}) of
        {ok, Model} -> anthropic_model:to_map(Model, #{});
        {error, _} = Error -> Error
    end.

-doc "Project text blocks in original content order and keep the observed Message unchanged.".
-spec project(message(), format(), anthropic_http:metadata()) ->
    {ok, parsed_message()} | {error, failure()}.
project(Message, Format, _) when Format =:= omit; Format =:= null ->
    {ok, #{message => Message, parsed_output => []}};
project(Message, Format, Metadata) ->
    Content = maps:get(<<"content">>, Message, []),
    project_blocks(
        Content,
        #{index => 0, parsed => [], format => Format},
        #{message => Message, metadata => Metadata}
    ).

-type progress() :: #{index := non_neg_integer(), parsed := [projection()], format := format()}.
-type response_context() :: #{message := message(), metadata := anthropic_http:metadata()}.

-doc "Accumulate successful text projections and preserve the full response on first failure.".
-spec project_blocks(json:decode_value(), progress(), response_context()) ->
    {ok, parsed_message()} | {error, failure()}.
project_blocks(
    [#{<<"type">> := <<"text">>, <<"text">> := Text} | Rest],
    #{index := Index, format := Format, parsed := Parsed} = Progress,
    Context
) when is_binary(Text) ->
    case value(Text, Format) of
        {ok, Value} ->
            project_blocks(
                Rest,
                Progress#{
                    index := Index + 1, parsed := [#{index => Index, value => Value} | Parsed]
                },
                Context
            );
        {error, Reason} ->
            project_failure(Progress, Context, Reason)
    end;
project_blocks([#{<<"type">> := <<"text">>} | _], Progress, Context) ->
    project_failure(Progress, Context, invalid_json);
project_blocks([_ | Rest], #{index := Index} = Progress, Context) ->
    project_blocks(Rest, Progress#{index := Index + 1}, Context);
project_blocks([], #{parsed := Parsed}, #{message := Message}) ->
    {ok, #{message => Message, parsed_output => lists:reverse(Parsed)}};
project_blocks(_, Progress, Context) ->
    project_failure(Progress, Context, invalid_json).

-doc "Return a post-response failure with the original Message and completed projections.".
-spec project_failure(progress(), response_context(), reason()) -> {error, failure()}.
project_failure(
    #{index := Index, parsed := Parsed}, #{message := Message, metadata := Meta}, Reason
) ->
    {error,
        {structured_output_error, #{
            index => Index,
            reason => Reason,
            metadata => Meta,
            cleanup => confirmed,
            partial => #{message => Message, parsed_output => lists:reverse(Parsed)}
        }}}.
