%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT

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
    case {Duplicate, Invalid -- Stale, maps:get(<<"failures">>, Owners, [])} of
        {[], [], []} ->
            ok;
        _ ->
            throw(
                {diagnostic,
                    "Invalid, duplicate or unowned mapping entries; see mappings-report.json"}
            )
    end.

-spec mapping_shape(map()) -> boolean().
mapping_shape(#{
    <<"source">> := Source, <<"line">> := Line, <<"owner">> := Owner, <<"mfas">> := MFAs
}) when
    is_binary(Source),
    byte_size(Source) > 0,
    is_integer(Line),
    Line > 0,
    is_binary(Owner),
    is_list(MFAs)
->
    re:run(Owner, <<"^API-[0-9]{4}$">>, [{capture, none}]) =:= match andalso
        lists:all(fun erlang:is_binary/1, MFAs);
mapping_shape(_) ->
    false.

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
    <<File/binary, ":", Class/binary, ".", Name/binary>>.

-doc "Audit manual mapping identifiers, anchors and actual Erlang exports without changing status.".
-spec audit(document(), [document()], file:filename()) -> document().
audit(Inventory, Mappings, Root) ->
    ResourceRows = maps:get(<<"resources">>, Inventory),
    Existing = lists:usort([identity(E) || E <- ResourceRows]),
    Keys = [maps:get(<<"source">>, M) || M <- Mappings],
    #{
        <<"ownership">> => #{<<"status">> => <<"NOT RUN: no registry supplied">>},
        <<"missing">> => Existing -- Keys,
        <<"stale">> => lists:usort(Keys) -- Existing,
        <<"duplicate">> => lists:usort(Keys -- lists:usort(Keys)),
        <<"invalid">> => [
            maps:get(<<"source">>, M)
         || M <- Mappings,
            not valid_mapping(M, ResourceRows, Root)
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
            {ok, #{<<"category">> := <<"API">>, <<"key">> := Key, <<"source">> := Variants}} ->
                case
                    lists:any(
                        fun(Variant) -> owner_source(Key, Variant) =:= {Source, Line} end, Variants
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

-spec owner_source(binary(), document()) -> {binary(), integer()}.
owner_source(Key, #{<<"file">> := File, <<"class">> := Class, <<"line">> := Line}) ->
    [_Class, Name] = binary:split(lists:last(binary:split(Key, <<":">>, [global])), <<".">>),
    {<<File/binary, ":", Class/binary, ".", Name/binary>>, Line}.

-spec valid_mapping(document(), [document()], file:filename()) -> boolean().
valid_mapping(
    #{<<"source">> := Key, <<"line">> := Line, <<"mfas">> := MFAs, <<"owner">> := Owner}, Rows, Root
) when
    is_integer(Line), is_list(MFAs), is_binary(Owner)
->
    mapping_shape(#{
        <<"source">> => Key, <<"line">> => Line, <<"mfas">> => MFAs, <<"owner">> => Owner
    }) andalso
        lists:any(
            fun(E) ->
                identity(E) =:= Key andalso maps:get(<<"line">>, E) =:= Line
            end,
            Rows
        ) andalso
        lists:all(
            fun(MFA) ->
                exported(Root, MFA)
            end,
            MFAs
        );
valid_mapping(_, _, _) ->
    false.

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
