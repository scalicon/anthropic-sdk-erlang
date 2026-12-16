%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_serialization).

-moduledoc "Native request projections and structured-output JSON Schema transformation.".

-export([serialize/3, serialize_fragment/3, transform_schema/1]).
-export_type([serialize_options/0]).

-type id() :: anthropic_schema:descriptor_id().
-type object() :: #{binary() => json:decode_value()}.
-type path() :: anthropic_schema:value_path().
-type schema_error() :: anthropic_schema:schema_error().
-type serialize_options() :: #{location := body | query, validation => strict | tolerant}.
-type graph_budget() :: #{descriptors := non_neg_integer(), edges := non_neg_integer()}.

-doc "Serialize a descriptor value, allowing scalar and array roots for JSON bodies only.".
-spec serialize(id(), term(), serialize_options()) ->
    {ok, json:decode_value()} | {error, anthropic_model:model_error()}.
serialize(Id, Value, #{location := Location} = Options) when
    Location =:= body; Location =:= query
->
    case maps:keys(Options) -- [location, validation] of
        [] ->
            Mode = maps:get(validation, Options, strict),
            case anthropic_model:construct(Id, strip_omit(Value, 128), #{validation => Mode}) of
                {ok, Model} ->
                    case anthropic_model:to_map(Model, #{}) of
                        {ok, Result} when is_map(Result) ->
                            select_wire_location(Id, Result, Location);
                        {ok, Result} when Location =:= body -> {ok, Result};
                        {ok, _} ->
                            invalid_projection(Id);
                        {error, _} = Error ->
                            Error
                    end;
                {error, _} = Error ->
                    Error
            end;
        _ ->
            invalid_projection(Id)
    end;
serialize(Id, _, _) ->
    invalid_projection(Id).

-doc false.
-spec serialize_fragment(id(), term(), body | query) ->
    {ok, json:decode_value()} | {error, anthropic_model:model_error()}.
serialize_fragment(Id, Value, Part) ->
    Input = strip_omit(Value, 128),
    case anthropic_model:construct_fragment(Id, Input, strict, Part) of
        {ok, Model} ->
            case anthropic_model:to_map(Model, #{}) of
                {ok, Projection} when is_map(Projection) ->
                    select_wire_location(Id, Projection, Part);
                {ok, Projection} when Part =:= body -> {ok, Projection};
                {ok, _} ->
                    invalid_projection(Id);
                {error, _} = Error ->
                    Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Select body or query fields when an operation descriptor includes separate input locations.".
-spec select_wire_location(id(), object(), body | query) ->
    {ok, json:decode_value()} | {error, anthropic_model:model_error()}.
select_wire_location(Id, Result, Location) ->
    case anthropic_schema:resolve(Id) of
        {ok, Canonical} ->
            case anthropic_schema:descriptor(Canonical) of
                {ok, #{shape := #{kind := object, fields := Fields}}} ->
                    select_wire_fields(Id, Location, Result, Fields);
                {ok, _} ->
                    {ok, Result};
                {error, _} = Error ->
                    Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Select the root body argument or filter the declared body and query input fields.".
-spec select_wire_fields(id(), body | query, object(), [anthropic_schema:field()]) ->
    {ok, json:decode_value()} | {error, anthropic_model:model_error()}.
select_wire_fields(Id, Location, Result, Fields) ->
    Locations = [{Kind, Wire} || #{location := Kind, wire_name := Wire} <- Fields],
    case {Location, lists:keyfind(body_value, 1, Locations), Locations} of
        {body, {body_value, Wire}, _} ->
            case maps:find(Wire, Result) of
                {ok, Value} ->
                    {ok, Value};
                error ->
                    {error, {model_error, #{descriptor => Id, path => [Wire], reason => missing}}}
            end;
        {_, _, []} ->
            {ok, Result};
        _ ->
            {ok, maps:with([Wire || {Kind, Wire} <- Locations, Kind =:= Location], Result)}
    end.

-doc "Remove explicit omitted object entries without accepting an omit marker as an array element.".
-spec strip_omit(term(), 0..128) -> term().
strip_omit(Value, 0) ->
    Value;
strip_omit(Value, Depth) when is_map(Value) ->
    maps:map(
        fun(_, Item) -> strip_omit(Item, Depth - 1) end,
        maps:filter(fun(_, Item) -> Item =/= omit end, Value)
    );
strip_omit(Value, Depth) when is_list(Value) ->
    [strip_omit(Item, Depth - 1) || Item <- Value];
strip_omit(Value, _) ->
    Value.

-doc "Return an explicit invalid projection option for a known descriptor identifier.".
-spec invalid_projection(id()) -> {error, anthropic_model:model_error()}.
invalid_projection(Id) ->
    {error, {model_error, #{descriptor => Id, path => [], reason => invalid_option}}}.

-doc "Transform a JSON Schema map or a registered descriptor for strict structured output.".
-spec transform_schema(object() | id()) -> {ok, object()} | {error, schema_error()}.
transform_schema(Input) ->
    try
        Schema =
            case Input of
                Id when is_binary(Id) -> schema_from_descriptor(Id);
                Obj when is_map(Obj) -> Obj;
                _ -> schema_error([])
            end,
        _ = check_nodes(Schema, 128, 262144),
        {ok, transform(Schema, [])}
    catch
        throw:{schema_error, _} = Error -> {error, Error}
    end.

-doc "Reject pathological schema sizes before descending into structural children.".
-spec check_nodes(term(), integer(), integer()) -> non_neg_integer().
check_nodes(_, Depth, Left) when Depth < 0; Left =< 0 ->
    throw({schema_error, #{reason => limit_exceeded, path => []}});
check_nodes(Value, Depth, Left) when is_map(Value) ->
    maps:fold(
        fun
            (Key, Item, Budget) when is_binary(Key) ->
                check_nodes(Item, Depth - 1, Budget);
            (_, _, _) ->
                schema_error([])
        end,
        Left - 1,
        Value
    );
check_nodes(Value, Depth, Left) when is_list(Value) ->
    lists:foldl(fun(Item, Budget) -> check_nodes(Item, Depth - 1, Budget) end, Left - 1, Value);
check_nodes(Value, _, Left) when
    is_binary(Value); is_number(Value); is_boolean(Value); Value =:= null
->
    Left - 1;
check_nodes(_, _, _) ->
    schema_error([]).

-doc "Retain definitions before processing a root reference, as in the pinned transform.".
-spec transform(term(), path()) -> object().
transform(Schema, Path) when is_map(Schema) ->
    {Defs, WithoutDefs} = take_children(<<"$defs">>, Schema, Path),
    case maps:take(<<"$ref">>, WithoutDefs) of
        {Ref, Rest} when is_binary(Ref) ->
            maps:merge(Defs#{<<"$ref">> => Ref}, non_null_fields([<<"description">>], Rest));
        {null, Rest} ->
            transform_shape(Rest, Defs, Path);
        {_, _} ->
            schema_error([<<"$ref">> | Path]);
        error ->
            transform_shape(WithoutDefs, Defs, Path)
    end;
transform(_, Path) ->
    schema_error(Path).

-doc "Normalize combinators, literal values and primitive/structured schema types.".
-spec transform_shape(object(), object(), path()) -> object().
transform_shape(Schema, Base, Path) ->
    Common = non_null_fields([<<"title">>, <<"description">>], Schema),
    Literals = literal_fields(Schema),
    Type = maps:get(<<"type">>, non_null_fields([<<"type">>], Schema), undefined),
    Remaining = maps:without(
        [<<"type">>, <<"title">>, <<"description">> | maps:keys(Literals)], Schema
    ),
    {Choices, Rest} = take_choices([<<"anyOf">>, <<"oneOf">>, <<"allOf">>], Remaining, Path),
    Head = maps:merge(maps:merge(Base, Common), maps:merge(Literals, Choices)),
    case {Type, map_size(Choices), map_size(Literals)} of
        {undefined, 0, 0} ->
            schema_error(Path);
        {_, _, Count} when Count > 0 -> annotate(Head, Rest);
        {undefined, _, 0} ->
            annotate(Head, Rest);
        {_, ChoiceCount, 0} ->
            {Typed, Left} = transform_type(Type, Rest, Path),
            Root =
                case ChoiceCount of
                    0 -> Head#{<<"type">> => Type};
                    _ -> Head
                end,
            annotate(maps:merge(Root, Typed), Left)
    end.

-doc "Select optional schema keywords with an explicit JSON value other than null.".
-spec non_null_fields([binary()], object()) -> object().
non_null_fields(Keys, Schema) ->
    maps:filter(fun(_, Value) -> Value =/= null end, maps:with(Keys, Schema)).

-doc "Convert oneOf to anyOf, preserving the pinned preference order between combinators.".
-spec take_choices([binary()], object(), path()) -> {object(), object()}.
take_choices(Keys, Schema, Path) ->
    Remain = maps:without(Keys, Schema),
    case
        [
            {Key, Children}
         || Key <- Keys, Children <- [maps:get(Key, Schema, null)], is_list(Children)
        ]
    of
        [{Key, Children} | _] ->
            NewKey =
                case Key of
                    <<"oneOf">> -> <<"anyOf">>;
                    _ -> Key
                end,
            {
                #{
                    NewKey => [
                        transform(Child, [Index, Key | Path])
                     || {Index, Child} <- lists:enumerate(0, Children)
                    ]
                },
                Remain
            };
        [] ->
            {#{}, Remain}
    end.

-doc "Keep literal enum and const keywords only for JSON primitive values.".
-spec literal_fields(object()) -> object().
literal_fields(Schema) ->
    maps:filter(
        fun
            (<<"enum">>, [_ | _] = List) -> lists:all(fun primitive/1, List);
            (<<"const">>, Value) -> primitive(Value);
            (_, _) -> false
        end,
        maps:with([<<"enum">>, <<"const">>], Schema)
    ).

-doc "Recognize JSON scalar values allowed as strict schema literals.".
-spec primitive(json:decode_value()) -> boolean().
primitive(Value) ->
    is_binary(Value) orelse is_number(Value) orelse is_boolean(Value) orelse Value =:= null.

-doc "Process object properties, array items, and supported string formats.".
-spec transform_type(binary(), object(), path()) -> {object(), object()}.
transform_type(<<"object">>, Schema, Path) ->
    {Properties, Remaining} = take_children(<<"properties">>, Schema, Path),
    Required = non_null_fields([<<"required">>], Remaining),
    {
        maps:merge(
            maps:merge(
                #{<<"properties">> => #{}, <<"additionalProperties">> => false},
                Properties
            ),
            Required
        ),
        maps:without([<<"required">>, <<"additionalProperties">>], Remaining)
    };
transform_type(<<"array">>, Schema, Path) ->
    {Items, Rest} =
        case maps:take(<<"items">>, Schema) of
            {null, Next} -> {#{}, Next};
            {Item, Next} -> {#{<<"items">> => transform(Item, [<<"items">> | Path])}, Next};
            error -> {#{}, Schema}
        end,
    case maps:find(<<"minItems">>, Rest) of
        {ok, null} ->
            {Items, maps:remove(<<"minItems">>, Rest)};
        {ok, N} when N =:= 0; N =:= 1 ->
            {Items#{<<"minItems">> => N}, maps:remove(<<"minItems">>, Rest)};
        _ ->
            {Items, Rest}
    end;
transform_type(<<"string">>, Schema, _) ->
    Format = maps:get(<<"format">>, Schema, undefined),
    Supported = [
        <<"date-time">>,
        <<"date">>,
        <<"time">>,
        <<"duration">>,
        <<"email">>,
        <<"hostname">>,
        <<"uri">>,
        <<"ipv4">>,
        <<"ipv6">>,
        <<"uuid">>
    ],
    case lists:member(Format, Supported) of
        true ->
            {#{<<"format">> => Format}, maps:remove(<<"format">>, Schema)};
        false when Format =:= null; Format =:= <<>> ->
            {#{}, maps:remove(<<"format">>, Schema)};
        false ->
            {#{}, Schema}
    end;
transform_type(Type, Schema, _) when
    Type =:= <<"boolean">>; Type =:= <<"integer">>; Type =:= <<"number">>; Type =:= <<"null">>
->
    {#{}, Schema};
transform_type(_, _, Path) ->
    schema_error(Path).

-doc "Transform named child schemas without modifying the input document.".
-spec take_children(binary(), object(), path()) -> {object(), object()}.
take_children(Key, Schema, Path) ->
    case maps:take(Key, Schema) of
        {null, Rest} when Key =:= <<"$defs">> ->
            {#{}, Rest};
        {Map, Rest} when is_map(Map) ->
            {
                #{Key => maps:map(fun(Name, Item) -> transform(Item, [Name, Key | Path]) end, Map)},
                Rest
            };
        {_, _} ->
            schema_error([Key | Path]);
        error ->
            {#{}, Schema}
    end.

-doc "Describe unsupported constraints deterministically without changing the input schema.".
-spec annotate(object(), object()) -> object().
annotate(Head, Rest) when map_size(Rest) =:= 0 -> Head;
annotate(Head, Rest) ->
    Fields = [
        [Key, <<": ">>, annotation_value(Value)]
     || {Key, Value} <- lists:sort(maps:to_list(Rest))
    ],
    Prefix =
        case maps:get(<<"description">>, Head, undefined) of
            Description when is_binary(Description) -> [Description, <<"\n\n">>];
            _ -> []
        end,
    Head#{
        <<"description">> => iolist_to_binary([
            Prefix, <<"{">>, lists:join(<<", ">>, Fields), <<"}">>
        ])
    }.

-doc "Render simple pinned constraint values without introducing a generic Python term printer.".
-spec annotation_value(json:decode_value()) -> iodata().
annotation_value(Value) when is_binary(Value) -> Value;
annotation_value(true) -> <<"True">>;
annotation_value(false) -> <<"False">>;
annotation_value(null) -> <<"None">>;
annotation_value(Value) -> json:encode(Value).

-doc "Project a registered descriptor, preserving shared and recursive references as definitions.".
-spec schema_from_descriptor(id()) -> object().
schema_from_descriptor(Id) ->
    {Schema, Refs} = descriptor_shape(Id),
    Budget = #{descriptors => 32767, edges => 262144},
    case descriptor_defs(Refs, #{}, graph_edges(Id, Refs, Budget)) of
        Defs when map_size(Defs) =:= 0 -> Schema;
        Defs -> Schema#{<<"$defs">> => Defs}
    end.

-doc "Visit reachable references once, reserving the name before following structural cycles.".
-spec descriptor_defs([id()], #{id() => object()}, graph_budget()) -> #{id() => object()}.
descriptor_defs([], Defs, _) ->
    Defs;
descriptor_defs([Id | Rest], Defs, Budget) when is_map_key(Id, Defs) ->
    descriptor_defs(Rest, Defs, Budget);
descriptor_defs([Id | _], _, #{descriptors := 0}) ->
    throw({schema_error, #{reason => limit_exceeded, id => Id, path => [<<"$defs">>, Id]}});
descriptor_defs([Id | Rest], Defs, #{descriptors := Left} = Budget) ->
    {Shape, Refs} = referenced_descriptor(Id),
    Remaining = graph_edges(Id, Refs, Budget#{descriptors := Left - 1}),
    descriptor_defs(Refs ++ Rest, Defs#{Id => Shape}, Remaining).

-doc "Reserve outgoing graph edges before adding them to the traversal worklist.".
-spec graph_edges(id(), [id()], graph_budget()) -> graph_budget().
graph_edges(Id, Refs, #{edges := Left} = Budget) ->
    case length(Refs) of
        Count when Count =< Left ->
            Budget#{edges := Left - Count};
        _ ->
            throw({schema_error, #{reason => limit_exceeded, id => Id, path => [<<"$defs">>, Id]}})
    end.

-doc "Distinguish a missing nested reference from an unknown root schema requested by the caller.".
-spec referenced_descriptor(id()) -> {object(), [id()]}.
referenced_descriptor(Id) ->
    try
        descriptor_shape(Id)
    catch
        throw:{schema_error, #{reason := unknown_id} = Error} ->
            throw({schema_error, Error#{reason := invalid_reference, path => [<<"$defs">>, Id]}})
    end.

-doc "Resolve aliases and project the canonical value, object or discriminator shape.".
-spec descriptor_shape(id()) -> {object(), [id()]}.
descriptor_shape(Id) ->
    case anthropic_schema:resolve(Id) of
        {ok, Canonical} ->
            case anthropic_schema:descriptor(Canonical) of
                {ok, #{shape := #{kind := value, type := Type}}} ->
                    descriptor_type(Type);
                {ok, #{shape := #{kind := object, fields := Fields}}} ->
                    descriptor_fields(Fields);
                {ok, #{shape := #{kind := discriminated, branches := Branches} = Shape}} ->
                    Refs = [{ref, Ref} || Ref <- maps:values(Branches)],
                    Types =
                        case maps:get(nullable, Shape, false) of
                            true -> Refs ++ [{literal, [null]}];
                            false -> Refs
                        end,
                    descriptor_type({union, Types});
                {error, Error} ->
                    throw(Error)
            end;
        {error, Error} ->
            throw(Error)
    end.

-doc "Collect wire properties, required names and references, excluding local projection fields.".
-spec descriptor_fields([anthropic_schema:field()]) -> {object(), [id()]}.
descriptor_fields(Fields) ->
    WireFields = [Field || Field <- Fields, not is_map_key(local_only, Field)],
    {Properties, Refs} = lists:mapfoldl(
        fun(#{wire_name := Name, type := Type, nullable := Nullable}, Seen) ->
            {Shape, More} = descriptor_type(Type),
            Property =
                case Nullable of
                    true -> #{<<"anyOf">> => [Shape, #{<<"type">> => <<"null">>}]};
                    false -> Shape
                end,
            {{Name, Property}, More ++ Seen}
        end,
        [],
        WireFields
    ),
    Required = [Name || #{required := true, wire_name := Name} <- WireFields],
    {
        #{
            <<"type">> => <<"object">>,
            <<"properties">> => maps:from_list(Properties),
            <<"required">> => Required
        },
        Refs
    }.

-doc "Convert a descriptor type to JSON Schema and return its direct references.".
-spec descriptor_type(anthropic_schema:value_type()) -> {object(), [id()]}.
descriptor_type({literal, Values}) ->
    {#{<<"enum">> => Values}, []};
descriptor_type({ref, Id}) ->
    Escaped = binary:replace(
        binary:replace(Id, <<"~">>, <<"~0">>, [global]),
        <<"/">>,
        <<"~1">>,
        [global]
    ),
    Ref = uri_string:quote(Escaped),
    {#{<<"$ref">> => <<"#/$defs/", Ref/binary>>}, [Id]};
descriptor_type({list, Type}) ->
    {Item, Refs} = descriptor_type(Type),
    {#{<<"type">> => <<"array">>, <<"items">> => Item}, Refs};
descriptor_type({array_length, {Min, Max, Type}}) ->
    {Array, Refs} = descriptor_type({list, Type}),
    Bounded = Array#{<<"minItems">> => Min},
    case Max of
        infinity -> {Bounded, Refs};
        _ -> {Bounded#{<<"maxItems">> => Max}, Refs}
    end;
descriptor_type({union, Types}) ->
    {Items, Refs} = lists:mapfoldl(
        fun(Type, Seen) ->
            {Item, More} = descriptor_type(Type),
            {Item, More ++ Seen}
        end,
        [],
        Types
    ),
    {#{<<"anyOf">> => Items}, Refs};
descriptor_type(any_json) ->
    schema_error([]);
descriptor_type(non_negative_integer) ->
    {#{<<"type">> => <<"integer">>, <<"minimum">> => 0}, []};
descriptor_type(positive_integer) ->
    {#{<<"type">> => <<"integer">>, <<"minimum">> => 1}, []};
descriptor_type({integer_range, {Min, unbounded}}) ->
    {#{<<"type">> => <<"integer">>, <<"minimum">> => Min}, []};
descriptor_type({integer_range, {unbounded, Max}}) ->
    {#{<<"type">> => <<"integer">>, <<"maximum">> => Max}, []};
descriptor_type({integer_range, {Min, Max}}) ->
    {#{<<"type">> => <<"integer">>, <<"minimum">> => Min, <<"maximum">> => Max}, []};
descriptor_type({number_range, {Min, Max}}) ->
    {#{<<"type">> => <<"number">>, <<"minimum">> => Min, <<"maximum">> => Max}, []};
descriptor_type({string_max_length, Max}) ->
    {#{<<"type">> => <<"string">>, <<"maxLength">> => Max}, []};
descriptor_type({formatted_string, Format}) ->
    {#{<<"type">> => <<"string">>, <<"format">> => atom_to_binary(Format)}, []};
descriptor_type({string_length, {Min, infinity}}) ->
    {#{<<"type">> => <<"string">>, <<"minLength">> => Min}, []};
descriptor_type({string_length, {Min, Max}}) ->
    {#{<<"type">> => <<"string">>, <<"minLength">> => Min, <<"maxLength">> => Max}, []};
descriptor_type({string_pattern, #{expression := Pattern, min := Min, max := Max}}) ->
    {Lengths, []} = descriptor_type({string_length, {Min, Max}}),
    {Lengths#{<<"pattern">> => Pattern}, []};
descriptor_type({dictionary, any_json}) ->
    {#{<<"type">> => <<"object">>}, []};
descriptor_type({dictionary, Type}) ->
    {Item, Refs} = descriptor_type(Type),
    {#{<<"type">> => <<"object">>, <<"additionalProperties">> => Item}, Refs};
descriptor_type(Primitive) ->
    {#{<<"type">> => atom_to_binary(Primitive)}, []}.

-doc "Signal a tagged invalid schema with the exact traversed path.".
-spec schema_error(path()) -> no_return().
schema_error(Path) ->
    throw({schema_error, #{reason => invalid_schema, path => lists:reverse(Path)}}).
