%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_reference).

-moduledoc "Offline reference manifest, semantic inventory diff and read-only mapping audit.".

-export([main/1, manifest/4, diff/2, audit/3, audit/4]).

-type document() :: #{binary() => term()}.

-doc "Generate, compare or audit a local inventory with the shared inventory CLI flags.".
-spec main([string()]) -> ok.
main([
    "--manifest",
    "--reference",
    Root,
    "--version",
    Version,
    "--commit",
    SHA,
    "--source-url",
    URL,
    "--output",
    Out
]) ->
    Catalog = anthropic_inventory:catalog(Root),
    Snapshot = anthropic_inventory:read_json(filename:join(Root, "manifest.json")),
    Commit = list_to_binary(SHA),
    Commit = maps:get(<<"commit">>, Snapshot),
    Tag = list_to_binary(Version),
    Tag = maps:get(<<"tag">>, Snapshot),
    Reference = manifest(Catalog, Tag, Commit, list_to_binary(URL)),
    anthropic_inventory:write_outputs(
        Out,
        anthropic_inventory:outputs(Catalog) ++
            [{"reference.json", anthropic_inventory:encode(Reference)}]
    );
main(["--diff", Before, After, "--output", Out]) ->
    Diff = diff(anthropic_inventory:read_json(Before), anthropic_inventory:read_json(After)),
    anthropic_inventory:write_outputs(Out, [
        {"diff.json", anthropic_inventory:encode(Diff#{<<"format_version">> => 1})}
    ]);
main(["--init-mappings", "--output", Out]) ->
    anthropic_inventory:write_outputs(Out, [
        {"mappings.json", anthropic_inventory:encode(#{format_version => 1, entries => []})}
    ]);
main(["--check-mappings", Inventory, Mappings, "--output", Out]) ->
    mapping_report(Inventory, Mappings, none, Out);
main(["--check-mappings", Inventory, Mappings, "--registry", Registry, "--output", Out]) ->
    mapping_report(Inventory, Mappings, anthropic_inventory:read_json(Registry), Out);
main(_) ->
    throw(
        {diagnostic,
            "Usage: generate_api_inventory.escript --reference ROOT --output NEW_DIR | "
            "--manifest --reference ROOT --version VERSION --commit SHA --source-url URL --output NEW_DIR | "
            "--diff OLD NEW --output NEW_DIR | --init-mappings --output NEW_DIR | "
            "--check-mappings INVENTORY MAPPINGS [--registry REGISTRY] --output NEW_DIR"}
    ).

-spec mapping_report(string(), string(), none | document(), string()) -> ok.
mapping_report(Inventory, Mappings, Registry, Out) ->
    #{<<"format_version">> := 1, <<"entries">> := Entries} = anthropic_inventory:read_json(
        Mappings
    ),
    true = is_list(Entries),
    true = lists:all(fun mapping_shape/1, Entries),
    Catalog = anthropic_inventory:read_json(Inventory),
    Report =
        case Registry of
            none -> audit(Catalog, Entries, ".");
            _ -> audit(Catalog, Entries, ".", Registry)
        end,
    #{
        <<"duplicate">> := Duplicate,
        <<"invalid">> := Invalid,
        <<"stale">> := Stale,
        <<"missing">> := Missing
    } = Report,
    Owners = maps:get(<<"ownership">>, Report),
    anthropic_inventory:write_outputs(Out, [
        {"mappings-report.json",
            anthropic_inventory:encode(#{
                format_version => 1,
                missing_mappings => Missing,
                stale_mappings => Stale,
                duplicate_mappings => Duplicate,
                invalid_mappings => Invalid -- Stale,
                ownership => Owners
            })}
    ]),
    case {Duplicate, Invalid, maps:get(<<"failures">>, Owners, [])} of
        {[], [], []} ->
            ok;
        _ ->
            throw(
                {diagnostic,
                    "Invalid, duplicate or unowned mapping entries; see mappings-report.json"}
            )
    end.

-spec mapping_shape(map()) -> boolean().
mapping_shape(
    #{
        <<"source">> := Source, <<"line">> := Line, <<"owner">> := Owner, <<"mfas">> := MFAs
    } = Mapping
) when
    is_binary(Source),
    byte_size(Source) > 0,
    is_integer(Line),
    Line > 0,
    is_binary(Owner),
    is_list(MFAs)
->
    re:run(Owner, <<"^[A-Z]+-[0-9]{4}$">>, [{capture, none}]) =:= match andalso
        lists:all(fun erlang:is_binary/1, MFAs) andalso valid_descriptor_mapping(Mapping);
mapping_shape(_) ->
    false.

-doc "Accept explicit native descriptor IDs for bindings whose Python names are locally scoped.".
-spec valid_descriptor_mapping(document()) -> boolean().
valid_descriptor_mapping(#{
    <<"descriptor_id">> := Id,
    <<"mfas">> := MFAs,
    <<"doc">> := <<"docs/PYTHON-ERLANG-API-MAPPING.md#verified-source-index">>
}) when is_binary(Id) ->
    lists:member(<<"anthropic_schema:descriptor/1">>, MFAs) andalso
        re:run(Id, <<"^[A-Za-z][A-Za-z0-9_.]*$">>, [{capture, none}]) =:= match;
valid_descriptor_mapping(Mapping) ->
    not maps:is_key(<<"descriptor_id">>, Mapping).

-doc "Record claimed pin identity and content hashes without authenticating Git identity.".
-spec manifest(document(), binary(), binary(), binary()) -> document().
manifest(Catalog, Tag, Commit, URL) ->
    Files = maps:get(<<"content_hashes">>, Catalog),
    #{
        format_version => 1,
        reference_version => Tag,
        commit_sha => Commit,
        source_url => URL,
        commit_verification => <<"unverified">>,
        files_sha256 => Files,
        source_sha256 => anthropic_inventory:hash(anthropic_inventory:encode(Files)),
        inventory_sha256 => anthropic_inventory:hash([anthropic_inventory:encode(Catalog), "\n"])
    }.

-doc "Diff source-derived contracts after dropping location and formatting metadata.".
-spec diff(document(), document()) -> document().
diff(Old, New) ->
    A = contracts(Old),
    B = contracts(New),
    Keys = lists:usort(maps:keys(A) ++ maps:keys(B)),
    #{
        <<"added">> => [K || K <- Keys, not maps:is_key(K, A)],
        <<"removed">> => [K || K <- Keys, not maps:is_key(K, B)],
        <<"changed">> => [
            K
         || K <- Keys,
            maps:is_key(K, A),
            maps:is_key(K, B),
            maps:get(K, A) =/= maps:get(K, B)
        ]
    }.

-spec contracts(document()) -> document().
contracts(Inventory) ->
    Rows = lists:append([
        maps:get(Key, Inventory, [])
     || Key <- [
            <<"resources">>, <<"providers">>, <<"stable_wrappers">>, <<"aliases">>
        ]
    ]),
    Grouped = lists:foldl(
        fun(Row, Acc) ->
            Key = identity(Row),
            Contract = maps:without([<<"line">>], Row),
            maps:update_with(
                Key,
                fun(Values) ->
                    [Contract | Values]
                end,
                [Contract],
                Acc
            )
        end,
        #{},
        Rows
    ),
    Sorted = maps:map(
        fun(_, V) ->
            lists:sort(V)
        end,
        Grouped
    ),
    Package = maps:get(<<"package_surface">>, Inventory, #{}),
    Modules = maps:from_list([
        {<<"package:", File/binary>>, module_contract(Surface)}
     || {File, Surface} <- maps:to_list(Package)
    ]),
    maps:merge(
        Sorted#{<<"schema_roots">> => maps:get(<<"schema_roots">>, Inventory, #{})}, Modules
    ).

-spec module_contract(document()) -> document().
module_contract(#{<<"anchors">> := Anchors} = Module) ->
    Bindings = maps:get(<<"bindings">>, Module, []),
    #{
        <<"anchors">> => [maps:remove(<<"line">>, Row) || Row <- Anchors],
        <<"bindings">> => [maps:remove(<<"line">>, Row) || Row <- Bindings]
    };
module_contract(Diagnostic) ->
    Diagnostic.

-spec identity(document()) -> binary().
identity(#{<<"file">> := File} = Row) ->
    Class = maps:get(<<"class">>, Row, <<>>),
    Name = maps:get(<<"name">>, Row, <<"MessageCreateParams">>),
    case Class of
        <<>> -> <<File/binary, ":", Name/binary>>;
        _ -> <<File/binary, ":", Class/binary, ".", Name/binary>>
    end.

-doc "Index package functions, class members, types and aliases by exact declaration anchor.".
-spec package_rows(document()) -> [document()].
package_rows(Inventory) ->
    Surface = maps:get(<<"package_surface">>, Inventory, #{}),
    Base = package_declarations(Surface),
    WrapperRows = lists:append([
        package_wrappers(File, Bindings)
     || {File, #{<<"bindings">> := Bindings}} <- maps:to_list(Surface)
    ]),
    Base ++ WrapperRows.

-doc "Return ordinary declaration anchors from the complete package catalog.".
-spec package_declarations(document()) -> [document()].
package_declarations(Surface) ->
    [
        #{
            <<"file">> => File,
            <<"class">> => iolist_to_binary(lists:join(<<".">>, Names)),
            <<"name">> => Name,
            <<"line">> => Line
        }
     || {File, #{<<"bindings">> := Bindings}} <- maps:to_list(Surface),
        #{<<"kind">> := Kind, <<"scope">> := Scope, <<"name">> := Name, <<"line">> := Line} <-
            Bindings,
        lists:member(Kind, [
            <<"class">>,
            <<"def">>,
            <<"async def">>,
            <<"class_field">>,
            <<"assignment">>,
            <<"type_alias">>,
            <<"annotation">>
        ]),
        Names <- [[N || #{<<"kind">> := <<"class">>, <<"name">> := N} <- Scope]]
    ].

-doc "Index RAW and BODY wrapper members only when constructor and target bindings agree.".
-spec package_wrappers(binary(), [document()]) -> [document()].
package_wrappers(File, Bindings) ->
    Constructors = maps:from_list([
        {Class, Declaration}
     || #{
            <<"kind">> := <<"def">>,
            <<"name">> := <<"__init__">>,
            <<"scope">> := [#{<<"kind">> := <<"class">>, <<"name">> := Class}],
            <<"declaration">> := Declaration
        } <- Bindings
    ]),
    Methods = maps:from_keys(
        [
            {Class, Method}
         || #{
                <<"kind">> := Kind,
                <<"name">> := Method,
                <<"scope">> := [#{<<"kind">> := <<"class">>, <<"name">> := Class}]
            } <- Bindings,
            Kind =:= <<"def">> orelse Kind =:= <<"async def">>
        ],
        true
    ),
    [
        #{<<"file">> => File, <<"class">> => Class, <<"name">> => Method, <<"line">> => Line}
     || #{
            <<"kind">> := <<"instance_binding">>,
            <<"scope">> := [
                #{<<"kind">> := <<"class">>, <<"name">> := Class},
                #{<<"kind">> := <<"def">>, <<"name">> := <<"__init__">>}
            ],
            <<"name">> := <<"self.", Method/binary>>,
            <<"line">> := Line,
            <<"value">> := Value
        } <- Bindings,
        is_binary(Value),
        is_wrapper_target(Class, Method, Value, Constructors, Methods)
    ].

-doc "Check the named receiver and wrapper helper against the constructor type and member.".
-spec is_wrapper_target(binary(), binary(), binary(), #{binary() => binary()}, #{
    {binary(), binary()} => true
}) ->
    boolean().
is_wrapper_target(Class, Method, Value, Constructors, Methods) ->
    ClassPattern = <<"^((Async)?[A-Za-z_][A-Za-z_0-9]*?)With(Raw|Streaming)Response$">>,
    TargetPattern =
        <<"^(async_)?to_(custom_)?(raw|streamed)_response_wrapper\\(\\s*([A-Za-z_]\\w*)\\.([A-Za-z_]\\w*)\\s*[,)]">>,
    case
        {
            re:run(Class, ClassPattern, [{capture, all_but_first, binary}]),
            re:run(Value, TargetPattern, [{capture, all_but_first, binary}])
        }
    of
        {{match, [Resource, Flavor, Projection]}, {match, [Async, _, Mode, Receiver, Method]}} ->
            Signature = maps:get(Class, Constructors, <<>>),
            ReceiverPattern =
                <<"^def __init__\\(self,\\s*", Receiver/binary, ":\\s*", Resource/binary,
                    "[,)\\s]">>,
            (Flavor =:= <<"Async">>) =:= (Async =:= <<"async_">>) andalso
                ((Projection =:= <<"Raw">>) =:= (Mode =:= <<"raw">>)) andalso
                is_map_key({Resource, Method}, Methods) andalso
                re:run(Signature, ReceiverPattern, [{capture, none}]) =:= match;
        _ ->
            false
    end.

-doc "Audit manual mapping identifiers, anchors and actual Erlang exports without changing status.".
-spec audit(document(), [document()], file:filename()) -> document().
audit(Inventory, Mappings, Root) ->
    ResourceRows = maps:get(<<"resources">>, Inventory),
    Rows =
        ResourceRows ++ maps:get(<<"stable_wrappers">>, Inventory, []) ++ package_rows(Inventory),
    Existing = lists:usort([identity(E) || E <- Rows]),
    Keys = [maps:get(<<"source">>, M) || M <- Mappings],
    Anchors = maps:from_keys([{identity(E), maps:get(<<"line">>, E)} || E <- Rows], true),
    Exports = maps:from_list([
        {MFA, exported(Root, MFA)}
     || MFA <- lists:usort([
            Entry
         || #{<<"mfas">> := MFAs} <- Mappings,
            is_list(MFAs),
            Entry <- MFAs,
            is_binary(Entry)
        ])
    ]),
    DocRows = documentation_rows(Root),
    #{
        <<"ownership">> => #{<<"status">> => <<"NOT RUN: no registry supplied">>},
        <<"missing">> => lists:usort([identity(E) || E <- ResourceRows]) -- Keys,
        <<"stale">> => lists:usort(Keys) -- Existing,
        <<"duplicate">> => lists:usort(Keys -- lists:usort(Keys)),
        <<"invalid">> => [
            maps:get(<<"source">>, M)
         || M <- Mappings,
            not valid_mapping(M, Anchors, Exports, DocRows)
        ]
    }.

-doc "Audit claimed owners against an explicit registry for the same reference pin.".
-spec audit(document(), [document()], file:filename(), document()) -> document().
audit(
    #{<<"pin">> := Pin} = Inventory,
    Mappings,
    Root,
    #{<<"reference">> := Pin, <<"tasks">> := Tasks}
) ->
    Index = maps:from_list([{maps:get(<<"id">>, Task), Task} || Task <- Tasks]),
    case map_size(Index) =:= length(Tasks) of
        true -> ok;
        false -> throw({diagnostic, "Duplicate owner IDs in supplied registry"})
    end,
    Failures = lists:filtermap(fun(Mapping) -> owner_failure(Mapping, Index) end, Mappings),
    (audit(Inventory, Mappings, Root))#{
        <<"ownership">> := #{<<"status">> => <<"checked">>, <<"failures">> => Failures}
    };
audit(_, _, _, _) ->
    throw({diagnostic, "Owner registry pin does not match the inventory"}).

-spec owner_failure(document(), document()) -> false | {true, document()}.
owner_failure(#{<<"owner">> := Id, <<"source">> := Source, <<"line">> := Line}, Index) ->
    Result =
        case maps:find(Id, Index) of
            error ->
                <<"unknown_owner">>;
            {ok, #{<<"key">> := Key, <<"source">> := Variants}} ->
                case
                    lists:any(
                        fun(Variant) -> owns_anchor(Key, Variant, Source, Line) end, Variants
                    )
                of
                    true -> ok;
                    false -> <<"owner_source_mismatch">>
                end;
            {ok, _} ->
                <<"owner_not_api">>
        end,
    case Result of
        ok ->
            false;
        _ ->
            {true, #{
                <<"owner">> => Id,
                <<"source">> => Source,
                <<"line">> => Line,
                <<"reason">> => Result
            }}
    end.

-doc "Require a registry-owned source location and check the supplied declaration name when present.".
-spec owns_anchor(binary(), document(), binary(), pos_integer()) -> boolean().
owns_anchor(Key, #{<<"file">> := File, <<"line">> := Line} = Row, Source, Line) ->
    case binary:split(Source, <<":">>) of
        [File, Name] ->
            Actual = source_member(Row),
            Local = lists:last(binary:split(Key, <<".">>, [global])),
            [Default | _] = binary:split(Local, <<":">>),
            owns_name(Actual, maps:get(<<"class">>, Row, undefined), Default, Name);
        _ ->
            false
    end;
owns_anchor(Key, #{<<"target">> := Row}, Source, Line) ->
    owns_anchor(Key, Row, Source, Line);
owns_anchor(_, _, _, _) ->
    false.

-doc "Read a wrapper's assigned method or the registered function or class member.".
-spec source_member(document()) -> binary() | undefined.
source_member(#{<<"assignment">> := <<"self.", Binding/binary>>}) ->
    case binary:split(Binding, <<" = ">>) of
        [Name, _] -> Name;
        _ -> undefined
    end;
source_member(Row) ->
    maps:get(<<"method">>, Row, maps:get(<<"member">>, Row, undefined)).

-doc "Match methods through their class and allow file-and-line ownership for schema rows.".
-spec owns_name(binary() | undefined, binary() | undefined, binary(), binary()) -> boolean().
owns_name(undefined, undefined, _, _) ->
    true;
owns_name(undefined, Class, Default, Name) ->
    Name =:= <<Class/binary, ".", Default/binary>>;
owns_name(Name, undefined, _, Name) ->
    true;
owns_name(Actual, Class, _, Name) when is_binary(Class) ->
    Name =:= <<Class/binary, ".", Actual/binary>>;
owns_name(_, _, _, _) ->
    false.

-doc "Check each claimed mapping against indexed anchors, runtime exports and its documentation row.".
-spec valid_mapping(document(), #{{binary(), pos_integer()} => true}, #{binary() => boolean()}, [
    binary()
]) ->
    boolean().
valid_mapping(
    #{<<"source">> := Key, <<"line">> := Line, <<"mfas">> := MFAs, <<"owner">> := Owner} = Mapping,
    Anchors,
    Exports,
    DocRows
) when
    is_integer(Line), is_list(MFAs), is_binary(Owner)
->
    mapping_shape(Mapping) andalso
        maps:is_key({Key, Line}, Anchors) andalso
        documented(Mapping, DocRows) andalso
        lists:all(fun(MFA) -> maps:get(MFA, Exports, false) end, MFAs);
valid_mapping(_, _, _, _) ->
    false.

-doc "Read the public mapping index once for an entire ownership audit.".
-spec documentation_rows(file:filename()) -> [binary()].
documentation_rows(Root) ->
    case file:read_file(filename:join([Root, "docs", "PYTHON-ERLANG-API-MAPPING.md"])) of
        {ok, Text} -> binary:split(Text, <<"\n">>, [global]);
        _ -> []
    end.

-doc "Check the source anchor and its MFAs appear together in the public mapping index.".
-spec documented(document(), [binary()]) -> boolean().
documented(
    #{
        <<"doc">> := <<"docs/PYTHON-ERLANG-API-MAPPING.md#verified-source-index">>,
        <<"source">> := Source,
        <<"line">> := Line,
        <<"mfas">> := MFAs
    } = Mapping,
    Rows
) ->
    [Path, _] = binary:split(Source, <<":">>),
    Anchor = <<"/", Path/binary, "#L", (integer_to_binary(Line))/binary, ")">>,
    Expected =
        case Mapping of
            #{<<"descriptor_id">> := Id} -> [<<96, Id/binary, 96>> | MFAs];
            _ -> MFAs
        end,
    lists:any(
        fun(Row) ->
            binary:match(Row, Anchor) =/= nomatch andalso
                lists:all(fun(Value) -> binary:match(Row, Value) =/= nomatch end, Expected)
        end,
        Rows
    );
documented(Mapping, _) ->
    not maps:is_key(<<"doc">>, Mapping).

-doc "Check an MFA against the actual explicit export attributes of a local module.".
-spec exported(file:filename(), binary()) -> boolean().
exported(Root, MFA) ->
    case
        re:run(MFA, <<"^(anthropic[a-z_]*)[:](\\w+)/(\\d+)$">>, [{capture, all_but_first, binary}])
    of
        {match, [Module, Function, Arity]} ->
            find_export(Root, binary_to_list(Module), Function, binary_to_integer(Arity));
        nomatch ->
            false
    end.

-spec find_export(file:filename(), string(), binary(), non_neg_integer()) -> boolean().
find_export(Root, Module, Function, Arity) ->
    Names = filelib:wildcard(filename:join([Root, "src", "**", Module ++ ".erl"])),
    lists:any(
        fun(File) ->
            case epp:parse_file(File, [], []) of
                {ok, Forms} ->
                    lists:any(
                        fun({Name, A}) ->
                            atom_to_binary(Name) =:= Function andalso A =:= Arity
                        end,
                        lists:append([Exports || {attribute, _, export, Exports} <- Forms])
                    );
                _ ->
                    false
            end
        end,
        Names
    ).
