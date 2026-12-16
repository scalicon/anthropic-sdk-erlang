%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_inventory).

-moduledoc "Offline SDK catalog, OpenAPI comparison and deterministic artifact output.".

-export([
    main/1,
    catalog/1,
    outputs/1,
    provider/2,
    selected_wrappers/3,
    refs/2,
    launch/3,
    read_json/1,
    write_outputs/2,
    check_output/1,
    encode/1,
    hash/1
]).

-type document() :: #{binary() => term()}.

-doc "Generate a source catalog from a local pinned snapshot.".
-spec main([string()]) -> ok.
main(["--reference", Root, "--output", Out]) ->
    write_outputs(Out, outputs(catalog(Root)));
main(_) ->
    throw({diagnostic, "Usage: generate_api_inventory.escript --reference ROOT --output NEW_DIR"}).

-doc "Render inventory JSON and its readable method table.".
-spec outputs(document()) -> [{string(), iodata()}].
outputs(Catalog) ->
    [{"inventory.json", encode(Catalog)}, {"inventory.md", inventory_markdown(Catalog)}].

-doc "Read the inventory and compare a Go snapshot when supplied alongside the reference.".
-spec catalog(file:filename()) -> document().
catalog(Reference) ->
    Go = filename:join(Reference, "go-mock-spec.json.gz"),
    case filelib:is_regular(Go) of
        true -> catalog(Reference, Go);
        false -> catalog(Reference, undefined)
    end.

-doc "Verify selected source bytes and return an inventory and independent spec comparison.".
-spec catalog(file:filename(), file:filename() | undefined) -> document().
catalog(Reference, GoGzip) ->
    Manifest = read_json(filename:join(Reference, "manifest.json")),
    Files = maps:get(<<"files_sha256">>, Manifest),
    Pin = maps:get(<<"commit">>, Manifest),
    true = match(Pin, <<"^[0-9a-f]{40}$">>),
    PackageFiles = lists:sort([
        File
     || <<"src/anthropic/", _/binary>> = File <- maps:keys(Files),
        filename:extension(File) =:= <<".py">>
    ]),
    PackageFiles = lists:sort([
        list_to_binary(File)
     || File <- filelib:wildcard("src/anthropic/**/*.py", filename:join(Reference, "source"))
    ]),
    ResourceFiles = [
        <<"src/anthropic/resources/messages/messages.py">>,
        <<"src/anthropic/resources/messages/batches.py">>
    ],
    Aliases = [
        <<"src/anthropic/types/message_create_params.py">>,
        <<"src/anthropic/types/beta/message_create_params.py">>
    ],
    ProviderFiles = [
        <<"src/anthropic/lib/", Provider/binary, "/", File/binary>>
     || Provider <- [<<"bedrock">>, <<"vertex">>],
        File <- [<<"_client.py">>, <<"_beta.py">>, <<"_beta_messages.py">>]
    ],
    SpecFile = <<"scripts/mock-spec.json.gz">>,
    Source = maps:from_list([
        {File, verified_source(Reference, File, Files)}
     || File <- ResourceFiles ++ Aliases ++ ProviderFiles ++ [SpecFile]
    ]),
    Gzip = maps:get(SpecFile, Source),
    Json = zlib:gunzip(Gzip),
    Spec = json:decode(Json),
    Resources = lists:append([resource(File, maps:get(File, Source)) || File <- ResourceFiles]),
    Providers = lists:append([provider(P, Source) || P <- [<<"bedrock">>, <<"vertex">>]]),
    #{
        <<"version">> => 1,
        <<"pin">> => Pin,
        <<"scope">> => <<"stable Messages and Batches; selected provider wrappers and aliases">>,
        <<"content_hashes">> => maps:with(PackageFiles ++ [SpecFile], Files),
        <<"package_surface">> => package_surface(Reference, PackageFiles, Files),
        <<"pin_authentication">> =>
            <<"not independently checked; content checked against local manifest">>,
        <<"resources">> => Resources,
        <<"providers">> => Providers,
        <<"stable_wrappers">> => lists:append([
            selected_wrappers(File, maps:get(File, Source), stable)
         || File <- ResourceFiles
        ]),
        <<"aliases">> => [
            anthropic_python_surface:alias(File, maps:get(File, Source))
         || File <- Aliases
        ],
        <<"schema_roots">> => schema_roots(Spec),
        <<"spec_comparison">> => spec_comparison(Gzip, Json, Spec, GoGzip)
    }.

-spec package_surface(file:filename(), [binary()], document()) -> document().
package_surface(Reference, PackageFiles, Hashes) ->
    maps:from_list([
        begin
            Bytes = verified_source(Reference, File, Hashes),
            Surface =
                try anthropic_python_surface:anchors(File, Bytes) of
                    Rows ->
                        #{
                            <<"anchors">> => Rows,
                            <<"bindings">> => anthropic_python_surface:bindings(File, Bytes)
                        }
                catch
                    throw:{diagnostic, Detail} -> #{<<"diagnostic">> => iolist_to_binary(Detail)}
                end,
            {File, Surface}
        end
     || File <- PackageFiles
    ]).

-spec spec_comparison(binary(), binary(), document(), file:filename() | undefined) -> document().
spec_comparison(_, Json, _, undefined) ->
    #{
        <<"status">> => <<"NOT RUN: companion Go snapshot not supplied">>,
        <<"python_json_sha256">> => hash(Json)
    };
spec_comparison(Gzip, Json, Spec, GoGzip) ->
    {ok, GoBytes} = file:read_file(GoGzip),
    GoJson = zlib:gunzip(GoBytes),
    GoSpec = json:decode(GoJson),
    #{
        <<"gzip_equal">> => Gzip =:= GoBytes,
        <<"json_bytes_equal">> => Json =:= GoJson,
        <<"json_structure_equal">> => Spec =:= GoSpec,
        <<"changed_top_level_sections">> => [
            Key
         || Key <- lists:usort(maps:keys(Spec) ++ maps:keys(GoSpec)),
            maps:get(Key, Spec, undefined) =/= maps:get(Key, GoSpec, undefined)
        ],
        <<"python_json_sha256">> => hash(Json),
        <<"go_json_sha256">> => hash(GoJson)
    }.
-spec verified_source(file:filename(), binary(), document()) -> binary().
verified_source(Root, File, Hashes) ->
    {ok, Bytes} = file:read_file(filename:join([Root, "source", binary_to_list(File)])),
    case hash(Bytes) =:= maps:get(File, Hashes) of
        true -> Bytes;
        false -> diagnostic(File, 1, "content hash differs from reference manifest")
    end.

-spec resource(binary(), binary()) -> [document()].
resource(File, Source) ->
    {Class, Names} =
        case filename:basename(File) of
            <<"messages.py">> ->
                {<<"Messages">>, [<<"create">>, <<"count_tokens">>, <<"parse">>, <<"stream">>]};
            <<"batches.py">> ->
                {<<"Batches">>, [
                    <<"create">>,
                    <<"retrieve">>,
                    <<"list">>,
                    <<"delete">>,
                    <<"cancel">>,
                    <<"results">>
                ]}
        end,
    Entries = anthropic_python_surface:declarations(File, Source),
    lists:append([
        operation(Entries, Source, File, Concrete, Flavor, Name)
     || {Concrete, Flavor} <- [{Class, <<"sync">>}, {<<"Async", Class/binary>>, <<"async">>}],
        Name <- Names
    ]).

-spec operation([document()], binary(), binary(), binary(), binary(), binary()) -> [document()].
operation(Entries, Source, File, Class, Flavor, Name) ->
    Selected = [E || #{<<"class">> := C, <<"name">> := N} = E <- Entries, C =:= Class, N =:= Name],
    case Selected of
        [] ->
            diagnostic(File, 1, ["missing method ", Class, ".", Name]);
        _ ->
            Lines = binary:split(Source, <<"\n">>, [global]),
            [
                begin
                    Start = maps:get(<<"line">>, E),
                    Later = [L || #{<<"line">> := L} <- Entries, L > Start],
                    Stop = lists:min([length(Lines) + 1 | Later]),
                    Body = iolist_to_binary(
                        lists:join(<<"\n">>, lists:sublist(Lines, Start, Stop - Start))
                    ),
                    Sites = anthropic_python_surface:routes(File, Body),
                    case Sites =:= [] andalso not maps:get(<<"overload">>, E) of
                        true -> diagnostic(File, Start, "missing transport or delegation call");
                        false -> E#{<<"flavor">> => Flavor, <<"calls">> => Sites}
                    end
                end
             || E <- Selected
            ]
    end.

-doc "Check the exact selected wrapper member sets for every flavor and projection.".
-spec selected_wrappers(binary(), binary(), stable | binary()) -> [document()].
selected_wrappers(File, Source, Surface) ->
    Rows = anthropic_python_surface:wrappers(File, Source),
    {Resource, Raw, Streamed} =
        case {Surface, filename:basename(File)} of
            {stable, <<"batches.py">>} ->
                Batch = [
                    <<"cancel">>,
                    <<"create">>,
                    <<"delete">>,
                    <<"list">>,
                    <<"retrieve">>,
                    <<"results">>
                ],
                {<<"Batches">>, Batch, Batch};
            {stable, <<"messages.py">>} ->
                {<<"Messages">>, [<<"create">>, <<"count_tokens">>], [
                    <<"create">>, <<"count_tokens">>
                ]};
            {<<"bedrock">>, _} ->
                {<<"Messages">>, [<<"create">>, <<"parse">>], [<<"create">>]};
            {<<"vertex">>, _} ->
                {<<"Messages">>, [<<"create">>, <<"parse">>, <<"count_tokens">>], [
                    <<"create">>, <<"count_tokens">>
                ]}
        end,
    Expected = lists:sort([
        {<<Flavor/binary, Resource/binary, Suffix/binary>>, Name}
     || Flavor <- [<<>>, <<"Async">>],
        {Suffix, Names} <- [{<<"WithRawResponse">>, Raw}, {<<"WithStreamingResponse">>, Streamed}],
        Name <- Names
    ]),
    Actual = lists:sort([{maps:get(<<"class">>, R), maps:get(<<"name">>, R)} || R <- Rows]),
    case Actual =:= Expected of
        true ->
            Rows;
        false ->
            diagnostic(
                File,
                1,
                io_lib:format(
                    "selected wrapper bindings differ; missing ~p, unexpected ~p",
                    [Expected -- Actual, Actual -- Expected]
                )
            )
    end.

-doc "Verify both provider wrapper access chains and their concrete constructor targets.".
-spec provider(binary(), #{binary() => binary()}) -> [document()].
provider(Provider, Source) ->
    Prefix = <<"src/anthropic/lib/", Provider/binary, "/">>,
    File = <<Prefix/binary, "_beta_messages.py">>,
    Beta = <<Prefix/binary, "_beta.py">>,
    Client = <<Prefix/binary, "_client.py">>,
    ProviderName =
        case Provider of
            <<"bedrock">> -> <<"Bedrock">>;
            <<"vertex">> -> <<"Vertex">>
        end,
    Rows = selected_wrappers(File, maps:get(File, Source), Provider),
    lists:foreach(
        fun(Flavor) ->
            Base = <<Flavor/binary, "Beta">>,
            Message = <<Flavor/binary, "Messages">>,
            ClientClass = <<Flavor/binary, "Anthropic", ProviderName/binary>>,
            anthropic_python_surface:check_edge(
                Client,
                Source,
                ClientClass,
                <<"__init__">>,
                #{kind => assignment, key => <<"self.beta">>, value => <<Base/binary, "(self)">>}
            ),
            anthropic_python_surface:check_edge(
                Beta,
                Source,
                Base,
                <<"messages">>,
                #{kind => property, value => <<Message/binary, "(self._client)">>}
            ),
            lists:foreach(
                fun({Suffix, Property}) ->
                    WrappedBeta = <<Base/binary, Suffix/binary>>,
                    WrappedMessage = <<Message/binary, Suffix/binary>>,
                    anthropic_python_surface:check_edge(
                        File,
                        Source,
                        Message,
                        Property,
                        #{kind => property, value => <<WrappedMessage/binary, "(self)">>}
                    ),
                    anthropic_python_surface:check_edge(
                        Beta,
                        Source,
                        Base,
                        Property,
                        #{kind => property, value => <<WrappedBeta/binary, "(self)">>}
                    ),
                    anthropic_python_surface:check_edge(
                        Beta,
                        Source,
                        WrappedBeta,
                        <<"__init__">>,
                        #{kind => assignment, key => <<"self._beta">>, value => <<"beta">>}
                    ),
                    anthropic_python_surface:check_edge(
                        Beta,
                        Source,
                        WrappedBeta,
                        <<"messages">>,
                        #{
                            kind => property,
                            value => <<WrappedMessage/binary, "(self._beta.messages)">>
                        }
                    )
                end,
                modes()
            )
        end,
        [<<>>, <<"Async">>]
    ),
    [provider_binding(Provider, E) || E <- Rows].

-spec modes() -> [{binary(), binary()}].
modes() ->
    [
        {<<"WithRawResponse">>, <<"with_raw_response">>},
        {<<"WithStreamingResponse">>, <<"with_streaming_response">>}
    ].

-spec provider_binding(binary(), document()) -> document().
provider_binding(Provider, #{<<"name">> := Name, <<"mode">> := Mode} = E) ->
    Property =
        case Mode of
            <<"raw">> -> <<"with_raw_response">>;
            <<"streamed">> -> <<"with_streaming_response">>
        end,
    E#{
        <<"provider">> => Provider,
        <<"paths">> => [
            <<"client.beta.messages.", Property/binary, ".", Name/binary>>,
            <<"client.beta.", Property/binary, ".messages.", Name/binary>>
        ]
    }.

-spec schema_roots(document()) -> document().
schema_roots(#{<<"paths">> := Paths} = Spec) ->
    maps:from_list([
        {maps:get(<<"operationId">>, Operation), schema_root(Spec, Operation)}
     || {Path, Item} <- maps:to_list(Paths),
        match(Path, <<"^/v1/messages(?:/[^?]*)?$">>),
        {Verb, Operation} <- maps:to_list(Item),
        lists:member(Verb, [<<"get">>, <<"post">>, <<"delete">>])
    ]).

-spec schema_root(document(), document()) -> document().
schema_root(Spec, Operation) ->
    Roots = refs(Spec, Operation),
    Definitions = [{Ref, pointer(Spec, Ref)} || Ref <- Roots],
    Semantic = {Operation, Definitions},
    #{
        <<"refs">> => Roots,
        <<"contract_sha256">> => hash(term_to_binary(Semantic, [deterministic]))
    }.

-doc "Resolve the transitive local OpenAPI ref closure, including recursive models.".
-spec refs(document(), term()) -> [binary()].
refs(Spec, Node) ->
    lists:sort(maps:keys(resolve(Spec, collect(Node), #{}))).

-spec collect(term()) -> [binary()].
collect(Map) when is_map(Map) ->
    lists:append([
        case Key of
            <<"$ref">> -> [V];
            _ -> collect(V)
        end
     || {Key, V} <- maps:to_list(Map)
    ]);
collect(List) when is_list(List) ->
    lists:append([collect(V) || V <- List]);
collect(_) ->
    [].

-spec resolve(document(), [binary()], map()) -> map().
resolve(_, [], Seen) ->
    Seen;
resolve(Spec, [Ref | Rest], Seen) when is_map_key(Ref, Seen) ->
    resolve(Spec, Rest, Seen);
resolve(Spec, [<<"#/", _/binary>> = Ref | Rest], Seen) ->
    try
        Node = pointer(Spec, Ref),
        resolve(Spec, collect(Node) ++ Rest, Seen#{Ref => true})
    catch
        error:{badkey, _} -> diagnostic(<<"OpenAPI">>, 1, ["unresolved reference ", Ref])
    end;
resolve(_, _, _) ->
    diagnostic(<<"OpenAPI">>, 1, "unsupported external reference").

-spec pointer(document(), binary()) -> term().
pointer(Spec, <<"#/", Path/binary>>) ->
    lists:foldl(
        fun(Key, Acc) ->
            Decoded = binary:replace(
                binary:replace(Key, <<"~1">>, <<"/">>, [global]), <<"~0">>, <<"~">>, [global]
            ),
            maps:get(Decoded, Acc)
        end,
        Spec,
        binary:split(Path, <<"/">>, [global])
    ).

-spec inventory_markdown(map()) -> iodata().
inventory_markdown(#{<<"pin">> := Pin, <<"resources">> := Rows}) ->
    [
        "# Anthropic API inventory\n\nPinned source: `",
        Pin,
        "`\n\n",
        "| Class | Method | Flavor | Source |\n|---|---|---|---|\n",
        [
            io_lib:format("| ~ts | ~ts | ~ts | ~ts:~B |~n", [Class, Name, Flavor, File, Line])
         || #{
                <<"class">> := Class,
                <<"name">> := Name,
                <<"flavor">> := Flavor,
                <<"file">> := File,
                <<"line">> := Line
            } <- Rows
        ]
    ].

-doc "Compile the entry point's selected modules in memory and report safe diagnostics.".
-spec launch(file:filename(), [file:filename()], fun(() -> ok | different)) -> ok.
launch(Dir, Files, Run) ->
    try
        lists:foreach(
            fun(Relative) ->
                File = filename:join(Dir, Relative),
                case compile:file(File, [binary, return_errors, return_warnings]) of
                    {ok, Module, Beam, []} ->
                        {module, Module} = code:load_binary(Module, File, Beam);
                    _ ->
                        throw({diagnostic, ["Compilation failed or emitted warnings: ", Relative]})
                end
            end,
            Files
        ),
        case Run() of
            ok -> ok;
            different -> halt(1)
        end
    catch
        throw:{diagnostic, Message} ->
            io:format(standard_error, "~ts~n", [Message]),
            halt(2);
        _:_ ->
            io:put_chars(
                standard_error, "Tool failed: invalid input or unavailable local resource\n"
            ),
            halt(2)
    end.

-doc "Read a JSON document from a local file.".
-spec read_json(file:filename()) -> term().
read_json(File) ->
    {ok, Bytes} = file:read_file(File),
    json:decode(Bytes).

-spec write_outputs(file:filename(), [{string(), iodata()}]) -> ok.
write_outputs(Directory, Files) ->
    check_output(Directory),
    case file:make_dir(Directory) of
        ok ->
            lists:foreach(
                fun({Name, Content}) ->
                    ok = file:write_file(filename:join(Directory, Name), [Content, "\n"], [
                        exclusive
                    ])
                end,
                Files
            );
        {error, Reason} ->
            throw({diagnostic, io_lib:format("New output directory required: ~p", [Reason])})
    end.

-spec check_output(file:filename()) -> ok.
check_output(Directory) ->
    case filename:split(Directory) of
        ["_checkout" | Tail] when Tail =/= [] ->
            case lists:all(fun name_component/1, Tail) of
                true -> ok;
                false -> throw({diagnostic, "Invalid output directory component"})
            end,
            check_parents(["_checkout" | lists:droplast(Tail)], "."),
            case file:read_link_info(Directory) of
                {error, enoent} -> ok;
                _ -> throw({diagnostic, "New output directory required"})
            end;
        _ ->
            throw({diagnostic, "Output must be a fresh relative directory under _checkout"})
    end.

-spec name_component(string()) -> boolean().
name_component(Name) ->
    re:run(Name, "^[A-Za-z0-9_][A-Za-z0-9_.-]*$", [{capture, none}]) =:= match.

-spec check_parents([string()], file:filename()) -> ok.
check_parents([], _) ->
    ok;
check_parents([Name | Tail], Parent) ->
    Next = filename:join(Parent, Name),
    case file:read_link_info(Next) of
        {ok, Info} when element(3, Info) =:= directory -> check_parents(Tail, Next);
        _ -> throw({diagnostic, "Output parent must be an existing directory without symlinks"})
    end.

-spec encode(term()) -> iodata().
encode(Value) ->
    json:encode(Value, fun
        (Map, Encode) when is_map(Map) ->
            json:encode_key_value_list(lists:sort(maps:to_list(Map)), Encode);
        (Other, Encode) ->
            json:encode_value(Other, Encode)
    end).

-doc "Return the lowercase SHA-256 hex digest of the original bytes.".
-spec hash(iodata()) -> binary().
hash(Bytes) ->
    binary:encode_hex(crypto:hash(sha256, Bytes), lowercase).

-spec match(binary(), binary()) -> boolean().
match(Value, Pattern) ->
    re:run(Value, Pattern, [{capture, none}]) =:= match.

-spec diagnostic(binary(), pos_integer(), iodata()) -> no_return().
diagnostic(File, Line, Message) ->
    throw({diagnostic, io_lib:format("~ts:~B: ~ts", [File, Line, Message])}).
