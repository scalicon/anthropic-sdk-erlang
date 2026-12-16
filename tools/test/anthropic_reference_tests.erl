%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_reference_tests).

-moduledoc "Offline checks for semantic reference changes, content provenance and manual mappings.".

-export([run/0]).

-doc "Check that reference diffs ignore line movement and mapping audits identify invalid entries.".
-spec run() -> ok.
run() ->
    File = <<"fixture.py">>,
    [Sync, Async] = anthropic_python_surface:declarations(File, <<
        "class Messages:\n    @overload\n    def list(self, limit: int = 1) -> Page:\n        ...\n"
        "class AsyncMessages:\n    def list(self, limit: int = 1) -> AsyncPage:\n        ...\n"
    >>),
    [#{<<"line">> := 4} = Moved] = anthropic_python_surface:declarations(
        File,
        <<"\nclass Messages:\n    @overload\n    def list(self, limit: int = 1) -> Page:\n        ...\n">>
    ),
    Old = #{<<"resources">> => [Sync, Async]},
    #{<<"changed">> := [], <<"removed">> := []} =
        anthropic_reference:diff(Old, #{<<"resources">> => [Moved, Async]}),
    Altered = Sync#{<<"signature">> := <<"def list(self, limit: int = 2) -> Page:">>},
    #{<<"changed">> := [<<"fixture.py:Messages.list">>], <<"removed">> := [_]} =
        anthropic_reference:diff(Old, #{<<"resources">> => [Altered]}),
    Good = #{
        <<"source">> => <<"fixture.py:Messages.list">>,
        <<"line">> => 3,
        <<"owner">> => <<"API-0001">>,
        <<"mfas">> => [<<"anthropic_client:new/1">>]
    },
    Bad = Good#{<<"source">> := <<"obsolete">>, <<"mfas">> := [<<"anthropic_missing:new/1">>]},
    #{
        <<"missing">> := [_],
        <<"stale">> := [<<"obsolete">>],
        <<"duplicate">> := [_],
        <<"invalid">> := [<<"obsolete">>]
    } =
        anthropic_reference:audit(Old, [Good, Good, Bad], "."),
    owner_checks(Old, Good, binary:copy(<<"b">>, 40)),
    wrapper_mapping(),
    package_wrapper_mapping(),
    package_mapping_checks(),
    scoped_descriptor_checks(),
    binding_diffs(),
    Tag = <<"fixture">>,
    Pin = binary:copy(<<"a">>, 40),
    Catalog = Old#{<<"content_hashes">> => #{File => anthropic_inventory:hash(<<"source">>)}},
    ExpectedHash = anthropic_inventory:hash([anthropic_inventory:encode(Catalog), "\n"]),
    #{
        commit_verification := <<"unverified">>,
        commit_sha := Pin,
        reference_version := Tag,
        inventory_sha256 := ExpectedHash
    } = anthropic_reference:manifest(Catalog, Tag, Pin, <<"fixture-url">>),
    io:put_chars("reference regressions passed\n").

-doc "Require a real wrapper assignment, owner and source line for each mode binding.".
-spec wrapper_mapping() -> ok.
wrapper_mapping() ->
    File = <<"fixture.py">>,
    Class = <<"MessagesWithRawResponse">>,
    Pin = binary:copy(<<"a">>, 40),
    Row = #{<<"file">> => File, <<"class">> => Class, <<"line">> => 4},
    Anchor = Row#{<<"name">> => <<"create">>},
    Owner = #{
        <<"id">> => <<"RAW-0001">>,
        <<"key">> => <<"fixture.py:Messages.create:RAW">>,
        <<"source">> => [
            Row#{<<"assignment">> => <<"self.create = to_raw_response_wrapper(messages.create)">>}
        ]
    },
    Catalog = #{<<"pin">> => Pin, <<"resources">> => [], <<"stable_wrappers">> => [Anchor]},
    Registry = #{<<"reference">> => Pin, <<"tasks">> => [Owner]},
    Binding = #{
        <<"source">> => <<"fixture.py:MessagesWithRawResponse.create">>,
        <<"line">> => 4,
        <<"mfas">> => [<<"anthropic_client:new/1">>],
        <<"owner">> => <<"RAW-0001">>
    },
    #{<<"invalid">> := [], <<"stale">> := [], <<"ownership">> := #{<<"failures">> := []}} =
        anthropic_reference:audit(Catalog, [Binding], ".", Registry),
    #{<<"ownership">> := #{<<"failures">> := [#{<<"reason">> := <<"owner_source_mismatch">>}]}} =
        anthropic_reference:audit(Catalog, [Binding#{<<"line">> := 5}], ".", Registry),
    ok.

-doc "Resolve package-wide custom wrappers while rejecting incorrect targets, receivers and modes.".
-spec package_wrapper_mapping() -> ok.
package_wrapper_mapping() ->
    File = <<"downloads.py">>,
    Prefix = <<
        "class Files:\n"
        "    def download(self):\n"
        "        return None\n"
        "class FilesWithRawResponse:\n"
        "    def __init__(self, files: Files):\n"
    >>,
    Source = <<"downloads.py:FilesWithRawResponse.download">>,
    Binding = #{
        <<"source">> => Source,
        <<"line">> => 6,
        <<"owner">> => <<"RAW-0001">>,
        <<"mfas">> => [<<"anthropic_client:get/2">>]
    },
    Cases = [
        {<<"to_custom_raw_response_wrapper(files.download, Response)">>, []},
        {<<"to_raw_response_wrapper(files.other)">>, [Source]},
        {<<"to_raw_response_wrapper(unrelated.download)">>, [Source]},
        {<<"to_streamed_response_wrapper(files.download)">>, [Source]},
        {<<"async_to_raw_response_wrapper(files.download)">>, [Source]}
    ],
    lists:foreach(
        fun({Expression, Expected}) ->
            Bytes = <<Prefix/binary, "        self.download = ", Expression/binary, "\n">>,
            Surface = #{<<"bindings">> => anthropic_python_surface:bindings(File, Bytes)},
            Catalog = #{<<"resources">> => [], <<"package_surface">> => #{File => Surface}},
            #{<<"stale">> := Expected, <<"invalid">> := Expected} =
                anthropic_reference:audit(Catalog, [Binding], ".")
        end,
        Cases
    ).

-spec owner_checks(map(), map(), binary()) -> ok.
owner_checks(Catalog, Good, Pin) ->
    Source = #{<<"file">> => <<"fixture.py">>, <<"class">> => <<"Messages">>, <<"line">> => 3},
    Task = #{
        <<"id">> => <<"API-0001">>,
        <<"category">> => <<"API">>,
        <<"key">> => <<"fixture.py:Messages.list">>,
        <<"source">> => [Source]
    },
    Other = Task#{<<"id">> := <<"API-0002">>, <<"key">> := <<"fixture.py:Messages.create">>},
    Registry = #{<<"reference">> => Pin, <<"tasks">> => [Task, Other]},
    Inventory = Catalog#{<<"pin">> => Pin},
    #{<<"ownership">> := #{<<"status">> := <<"checked">>, <<"failures">> := []}} =
        anthropic_reference:audit(Inventory, [Good], ".", Registry),
    #{
        <<"ownership">> := #{
            <<"failures">> := [
                #{<<"reason">> := <<"unknown_owner">>},
                #{<<"reason">> := <<"owner_source_mismatch">>}
            ]
        }
    } = anthropic_reference:audit(
        Inventory,
        [
            Good#{<<"owner">> := <<"API-9999">>},
            Good#{<<"owner">> := <<"API-0002">>}
        ],
        ".",
        Registry
    ),
    ok.

-doc "Verify exact package symbols, aliases and async functions independently of resource rows.".
-spec package_mapping_checks() -> ok.
package_mapping_checks() ->
    File = <<"helpers.py">>,
    Bytes = <<"class Model:\n    async def read(self):\n        return None\nAlias = Model\n">>,
    Pin = binary:copy(<<"c">>, 40),
    Inventory = #{
        <<"pin">> => Pin,
        <<"resources">> => [],
        <<"package_surface">> => #{
            File => #{<<"bindings">> => anthropic_python_surface:bindings(File, Bytes)}
        }
    },
    Task = #{
        <<"id">> => <<"INT-0001">>,
        <<"key">> => <<"helpers">>,
        <<"source">> => [
            #{
                <<"file">> => File,
                <<"line">> => 2,
                <<"class">> => <<"Model">>,
                <<"method">> => <<"read">>
            },
            #{<<"file">> => File, <<"line">> => 4}
        ]
    },
    Registry = #{<<"reference">> => Pin, <<"tasks">> => [Task]},
    Read = #{
        <<"source">> => <<"helpers.py:Model.read">>,
        <<"line">> => 2,
        <<"owner">> => <<"INT-0001">>,
        <<"mfas">> => [<<"anthropic_client:get/2">>]
    },
    Alias = Read#{<<"source">> := <<"helpers.py:Alias">>, <<"line">> := 4},
    #{<<"stale">> := [], <<"invalid">> := [], <<"ownership">> := #{<<"failures">> := []}} =
        anthropic_reference:audit(Inventory, [Read, Alias], ".", Registry),
    #{
        <<"invalid">> := [<<"helpers.py:Model.read">>],
        <<"ownership">> := #{<<"failures">> := [_]}
    } =
        anthropic_reference:audit(Inventory, [Read#{<<"line">> := 3}], ".", Registry),
    ok.

-doc "Audit a qualified native descriptor ID and reject a wrong ID or unrelated MFA.".
-spec scoped_descriptor_checks() -> ok.
scoped_descriptor_checks() ->
    File = <<"src/anthropic/types/beta/beta_fallback_credit_usage.py">>,
    Source = <<File/binary, ":Status">>,
    Fixture = iolist_to_binary([binary:copy(<<"\n">>, 9), <<"Status = Model\n">>]),
    Catalog = #{
        <<"resources">> => [],
        <<"package_surface">> => #{
            File => #{
                <<"bindings">> => anthropic_python_surface:bindings(File, Fixture)
            }
        }
    },
    Entry = #{
        <<"source">> => Source,
        <<"line">> => 10,
        <<"owner">> => <<"SCH-0134">>,
        <<"doc">> => <<"docs/PYTHON-ERLANG-API-MAPPING.md#verified-source-index">>,
        <<"descriptor_id">> => <<"BetaFallbackCreditUsage.Status">>,
        <<"mfas">> => [<<"anthropic_schema:descriptor/1">>]
    },
    #{<<"invalid">> := []} = anthropic_reference:audit(Catalog, [Entry], "."),
    #{<<"invalid">> := [Source]} = anthropic_reference:audit(
        Catalog, [Entry#{<<"descriptor_id">> := <<"OtherUsage.Status">>}], "."
    ),
    #{<<"invalid">> := [Source]} = anthropic_reference:audit(
        Catalog, [Entry#{<<"mfas">> := [<<"anthropic_client:new/1">>]}], "."
    ),
    ok.

-doc "Compare Python imports, literal field defaults, bindings and aliases across snapshots.".
-spec binding_diffs() -> ok.
binding_diffs() ->
    File = <<"models.py">>,
    Before = <<
        "from .old import (Thing as Public,\n Other)\n"
        "__all__ = [\n 'Public',\n]\n"
        "class Model(BaseModel):\n"
        "    value: str\n"
        "    mode: Literal['a=b'] = 'a=b'\n"
        "Alias = Model\n"
    >>,
    Catalog = fun(Bytes) ->
        #{
            <<"package_surface">> => #{
                File => #{
                    <<"anchors">> => [],
                    <<"bindings">> =>
                        anthropic_python_surface:bindings(File, Bytes)
                }
            }
        }
    end,
    Bindings = anthropic_python_surface:bindings(File, Before),
    [#{<<"annotation">> := <<"Literal['a=b']">>, <<"value">> := <<"'a=b'">>}] =
        [Row || #{<<"name">> := <<"mode">>} = Row <- Bindings],
    [
        #{
            <<"module">> := <<".old">>,
            <<"bindings">> :=
                [
                    #{<<"name">> := <<"Thing">>, <<"alias">> := <<"Public">>},
                    #{<<"name">> := <<"Other">>}
                ]
        }
    ] =
        [Row || #{<<"kind">> := <<"import">>} = Row <- Bindings],
    lists:foreach(
        fun({From, To}) ->
            #{<<"changed">> := [<<"package:models.py">>]} =
                anthropic_reference:diff(Catalog(Before), Catalog(binary:replace(Before, From, To)))
        end,
        [
            {<<"value: str">>, <<"value: int">>},
            {<<"value: str">>, <<"value: str = 'new'">>},
            {<<"= 'a=b'">>, <<"= 'different'">>},
            {<<".old">>, <<".new">>},
            {<<"Thing as Public">>, <<"Replacement as Public">>},
            {<<"'Public',">>, <<"'Other',">>},
            {<<"Alias = Model">>, <<"Alias = Other">>}
        ]
    ),
    #{<<"changed">> := []} =
        anthropic_reference:diff(Catalog(Before), Catalog(<<"# moved\n", Before/binary>>)),
    [
        #{<<"resolution">> := <<"unresolved_branch">>},
        #{<<"bindings">> := [#{<<"resolution">> := <<"unresolved_import">>}]}
    ] =
        anthropic_python_surface:bindings(File, <<"if condition:\n    from .dynamic import *\n">>),
    [#{<<"resolution">> := <<"unresolved_export_expression">>}] =
        anthropic_python_surface:bindings(File, <<"__all__ = collect_exports()\n">>),
    [_, #{<<"kind">> := <<"class_field">>, <<"name">> := <<"match">>}] =
        anthropic_python_surface:bindings(File, <<"class Rule:\n    match: str\n">>),
    ok.
