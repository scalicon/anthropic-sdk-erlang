#!/usr/bin/env escript
%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-mode(compile).

-spec main([string()]) -> ok.
main(Args) ->
    Dir = filename:dirname(escript:script_name()),
    Support = filename:join([Dir, "lib", "anthropic_inventory.erl"]),
    case compile:file(Support, [binary, return_errors, return_warnings]) of
        {ok, anthropic_inventory, Beam, []} ->
            {module, anthropic_inventory} = code:load_binary(anthropic_inventory, Support, Beam);
        _ ->
            io:put_chars(standard_error, "Compilation failed: anthropic_inventory.erl\n"),
            halt(2)
    end,
    anthropic_inventory:launch(
        Dir,
        [
            "lib/anthropic_python_surface.erl",
            "lib/anthropic_reference.erl",
            "test/anthropic_inventory_tests.erl",
            "test/anthropic_reference_tests.erl"
        ],
        fun() ->
            case Args of
                [] ->
                    run_tests();
                ["--reference", Root] ->
                    ok = run_tests(),
                    anthropic_inventory_tests:reference(Root);
                _ ->
                    throw({diagnostic, "Usage: test_inventory.escript [--reference ROOT]"})
            end
        end
    ).

-spec run_tests() -> ok.
run_tests() ->
    ok = anthropic_inventory_tests:run(),
    anthropic_reference_tests:run().
