%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_python_surface).

-moduledoc "Bounded Python lexical and declaration reader for the offline SDK inventory.".

-export([anchors/2, bindings/2, declarations/2, routes/2, wrappers/2, alias/2, check_edge/5]).

-type document() :: #{binary() => term()}.

-doc """
Read static bindings and full logical declaration headers with lexical scopes.

Values and annotations are retained as source expressions. Conditional bindings,
wildcard imports, dynamic exports and computed targets remain unresolved.
""".
-spec bindings(binary(), binary()) -> [document()].
bindings(File, Source) ->
    #{code := Code, literals := Literals} = views(File, Source),
    Lines = lists:zip(
        binary:split(Code, <<"\n">>, [global]), binary:split(Literals, <<"\n">>, [global])
    ),
    logical(Lines, #{line => 1, depth => 0, pending => [], scopes => [], rows => []}).

-spec logical([{binary(), binary()}], map()) -> [document()].
logical([], #{pending := [], rows := Rows}) ->
    lists:reverse(Rows);
logical([], #{pending := _, rows := Rows, start := Start}) ->
    lists:reverse([
        #{
            <<"kind">> => <<"diagnostic">>,
            <<"line">> => Start,
            <<"reason">> => <<"unterminated logical statement">>
        }
        | Rows
    ]);
logical([{Code, Text} | Rest], #{line := N, pending := Pending, depth := Depth} = State) ->
    case Pending =:= [] andalso string:trim(Code) =:= <<>> of
        true ->
            logical(Rest, State#{line := N + 1});
        false ->
            Start =
                case Pending of
                    [] -> N;
                    _ -> maps:get(start, State)
                end,
            Parts = [{Code, Text} | Pending],
            Balance = Depth + bracket_delta(Code),
            More =
                Balance > 0 orelse
                    binary:last(<<$\s, (string:trim(Code, trailing))/binary>>) =:= $\\,
            Next = State#{line := N + 1, start => Start},
            case More of
                true ->
                    logical(Rest, Next#{pending := Parts, depth := Balance});
                false ->
                    logical(
                        Rest,
                        statement(
                            Start,
                            lists:reverse(Parts),
                            Next#{pending := [], depth := 0}
                        )
                    )
            end
    end.

-spec bracket_delta(binary()) -> integer().
bracket_delta(Code) ->
    length(binary:matches(Code, [<<"(">>, <<"[">>, <<"{">>])) -
        length(binary:matches(Code, [<<")">>, <<"]">>, <<"}">>])).

-spec statement(pos_integer(), [{binary(), binary()}], map()) -> map().
statement(Line, [{First, _} | _] = Parts, #{scopes := Stack, rows := Rows} = State) ->
    Indent = byte_size(First) - byte_size(string:trim(First, leading)),
    Scopes = lists:dropwhile(fun({I, _}) -> I >= Indent end, Stack),
    Code = iolist_to_binary(lists:join(<<"\n">>, [C || {C, _} <- Parts])),
    Text = iolist_to_binary(lists:join(<<"\n">>, [T || {_, T} <- Parts])),
    Scope = [Name || {_, Name} <- lists:reverse(Scopes)],
    case binding(Code, Text, Scopes) of
        skip ->
            State#{scopes := Scopes};
        {Row, NewScope} ->
            Stack1 =
                case NewScope of
                    none -> Scopes;
                    Name -> [{Indent, Name} | Scopes]
                end,
            State#{
                scopes := Stack1, rows := [Row#{<<"line">> => Line, <<"scope">> => Scope} | Rows]
            }
    end.

-spec binding(binary(), binary(), list()) -> skip | {document(), none | document()}.
binding(Code, Text, Scopes) ->
    Header = string:trim(Code),
    case captures(Header, <<"^(class|async def|def)\\s+(\\w+)">>) of
        [Kind, Name] ->
            Scope = #{<<"kind">> => Kind, <<"name">> => Name},
            Row = Scope#{<<"declaration">> => string:trim(Text)},
            case Name of
                <<"__getattr__">> -> {Row#{<<"resolution">> => <<"dynamic_export">>}, Scope};
                _ -> {Row, Scope}
            end;
        [] ->
            case
                captures(
                    Header,
                    <<"^(if|elif|else|try|except|finally|for|while|with)\\b|^(match|case)(?=\\s+[^:\\s])">>
                )
            of
                Captured when Captured =/= [] ->
                    Branch = lists:last(Captured),
                    Scope = #{
                        <<"kind">> => <<"conditional">>,
                        <<"name">> => Branch,
                        <<"expression">> => string:trim(Text)
                    },
                    {Scope#{<<"resolution">> => <<"unresolved_branch">>}, Scope};
                [] ->
                    binding_statement(Header, Code, Text, Scopes)
            end
    end.

-spec binding_statement(binary(), binary(), binary(), list()) -> skip | {document(), none}.
binding_statement(Header, Code, Text, Scopes) ->
    case captures(Header, <<"(?s)^from\\s+([.\\w]+)\\s+import\\s+(.+)$">>) of
        [Module, Names] ->
            {import_binding(Module, Names), none};
        [] ->
            case captures(Header, <<"(?s)^import\\s+(.+)$">>) of
                [Names] -> {import_binding(null, Names), none};
                [] -> assignment(Header, Code, Text, Scopes)
            end
    end.

-spec import_binding(binary() | null, binary()) -> document().
import_binding(Module, Names) ->
    Clean = binary:replace(Names, [<<"(">>, <<")">>, <<"\\">>], <<>>, [global]),
    Items = [
        string:trim(N)
     || N <- binary:split(Clean, <<",">>, [global]), string:trim(N) =/= <<>>
    ],
    Entries = [
        case captures(Item, <<"^([.\\w]+)(?:\\s+as\\s+(\\w+))?$">>) of
            [Name, Alias] -> #{<<"name">> => Name, <<"alias">> => Alias};
            [Name] -> #{<<"name">> => Name, <<"alias">> => null};
            [] -> #{<<"expression">> => Item, <<"resolution">> => <<"unresolved_import">>}
        end
     || Item <- Items
    ],
    #{<<"kind">> => <<"import">>, <<"module">> => Module, <<"bindings">> => Entries}.

-spec assignment(binary(), binary(), binary(), list()) -> skip | {document(), none}.
assignment(Header, Code, Text, Scopes) ->
    case captures(Header, <<"^(?:async\\s+)?(\\w+(?:\\.\\w+)?)\\s*([:=])(?!=)">>) of
        [Name, Separator] ->
            {Left, Value} = split_value(Code, Text),
            Kind = assignment_kind(Name, Separator, Scopes),
            Row = #{<<"kind">> => Kind, <<"name">> => Name, <<"value">> => Value},
            case Separator of
                <<":">> ->
                    [_, Annotation] = binary:split(Left, <<":">>),
                    Clean = string:trim(Annotation),
                    Field = Row#{<<"annotation">> => Clean, <<"has_default">> => Value =/= null},
                    case Clean of
                        <<"TypeAlias">> -> {Field#{<<"kind">> := <<"type_alias">>}, none};
                        _ -> {Field, none}
                    end;
                _ ->
                    {export_expression(Row), none}
            end;
        [] ->
            case match(Header, <<"^__all__\\b">>) of
                true ->
                    {
                        #{
                            <<"kind">> => <<"exports">>,
                            <<"expression">> => string:trim(Text),
                            <<"resolution">> => <<"unresolved_export_mutation">>
                        },
                        none
                    };
                false ->
                    case
                        match(Header, <<"^(type\\s|import\\b|from\\b|global\\b|nonlocal\\b)">>) orelse
                            assignment_offset(Code, 0, 0) =/= none
                    of
                        true ->
                            {
                                #{
                                    <<"kind">> => <<"diagnostic">>,
                                    <<"expression">> => string:trim(Text),
                                    <<"resolution">> => <<"unsupported_binding_syntax">>
                                },
                                none
                            };
                        false ->
                            skip
                    end
            end
    end.

-spec export_expression(document()) -> document().
export_expression(#{<<"kind">> := <<"exports">>, <<"value">> := Value} = Row) ->
    Item = <<"'[^'\\r\\n]*'|\"[^\"\\r\\n]*\"">>,
    Items = <<"\\s*(?:(?:", Item/binary, ")(?:\\s*,\\s*(?:", Item/binary, "))*\\s*,?\\s*)?">>,
    case match(Value, <<"^(?:\\[", Items/binary, "\\]|\\(", Items/binary, "\\))$">>) of
        true -> Row;
        false -> Row#{<<"resolution">> => <<"unresolved_export_expression">>}
    end;
export_expression(Row) ->
    Row.

-spec assignment_kind(binary(), binary(), list()) -> binary().
assignment_kind(<<"__all__">>, _, _) -> <<"exports">>;
assignment_kind(<<"self.", _/binary>>, _, _) -> <<"instance_binding">>;
assignment_kind(_, <<":">>, [{_, #{<<"kind">> := <<"class">>}} | _]) -> <<"class_field">>;
assignment_kind(_, <<":">>, _) -> <<"annotation">>;
assignment_kind(_, _, _) -> <<"assignment">>.

-spec split_value(binary(), binary()) -> {binary(), binary() | null}.
split_value(Code, Text) ->
    case assignment_offset(Code, 0, 0) of
        none ->
            {string:trim(Text), null};
        At ->
            <<Left:At/binary, $=, Right/binary>> = Text,
            {string:trim(Left), string:trim(Right)}
    end.

-spec assignment_offset(binary(), integer(), non_neg_integer()) -> non_neg_integer() | none.
assignment_offset(<<>>, _, _) ->
    none;
assignment_offset(<<$=, _/binary>>, 0, At) ->
    At;
assignment_offset(<<C, Rest/binary>>, Depth, At) when C =:= $(; C =:= $[; C =:= ${ ->
    assignment_offset(Rest, Depth + 1, At + 1);
assignment_offset(<<C, Rest/binary>>, Depth, At) when C =:= $); C =:= $]; C =:= $} ->
    assignment_offset(Rest, Depth - 1, At + 1);
assignment_offset(<<_, Rest/binary>>, Depth, At) ->
    assignment_offset(Rest, Depth, At + 1).

-doc """
Catalog declaration, export and alias anchors across the pinned package.

This pass records syntax and indentation. Resolving lexical scope, inheritance
and imported names requires the separate semantic surface check.
""".
-spec anchors(binary(), binary()) -> [document()].
anchors(File, Source) ->
    #{code := Code, literals := Literals} = views(File, Source),
    Pattern =
        <<"^([ ]*)(?:(class|async def|def)[ ]+(\\w+)|(__all__)[ ]*=|(\\w+)[ ]*:[ ]*TypeAlias\\b)">>,
    {ok, Regex} = re:compile(Pattern),
    CodeLines = binary:split(Code, <<"\n">>, [global]),
    TextLines = binary:split(Literals, <<"\n">>, [global]),
    {_, Rows} = lists:foldl(
        fun({Line, Text}, {Number, Acc}) ->
            case re:run(Line, Regex, [{capture, [1, 2, 3, 4, 5], binary}]) of
                {match, [Indent, Kind, Name, Export, Alias]} ->
                    Entry = anchor(#{kind => Kind, name => Name, export => Export, alias => Alias}),
                    {Number + 1, [
                        Entry#{
                            <<"line">> => Number,
                            <<"indent">> => byte_size(Indent),
                            <<"text">> => string:trim(Text)
                        }
                        | Acc
                    ]};
                nomatch ->
                    {Number + 1, Acc}
            end
        end,
        {1, []},
        lists:zip(CodeLines, TextLines)
    ),
    lists:reverse(Rows).

-spec anchor(map()) -> document().
anchor(#{export := <<"__all__">> = Name}) ->
    #{<<"kind">> => <<"exports">>, <<"name">> => Name};
anchor(#{alias := Name}) when Name =/= <<>> ->
    #{<<"kind">> => <<"type_alias">>, <<"name">> => Name};
anchor(#{kind := Kind, name := Name}) ->
    #{<<"kind">> => Kind, <<"name">> => Name}.

-doc "Read class and method anchors, overload markers, and literal signature text.".
-spec declarations(binary(), binary()) -> [document()].
declarations(File, Source) ->
    #{code := Code, literals := Literals} = views(File, Source),
    Lines = lists:zip(
        binary:split(Code, <<"\n">>, [global]), binary:split(Literals, <<"\n">>, [global])
    ),
    declarations(File, Lines, #{line => 1, class => <<>>, overload => false}, []).

-spec declarations(binary(), [{binary(), binary()}], map(), [document()]) -> [document()].
declarations(_, [], _, Acc) ->
    lists:reverse(Acc);
declarations(
    File,
    [{Line, _} = Current | Rest],
    #{line := N, class := Class, overload := Overload} = State,
    Acc
) ->
    Next = State#{line := N + 1},
    case captures(Line, <<"^class ([A-Za-z_]\\w*)\\b">>) of
        [Name] ->
            declarations(File, Rest, Next#{class := Name, overload := false}, Acc);
        [] ->
            case captures(Line, <<"^    (async )?def ([A-Za-z_]\\w*)\\s*\\(">>) of
                [Async, Name] when Class =/= <<>> ->
                    {Signature, Count, Tail} = signature(File, N, [Current | Rest], []),
                    Entry = #{
                        <<"file">> => File,
                        <<"line">> => N,
                        <<"class">> => Class,
                        <<"name">> => Name,
                        <<"async_def">> => Async =/= <<>>,
                        <<"overload">> => Overload,
                        <<"signature">> => Signature
                    },
                    declarations(
                        File, Tail, #{line => N + Count, class => Class, overload => false}, [
                            Entry | Acc
                        ]
                    );
                _ ->
                    case Class =/= <<>> andalso match(Line, <<"^    (async )?def\\b">>) of
                        true ->
                            diagnostic(File, N, "unsupported method declaration");
                        false ->
                            IsOverload = string:trim(Line, trailing) =:= <<"    @overload">>,
                            Scope =
                                case match(Line, <<"^\\S">>) of
                                    true -> Next#{class := <<>>, overload := false};
                                    false -> Next#{overload := IsOverload orelse Overload}
                                end,
                            declarations(
                                File, Rest, Scope, Acc
                            )
                    end
            end
    end.

-spec signature(binary(), pos_integer(), [{binary(), binary()}], [binary()]) ->
    {binary(), pos_integer(), [binary()]}.
signature(File, N, [], _) ->
    diagnostic(File, N, "unterminated method signature");
signature(File, N, [{Line, Literal} | Rest], Acc) ->
    Lines = [string:trim(Literal) | Acc],
    case match(Line, <<"\\)\\s*(?:->\\s*[^:]+)?\\s*:\\s*$">>) of
        true ->
            Text = iolist_to_binary(lists:join(<<" ">>, lists:reverse(Lines))),
            {Text, length(Lines), Rest};
        false ->
            case Acc =:= [] orelse match(Line, <<"^(?:        |    \\)|\\s*$)">>) of
                true -> signature(File, N, Rest, Lines);
                false -> diagnostic(File, N, "unsupported multiline signature")
            end
    end.

-doc "Extract literal/template transport destinations and known delegations.".
-spec routes(binary(), binary()) -> [document()].
routes(File, Body) ->
    #{code := Code, literals := Literals} = views(File, Body),
    Pattern =
        <<"(?<![\\w.])(?:partial\\(\\s*)?self\\.(_get_api_list|_get|_post|_delete|_put|_patch|create|retrieve)(?:\\(|,)">>,
    case re:run(Code, Pattern, [global, {capture, [0, 1], index}]) of
        nomatch ->
            [];
        {match, Matches} ->
            [
                begin
                    Call = binary:part(Body, NameAt, NameLen),
                    Tail = string:trim(
                        binary:part(Literals, At + Len, byte_size(Literals) - At - Len), leading
                    ),
                    #{<<"call">> => Call, <<"destination">> => destination(File, Call, Tail)}
                end
             || [{At, Len}, {NameAt, NameLen}] <- Matches
            ]
    end.

-spec destination(binary(), binary(), binary()) -> binary().
destination(_, <<"create">>, _) ->
    <<"delegation">>;
destination(_, <<"retrieve">>, _) ->
    <<"delegation">>;
destination(File, _, Tail) ->
    Pattern = <<"^(?:path_template\\(\\s*)?(?:[fF])?[\"'](/[^\"']+)[\"']">>,
    case captures(Tail, Pattern) of
        [Route] ->
            Route;
        [] ->
            case match(Tail, <<"^path_template\\(\\s*batch\\.results_url\\s*,">>) of
                true -> <<"batch.results_url">>;
                false -> diagnostic(File, 1, "unsupported request route expression")
            end
    end.

-doc "Resolve known wrapper assignments; a mismatched target is a diagnostic.".
-spec wrappers(binary(), binary()) -> [document()].
wrappers(File, Source) ->
    #{code := Code} = views(File, Source),
    Lines = binary:split(Code, <<"\n">>, [global]),
    wrappers(File, Lines, #{line => 1, class => <<>>, method => <<>>}, []).

-spec wrappers(binary(), [binary()], map(), [document()]) -> [document()].
wrappers(_, [], _, Acc) ->
    lists:reverse(Acc);
wrappers(File, [Line | Rest], #{line := N, class := Class} = State, Acc) ->
    Method =
        case captures(Line, <<"^    (?:async )?def (\\w+)">>) of
            [Found] -> Found;
            [] -> maps:get(method, State)
        end,
    Next = State#{line := N + 1, method := Method},
    case captures(Line, <<"^class (\\w+)">>) of
        [Name] ->
            wrappers(File, Rest, Next#{class := Name, method := <<>>}, Acc);
        [] ->
            Head = iolist_to_binary(lists:join(<<"\n">>, lists:sublist([Line | Rest], 3))),
            Pattern =
                <<"^        self\\.(\\w+)\\s*=\\s*(async_)?to_(raw|streamed)_response_wrapper\\(\\s*(messages|batches)\\.(\\w+)\\s*,?\\s*\\)">>,
            case {wrapper_class(Class), captures(Head, Pattern)} of
                {{Async, Receiver, Mode}, [Name, Async, Mode, Receiver, Name]} when
                    Method =:= <<"__init__">>
                ->
                    E = #{
                        <<"file">> => File,
                        <<"line">> => N,
                        <<"class">> => Class,
                        <<"name">> => Name,
                        <<"mode">> => Mode
                    },
                    wrappers(File, Rest, Next, [E | Acc]);
                {_, [_ | _]} ->
                    diagnostic(File, N, "wrapper target, mode or flavor mismatch");
                {Context, []} ->
                    case
                        Context =/= undefined andalso
                            match(Line, <<"^        self\\.([A-Za-z]\\w*)\\s*=">>)
                    of
                        true -> diagnostic(File, N, "unsupported wrapper assignment");
                        false -> wrappers(File, Rest, Next, Acc)
                    end
            end
    end.

-spec wrapper_class(binary()) -> undefined | {binary(), binary(), binary()}.
wrapper_class(Class) ->
    case captures(Class, <<"^(Async)?(Messages|Batches)With(Raw|Streaming)Response$">>) of
        [Flavor, Resource, Mode] ->
            Async =
                case Flavor of
                    <<"Async">> -> <<"async_">>;
                    _ -> <<>>
                end,
            Projection =
                case Mode of
                    <<"Raw">> -> <<"raw">>;
                    _ -> <<"streamed">>
                end,
            {Async, string:lowercase(Resource), Projection};
        [] ->
            undefined
    end.

-spec check_edge(binary(), map(), binary(), binary(), map()) -> ok.
check_edge(File, Sources, Class, Method, Edge) ->
    Source = maps:get(File, Sources),
    Entries = [
        L
     || #{<<"class">> := C, <<"name">> := M, <<"line">> := L} <- declarations(File, Source),
        C =:= Class,
        M =:= Method
    ],
    case Entries of
        [Line] ->
            #{code := Code} = views(File, Source),
            Lines = binary:split(Code, <<"\n">>, [global]),
            {Before, FromMethod} = lists:split(Line - 1, Lines),
            Decorators = lists:takewhile(
                fun(L) ->
                    match(L, <<"^    @">>)
                end,
                lists:reverse(Before)
            ),
            {_, _, Body} = signature(File, Line, [{L, L} || L <- FromMethod], []),
            Block = lists:takewhile(
                fun({L, _}) ->
                    match(L, <<"^(?:        |\\s*$)">>)
                end,
                Body
            ),
            case edge_matches(Edge, Decorators, [L || {L, _} <- Block]) of
                true ->
                    ok;
                false ->
                    diagnostic(File, Line, [
                        "wrong provider factory target or property: ", Class, ".", Method
                    ])
            end;
        _ ->
            diagnostic(File, 1, ["missing or ambiguous provider factory: ", Class, ".", Method])
    end.

-spec edge_matches(map(), [binary()], [binary()]) -> boolean().
edge_matches(#{kind := property, value := Value}, Decorators, Block) ->
    lists:any(
        fun(L) ->
            string:trim(L) =:= <<"@cached_property">>
        end,
        Decorators
    ) andalso
        [string:trim(R) || L <- Block, R <- captures(L, <<"^ +return(?:\\s+(.*)|\\s*$)">>)] =:=
            [Value];
edge_matches(#{kind := assignment, key := Key, value := Value}, _, Block) ->
    [
        string:trim(R)
     || L <- Block,
        [K, R] <- [captures(L, <<"^ +([\\w.]+)\\s*=\\s*(.*)$">>)],
        K =:= Key
    ] =:= [Value].

-doc "Read the supported assigned Messages union and its real source anchor.".
-spec alias(binary(), binary()) -> document().
alias(File, Source) ->
    #{code := Code} = views(File, Source),
    Pattern =
        <<"(?m)^MessageCreateParams\\s*=\\s*(Union\\[MessageCreateParamsNonStreaming,\\s*MessageCreateParamsStreaming\\])">>,
    case re:run(Code, Pattern, [{capture, [0, 1], index}]) of
        {match, [{Offset, _}, {At, Len}]} ->
            Line = 1 + length(binary:matches(binary:part(Source, 0, Offset), <<"\n">>)),
            #{<<"file">> => File, <<"line">> => Line, <<"target">> => binary:part(Source, At, Len)};
        nomatch ->
            diagnostic(File, 1, "missing or unsupported MessageCreateParams union")
    end.

-spec views(binary(), binary()) -> #{code := binary(), literals := binary()}.
views(File, Source) ->
    scan(Source, #{file => File, line => 1, code => [], literals => []}).

-spec scan(binary(), map()) -> #{code := binary(), literals := binary()}.
scan(<<>>, #{code := C, literals := L}) ->
    #{code => iolist_to_binary(lists:reverse(C)), literals => iolist_to_binary(lists:reverse(L))};
scan(<<$#, Rest/binary>>, State) ->
    case binary:match(Rest, <<"\n">>) of
        {At, 1} ->
            <<Comment:At/binary, Tail/binary>> = Rest,
            scan(Tail, emit(<<$#, Comment/binary>>, comment, State));
        nomatch ->
            scan(<<>>, emit(<<$#, Rest/binary>>, comment, State))
    end;
scan(<<Q, Q, Q, Rest/binary>>, State) when Q =:= $'; Q =:= $" ->
    Delimiter = <<Q, Q, Q>>,
    quoted(Rest, Delimiter, emit(Delimiter, literal, State));
scan(<<Q, Rest/binary>>, State) when Q =:= $'; Q =:= $" ->
    Delimiter = <<Q>>,
    quoted(Rest, Delimiter, emit(Delimiter, literal, State));
scan(<<Byte, Rest/binary>>, State) ->
    scan(Rest, emit(<<Byte>>, code, State)).

-spec quoted(binary(), binary(), map()) -> #{code := binary(), literals := binary()}.
quoted(<<>>, _, #{file := File, line := Line}) ->
    throw({diagnostic, io_lib:format("~ts:~B: unterminated Python string", [File, Line])});
quoted(<<$\\, $\r, $\n, Rest/binary>>, Delimiter, State) ->
    quoted(Rest, Delimiter, emit(<<$\\, $\r, $\n>>, literal, State));
quoted(<<$\\, Byte, Rest/binary>>, Delimiter, State) ->
    quoted(Rest, Delimiter, emit(<<$\\, Byte>>, literal, State));
quoted(<<$\n, _/binary>>, <<_>>, #{file := File, line := Line}) ->
    throw({diagnostic, io_lib:format("~ts:~B: newline in Python string", [File, Line])});
quoted(Bytes, Delimiter, State) ->
    Size = byte_size(Delimiter),
    case Bytes of
        <<Delimiter:Size/binary, Rest/binary>> ->
            scan(Rest, emit(Delimiter, literal, State));
        <<Byte, Rest/binary>> ->
            quoted(Rest, Delimiter, emit(<<Byte>>, literal, State))
    end.

-spec emit(binary(), code | literal | comment, map()) -> map().
emit(Bytes, Kind, #{line := Line, code := C, literals := L} = State) ->
    Mask =
        case Kind of
            code -> Bytes;
            _ -> mask(Bytes)
        end,
    Visible =
        case Kind of
            comment -> Mask;
            _ -> Bytes
        end,
    State#{
        line := Line + length(binary:matches(Bytes, <<"\n">>)),
        code := [Mask | C],
        literals := [Visible | L]
    }.

-spec mask(binary()) -> binary().
mask(Bytes) ->
    <<
        <<
            (case Byte of
                $\n -> $\n;
                _ -> $\s
            end)
        >>
     || <<Byte>> <= Bytes
    >>.

-spec captures(binary(), binary()) -> [binary()].
captures(Value, Pattern) ->
    case re:run(Value, Pattern, [{capture, all_but_first, binary}]) of
        {match, Captures} -> Captures;
        nomatch -> []
    end.

-spec match(binary(), binary()) -> boolean().
match(Value, Pattern) ->
    re:run(Value, Pattern, [{capture, none}]) =:= match.

-spec diagnostic(binary(), pos_integer(), iodata()) -> no_return().
diagnostic(File, Line, Message) ->
    throw({diagnostic, io_lib:format("~ts:~B: ~ts", [File, Line, Message])}).
