%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT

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
