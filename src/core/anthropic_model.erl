%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_model).

-moduledoc "Explicit native projections of pinned schema descriptors.".

-export([construct/3, fields_set/1, model_dump/2, model_dump_json/2, to_map/2, to_json/2]).
-export([construct_fragment/4]).
-export_type([model/0, construct_options/0, dump_options/0, model_error/0, reason/0]).

-type value() :: json:decode_value().
-type id() :: anthropic_schema:descriptor_id().
-type path() :: anthropic_schema:value_path().
-type field() :: anthropic_schema:field().
-type presence() :: #{fields := [binary()], rules := [field()], extras := #{binary() => value()}}.
-type index() :: #{path() => presence()}.
-type validation() :: strict | tolerant.
-type construct_options() :: #{validation => validation()}.
-type selection() :: #{binary() | non_neg_integer() => true | selection()}.
-type dump_options() :: #{
    by_alias => boolean(),
    exclude_unset => boolean(),
    exclude_defaults => boolean(),
    exclude_none => boolean(),
    include => selection(),
    exclude => selection()
}.
-opaque model() :: #{descriptor := id(), value := value(), presence := index()}.
-type reason() ::
    missing
    | null_not_allowed
    | invalid_type
    | unknown_field
    | alias_collision
    | missing_discriminator
    | unknown_discriminator
    | invalid_option
    | limit_exceeded
    | invalid_json.
-type model_error() ::
    {model_error, #{descriptor := id(), path := path(), reason := reason()}}
    | anthropic_schema:schema_error().
-type context() :: #{
    descriptor := id(),
    path := path(),
    validation := validation(),
    active_refs := #{id() => path()},
    request_part => body | query
}.
-type projection() :: {value(), index()}.

-doc "Project JSON data through a pinned descriptor and record explicitly supplied fields.".
-spec construct(id(), term(), construct_options()) -> {ok, model()} | {error, model_error()}.
construct(Id, Input, Options) when is_map(Options) ->
    Mode = maps:get(validation, Options, tolerant),
    Context = #{descriptor => Id, path => [], validation => Mode, active_refs => #{}},
    case lists:member(Mode, [strict, tolerant]) andalso maps:keys(Options) -- [validation] =:= [] of
        true -> construct_with(Input, Context);
        false -> invalid_option(Id)
    end;
construct(Id, _, _) ->
    invalid_option(Id).

-doc false.
-spec construct_fragment(id(), term(), validation(), body | query) ->
    {ok, model()} | {error, model_error()}.
construct_fragment(Id, Input, Mode, Part) ->
    Context = #{
        descriptor => Id, path => [], validation => Mode, active_refs => #{}, request_part => Part
    },
    construct_with(Input, Context).

-doc "Run descriptor projection under the given root validation context.".
-spec construct_with(term(), context()) -> {ok, model()} | {error, model_error()}.
construct_with(Input, #{descriptor := Id} = Context) ->
    try
        _ = check_tree(Input, 128, 262144, Context),
        {Value, Presence} = project_ref(Id, Input, Context),
        {ok, #{descriptor => Id, value => Value, presence => Presence}}
    catch
        throw:{model_error, _} = Error -> {error, Error};
        throw:{schema_error, _} = Error -> {error, Error}
    end.

-doc "Return the root object's canonical fields that were actually present in the input.".
-spec fields_set(model()) -> [binary()].
fields_set(#{presence := Presence}) ->
    case Presence of
        #{[] := #{fields := Fields}} -> Fields;
        _ -> []
    end.

-doc "Return a JSON value with canonical keys and caller-selected filtering.".
-spec model_dump(model(), dump_options()) -> {ok, value()} | {error, model_error()}.
model_dump(#{descriptor := Id, value := Value, presence := Presence}, Options) when
    is_map(Options)
->
    case valid_dump(Options) of
        true -> {ok, dump(Value, [], Presence, Options)};
        false -> invalid_option(Id)
    end;
model_dump(#{descriptor := Id}, _) ->
    invalid_option(Id).

-doc "Encode the dump as UTF-8 JSON, preserving scalar and array roots.".
-spec model_dump_json(model(), dump_options()) -> {ok, binary()} | {error, model_error()}.
model_dump_json(Model, Options) ->
    encode(model_dump(Model, Options)).

-doc "Project wire aliases and exclude unset fields by default.".
-spec to_map(model(), dump_options()) -> {ok, value()} | {error, model_error()}.
to_map(Model, Options) when is_map(Options) ->
    model_dump(Model, maps:merge(#{by_alias => true, exclude_unset => true}, Options));
to_map(#{descriptor := Id}, _) ->
    invalid_option(Id).

-doc "Encode the default API-facing model projection as UTF-8 JSON.".
-spec to_json(model(), dump_options()) -> {ok, binary()} | {error, model_error()}.
to_json(Model, Options) ->
    encode(to_map(Model, Options)).

-doc "Encode a successful JSON projection or propagate its validation error.".
-spec encode({ok, value()} | {error, model_error()}) -> {ok, binary()} | {error, model_error()}.
encode({ok, Value}) -> {ok, iolist_to_binary(json:encode(Value))};
encode({error, _} = Error) -> Error.

-doc "Report invalid projection options consistently across construction and dumps.".
-spec invalid_option(id()) -> {error, model_error()}.
invalid_option(Id) ->
    {error, {model_error, #{descriptor => Id, path => [], reason => invalid_option}}}.

-doc "Bound nested depth and node count before descriptor projection.".
-spec check_tree(term(), integer(), integer(), context()) -> non_neg_integer().
check_tree(_, Depth, Left, Context) when Depth < 0; Left =< 0 ->
    reject(Context, limit_exceeded);
check_tree(Object, Depth, Left, Context) when is_map(Object) ->
    maps:fold(
        fun
            (Key, Item, Budget) when is_binary(Key) ->
                _ = primitive(Key, Context),
                check_tree(Item, Depth - 1, Budget, Context);
            (Key, Item, Budget) when is_atom(Key) ->
                check_tree(Item, Depth - 1, Budget, Context);
            (_, _, _) ->
                reject(Context, invalid_json)
        end,
        Left - 1,
        Object
    );
check_tree(List, Depth, Left, Context) when is_list(List) ->
    lists:foldl(
        fun(Item, Budget) -> check_tree(Item, Depth - 1, Budget, Context) end, Left - 1, List
    );
check_tree(Value, _, Left, Context) ->
    _ = primitive(Value, Context),
    Left - 1.

-doc "Accept only JSON primitive values and valid Unicode strings.".
-spec primitive(term(), context()) -> null | boolean() | number() | binary().
primitive(Value, _) when is_number(Value); is_boolean(Value); Value =:= null -> Value;
primitive(Value, Context) when is_binary(Value) ->
    case unicode:characters_to_binary(Value) of
        Value -> Value;
        _ -> reject(Context, invalid_json)
    end;
primitive(_, Context) ->
    reject(Context, invalid_json).

-doc "Resolve a descriptor and reject reference cycles that make no progress through the value.".
-spec project_ref(id(), term(), context()) -> projection().
project_ref(Id, Input, #{path := Path, active_refs := Refs} = Context) ->
    case anthropic_schema:resolve(Id) of
        {ok, Canonical} when is_map_key(Canonical, Refs), map_get(Canonical, Refs) =:= Path ->
            throw(
                {schema_error, #{
                    reason => invalid_schema, id => Canonical, path => lists:reverse(Path)
                }}
            );
        {ok, Canonical} ->
            case anthropic_schema:descriptor(Canonical) of
                {ok, #{direction := multipart}} ->
                    reject(Context, invalid_option);
                {ok, #{shape := Shape}} ->
                    LocalContext = maps:remove(request_part, Context),
                    project_shape(
                        request_shape(Shape, Context),
                        Input,
                        LocalContext#{active_refs := Refs#{Canonical => Path}}
                    );
                {error, Error} ->
                    throw(Error)
            end;
        {error, Error} ->
            throw(Error)
    end.

-doc "Filter only the root fields for a request fragment, keeping nested validation intact.".
-spec request_shape(anthropic_schema:shape(), context()) -> anthropic_schema:shape().
request_shape(#{kind := object, fields := Fields} = Shape, #{request_part := Part}) ->
    Located = [Field || #{location := _} = Field <- Fields],
    case Located of
        [] ->
            Shape;
        _ ->
            Shape#{
                fields := [
                    Field
                 || #{location := Location} = Field <- Located,
                    Location =:= Part orelse (Part =:= body andalso Location =:= body_value)
                ]
            }
    end;
request_shape(Shape, _) ->
    Shape.

-doc "Apply object presence, value validation or discriminated selection.".
-spec project_shape(#{kind := atom(), _ => _}, term(), context()) -> projection().
project_shape(#{kind := value, type := Type}, Value, Context) ->
    project(Type, Value, Context);
project_shape(#{kind := object, fields := Fields, extra := Extra}, Value, Context) when
    is_map(Value)
->
    project_object(Fields, Extra, Value, Context);
project_shape(#{kind := discriminated, nullable := true}, null, _) ->
    {null, #{}};
project_shape(#{kind := discriminated, key := Key, branches := Branches}, Value, Context) when
    is_map(Value)
->
    case discriminator(Key, Value, Context) of
        {ok, Tag} when is_map_key(Tag, Branches) ->
            project_ref(maps:get(Tag, Branches), Value, Context);
        {ok, _} ->
            mismatch(Value, Context, unknown_discriminator);
        error ->
            mismatch(Value, Context, missing_discriminator)
    end;
project_shape(_, Value, Context) ->
    mismatch(Value, Context, invalid_type).

-doc "Select a declared discriminator from binary or existing atom keys without creating atoms.".
-spec discriminator(binary(), map(), context()) -> {ok, term()} | error.
discriminator(Key, Value, #{path := Path} = Context) ->
    AtomValues = [
        Item
     || {Name, Item} <- maps:to_list(Value), is_atom(Name), atom_to_binary(Name) =:= Key
    ],
    case {maps:find(Key, Value), AtomValues} of
        {error, [Tag]} -> {ok, Tag};
        {Result, []} -> Result;
        {{ok, _}, [_]} -> reject(Context#{path := [Key | Path]}, alias_collision)
    end.

-doc "Build canonical fields, enforce presence rules and retain allowed extras.".
-spec project_object([field()], allow | forbid, map(), context()) -> projection().
project_object(Fields, Extra, Input, #{path := Path, validation := Mode} = Context) ->
    Known = [Key || Field <- Fields, Key <- names(Field)],
    Value = normalize_keys(Input, Known, Context),
    Extras = maps:without(Known, Value),
    case Extra =:= forbid andalso Mode =:= strict andalso map_size(Extras) > 0 of
        true ->
            reject(Context#{path := [hd(lists:sort(maps:keys(Extras))) | Path]}, unknown_field);
        false ->
            try
                lists:foldl(
                    fun(Field, Acc) -> add_field(Field, Value, Context, Acc) end,
                    {#{}, #{}, []},
                    Fields
                )
            of
                {Projected, Index, Seen} ->
                    JsonExtras = json_value(Extras, Context),
                    Entry = #{fields => lists:sort(Seen), rules => Fields, extras => JsonExtras},
                    {maps:merge(JsonExtras, Projected), Index#{Path => Entry}}
            catch
                throw:{model_error, #{reason := alias_collision}} when Mode =:= tolerant ->
                    {json_value(Value, Context), #{}}
            end
    end.

-doc "Normalize only atom keys whose names have a descriptor binding.".
-spec normalize_keys(map(), [binary()], context()) -> #{binary() => term()}.
normalize_keys(Input, Known, Context) ->
    maps:fold(
        fun(Key, Value, Acc) ->
            Name =
                case Key of
                    _ when is_binary(Key) -> Key;
                    _ when is_atom(Key) ->
                        Binary = atom_to_binary(Key),
                        case lists:member(Binary, Known) of
                            true -> Binary;
                            false -> reject(Context, unknown_field)
                        end
                end,
            case maps:is_key(Name, Acc) of
                true -> reject(Context, alias_collision);
                false -> Acc#{Name => Value}
            end
        end,
        #{},
        Input
    ).

-doc "Return distinct canonical and accepted wire aliases.".
-spec names(field()) -> [binary(), ...].
names(#{name := Name, wire_name := Wire, aliases := Aliases}) ->
    lists:usort([Name, Wire | Aliases]).

-doc "Project a field or its declared default and record its presence separately.".
-spec add_field(field(), #{binary() => term()}, context(), {map(), index(), [binary()]}) ->
    {map(), index(), [binary()]}.
add_field(
    #{name := Name, type := Type, required := Required, nullable := Nullable} = Field,
    Input,
    #{path := Path, validation := Mode} = Context,
    {Values, Index, Seen}
) ->
    FieldContext = Context#{path := [Name | Path]},
    case [maps:get(Key, Input) || Key <- names(Field), maps:is_key(Key, Input)] of
        [InputValue] ->
            {Value, Fields} =
                case InputValue of
                    null when Nullable -> {null, #{}};
                    null -> mismatch(null, FieldContext, null_not_allowed);
                    _ -> project(Type, InputValue, FieldContext)
                end,
            {Values#{Name => Value}, maps:merge(Index, Fields), [Name | Seen]};
        [] ->
            case Field of
                #{default := Default, default_source := response} ->
                    {Values#{Name => Default}, Index, Seen};
                _ when Required, Mode =:= strict -> reject(FieldContext, missing);
                _ ->
                    {Values, Index, Seen}
            end;
        _ ->
            reject(FieldContext, alias_collision)
    end.

-doc "Validate a native JSON value against a descriptor field type.".
-spec project(anthropic_schema:value_type(), term(), context()) -> projection().
project({ref, Id}, Value, Context) ->
    project_ref(Id, Value, Context);
project({dictionary, Type}, Value, Context) when is_map(Value) ->
    project_dictionary(Type, Value, Context);
project({array_length, {Min, Max, Type}}, Value, Context) when is_list(Value) ->
    Count = length(Value),
    case Count >= Min andalso (Max =:= infinity orelse Count =< Max) of
        true -> project({list, Type}, Value, Context);
        false -> mismatch(Value, Context, invalid_type)
    end;
project({list, Type}, Items, #{path := Path} = Context) when is_list(Items) ->
    {Rev, Presence, _} = lists:foldl(
        fun(Item, {Acc, Index, Offset}) ->
            {Projected, Nested} = project(Type, Item, Context#{path := [Offset | Path]}),
            {[Projected | Acc], maps:merge(Index, Nested), Offset + 1}
        end,
        {[], #{}, 0},
        Items
    ),
    {lists:reverse(Rev), Presence};
project({union, Types}, Value, Context) ->
    project_union(Types, Value, Context);
project({literal, Members}, Value, Context) ->
    case lists:member(Value, Members) of
        true -> {json_value(Value, Context), #{}};
        false -> mismatch(Value, Context, invalid_type)
    end;
project(any_json, Value, Context) ->
    {json_value(Value, Context), #{}};
project(object, Value, Context) when is_map(Value) -> {json_value(Value, Context), #{}};
project(string, Value, Context) when is_binary(Value) -> {primitive(Value, Context), #{}};
project({string_max_length, Max}, Value, Context) when is_binary(Value) ->
    project({string_length, {0, Max}}, Value, Context);
project({formatted_string, 'date-time'}, Value, #{validation := strict} = Context) when
    is_binary(Value), not is_map_key(request_part, Context)
->
    case valid_datetime(Value) of
        true -> {Value, #{}};
        false -> reject(Context, invalid_type)
    end;
project({formatted_string, _}, Value, _) when is_binary(Value) ->
    {Value, #{}};
project({string_length, {Min, Max}}, Value, Context) when is_binary(Value) ->
    case within_string_length(Value, Min, Max) of
        true -> {Value, #{}};
        false -> mismatch(Value, Context, invalid_type)
    end;
project({string_pattern, #{expression := Pattern, min := Min, max := Max}}, Value, Context) when
    is_binary(Value)
->
    case
        within_string_length(Value, Min, Max) andalso
            re:run(Value, unicode_wire_pattern(Pattern), [unicode, dollar_endonly, {capture, none}]) =:=
                match
    of
        true -> {Value, #{}};
        false -> mismatch(Value, Context, invalid_type)
    end;
project(integer, Value, _) when is_integer(Value) -> {Value, #{}};
project(non_negative_integer, Value, _) when is_integer(Value), Value >= 0 -> {Value, #{}};
project(positive_integer, Value, _) when is_integer(Value), Value > 0 -> {Value, #{}};
project({integer_range, {Min, Max}}, Value, _) when
    is_integer(Value),
    (Min =:= unbounded orelse Value >= Min),
    (Max =:= unbounded orelse Value =< Max)
->
    {Value, #{}};
project(number, Value, _) when is_number(Value) -> {Value, #{}};
project({number_range, {Min, Max}}, Value, _) when is_number(Value), Value >= Min, Value =< Max ->
    {Value, #{}};
project(boolean, Value, _) when is_boolean(Value) -> {Value, #{}};
project(_, Value, Context) ->
    mismatch(Value, Context, invalid_type).

-doc "Escape literal NUL and OpenAPI Unicode line separators for PCRE while retaining the wire pattern.".
-spec unicode_wire_pattern(binary()) -> binary().
unicode_wire_pattern(Pattern) ->
    NullEscaped = binary:replace(Pattern, <<0>>, <<"\\x{0}">>, [global]),
    LineEscaped = binary:replace(NullEscaped, <<"\\u2028">>, <<"\\x{2028}">>, [global]),
    binary:replace(LineEscaped, <<"\\u2029">>, <<"\\x{2029}">>, [global]).

-doc "Project dictionary values while retaining presence information at each dynamic key.".
-spec project_dictionary(anthropic_schema:value_type(), map(), context()) -> projection().
project_dictionary(Type, Dictionary, #{path := Path} = Context) ->
    maps:fold(
        fun
            (Key, Input, {Values, Found}) when is_binary(Key) ->
                {Value, Nested} = project(Type, Input, Context#{path := [Key | Path]}),
                {Values#{Key => Value}, maps:merge(Found, Nested)};
            (_, _, _) ->
                reject(Context, invalid_json)
        end,
        {#{}, #{}},
        Dictionary
    ).

-doc "Check Unicode scalar length limits without allocating a character list.".
-spec within_string_length(binary(), non_neg_integer(), non_neg_integer() | infinity) -> boolean().
within_string_length(<<>>, Min, _) ->
    Min =:= 0;
within_string_length(_, 0, infinity) ->
    true;
within_string_length(<<_/utf8, Rest/binary>>, Min, infinity) ->
    within_string_length(Rest, Min - 1, infinity);
within_string_length(<<_/utf8, Rest/binary>>, Min, Max) when Max > 0 ->
    within_string_length(Rest, max(0, Min - 1), Max - 1);
within_string_length(_, _, _) ->
    false.

-doc "Require one unambiguous branch, preserving JSON for unmatched or ambiguous tolerant values.".
-spec project_union([anthropic_schema:value_type()], term(), context()) -> projection().
project_union(Types, Value, Context) ->
    Matches = lists:filtermap(
        fun(Type) ->
            try project(Type, Value, Context#{validation := strict}) of
                Projection -> {true, {match, Projection}}
            catch
                throw:{model_error, _} ->
                    false;
                throw:{schema_error, #{reason := ambiguous_union}} = Error ->
                    {true, {ambiguous, Error}}
            end
        end,
        Types
    ),
    case Matches of
        [{match, Projection}] ->
            Projection;
        [] ->
            mismatch(Value, Context, invalid_type);
        _ when map_get(validation, Context) =:= tolerant ->
            {json_value(Value, Context), #{}};
        [{ambiguous, Error}] ->
            throw(Error);
        _ ->
            #{path := Path} = Context,
            throw({schema_error, #{reason => ambiguous_union, path => lists:reverse(Path)}})
    end.

-doc "Validate a native ISO date or date-time string without changing its spelling or offset.".
-spec valid_datetime(binary()) -> boolean().
valid_datetime(Value) ->
    Pattern =
        <<
            "\\A([0-9]{4})-([0-9]{2})-([0-9]{2})"
            "(?:[Tt ](?:[01][0-9]|2[0-3]):[0-5][0-9]"
            "(?::[0-5][0-9](?:[.,][0-9]+)?)?"
            "(?:[Zz]|[+-](?:[01][0-9]|2[0-3]):?[0-5][0-9])?)?\\z"
        >>,
    case re:run(Value, Pattern, [{capture, [1, 2, 3], binary}]) of
        {match, [Year, Month, Day]} ->
            calendar:valid_date(
                binary_to_integer(Year), binary_to_integer(Month), binary_to_integer(Day)
            );
        nomatch ->
            false
    end.

-doc "Retain valid JSON for tolerant mismatches or report a strict validation error.".
-spec mismatch(
    value(),
    context(),
    invalid_type | missing_discriminator | null_not_allowed | unknown_discriminator
) -> {value(), #{}}.
mismatch(Value, #{validation := tolerant} = Context, _) -> {json_value(Value, Context), #{}};
mismatch(_, Context, Reason) -> reject(Context, Reason).

-doc "Validate an unconstrained JSON branch without converting arbitrary atom keys.".
-spec json_value(term(), context()) -> value().
json_value(Value, Context) when is_map(Value) ->
    maps:fold(
        fun
            (Key, Item, Acc) when is_binary(Key) ->
                ValidKey = primitive(Key, Context),
                Acc#{ValidKey => json_value(Item, Context)};
            (_, _, _) ->
                reject(Context, invalid_json)
        end,
        #{},
        Value
    );
json_value(Value, Context) when is_list(Value) ->
    [json_value(Item, Context) || Item <- Value];
json_value(Value, Context) ->
    primitive(Value, Context).

-doc "Raise an internal tagged validation signal handled at the public boundary.".
-spec reject(context(), reason()) -> no_return().
reject(#{descriptor := Id, path := Path}, Reason) ->
    throw({model_error, #{descriptor => Id, path => lists:reverse(Path), reason => Reason}}).

-doc "Validate projection filters without silently ignoring unknown options.".
-spec valid_dump(dump_options()) -> boolean().
valid_dump(Options) ->
    lists:all(
        fun
            ({Key, Value}) when Key =:= include; Key =:= exclude -> valid_selection(Value);
            ({Key, Value}) ->
                is_boolean(Value) andalso
                    lists:member(Key, [by_alias, exclude_unset, exclude_defaults, exclude_none])
        end,
        maps:to_list(Options)
    ).

-doc "Validate nested field and zero-based index selectors.".
-spec valid_selection(term()) -> boolean().
valid_selection(Selection) when is_map(Selection) ->
    maps:fold(
        fun(Key, Value, Valid) ->
            Valid andalso valid_selector_key(Key) andalso
                (Value =:= true orelse valid_selection(Value))
        end,
        true,
        Selection
    );
valid_selection(_) ->
    false.

-doc "Accept nonempty UTF-8 field names and zero-based array offsets.".
-spec valid_selector_key(term()) -> boolean().
valid_selector_key(Key) when is_binary(Key), byte_size(Key) > 0 ->
    unicode:characters_to_binary(Key) =:= Key;
valid_selector_key(Key) ->
    is_integer(Key) andalso Key >= 0.

-doc "Apply projection rules recursively to canonical keys and array indices.".
-spec dump(value(), path(), index(), dump_options()) -> value().
dump(Value, Path, Index, Options) when is_map(Value) ->
    Entry = maps:get(Path, Index, #{rules => [], fields => [], extras => #{}}),
    maps:from_list(
        lists:filtermap(
            fun({Key, Item}) ->
                Rule = field_rule(Key, maps:get(rules, Entry)),
                case filter(Key, Options) of
                    {ok, ChildOptions} ->
                        case omit_field(Key, Item, Rule, Entry, Options) of
                            true ->
                                false;
                            false ->
                                {true, {
                                    dump_key(Key, Rule, Options),
                                    dump(Item, [Key | Path], Index, ChildOptions)
                                }}
                        end;
                    skip ->
                        false
                end
            end,
            maps:to_list(Value)
        )
    );
dump(Value, Path, Index, Options) when is_list(Value) ->
    [
        dump(Item, [Offset | Path], Index, ChildOptions)
     || {Offset, Item} <- lists:enumerate(0, Value), {ok, ChildOptions} <- [filter(Offset, Options)]
    ];
dump(Value, _, _, _) ->
    Value.

-doc "Return a field rule when the descriptor declares the given name.".
-spec field_rule(binary(), [field()]) -> field() | undefined.
field_rule(Key, Rules) ->
    case [Rule || #{name := Name} = Rule <- Rules, Key =:= Name] of
        [Rule] -> Rule;
        [] -> undefined
    end.

-doc "Apply include then exclude, passing nested selectors to the child.".
-spec filter(binary() | non_neg_integer(), dump_options()) -> skip | {ok, dump_options()}.
filter(Key, Options) ->
    Include = maps:get(Key, maps:get(include, Options, #{Key => true}), false),
    Exclude = maps:get(Key, maps:get(exclude, Options, #{}), false),
    case Include =:= false orelse Exclude =:= true of
        true ->
            skip;
        false ->
            Child = maps:without([include, exclude], Options),
            {ok, set_selector(exclude, Exclude, set_selector(include, Include, Child))}
    end.

-doc "Carry only nested selector maps into a child projection.".
-spec set_selector(include | exclude, boolean() | selection(), dump_options()) -> dump_options().
set_selector(Key, Selector, Options) when is_map(Selector) -> Options#{Key => Selector};
set_selector(_, _, Options) -> Options.

-doc "Hide local fields, then apply independent unset, default and null filters.".
-spec omit_field(binary(), value(), field() | undefined, presence(), dump_options()) -> boolean().
omit_field(_, _, #{local_only := true}, _, _) ->
    true;
omit_field(Key, Item, Rule, #{fields := Seen}, Options) ->
    (maps:get(exclude_none, Options, false) andalso Item =:= null) orelse
        (maps:get(exclude_unset, Options, false) andalso Rule =/= undefined andalso
            not lists:member(Key, Seen)) orelse
        (maps:get(exclude_defaults, Options, false) andalso
            case Rule of
                #{default := Default} -> Item =:= Default;
                _ -> false
            end).

-doc "Choose wire aliases only for declared fields and only when requested.".
-spec dump_key(binary(), field() | undefined, dump_options()) -> binary().
dump_key(_, #{wire_name := Wire}, #{by_alias := true}) -> Wire;
dump_key(Key, _, _) -> Key.
