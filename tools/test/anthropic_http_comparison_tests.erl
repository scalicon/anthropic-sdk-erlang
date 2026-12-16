%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_http_comparison_tests).

-moduledoc "Regression checks for redacted HTTP traces and the native fixture lifecycle.".

-export([run/0]).

-doc "Check provenance, raw bodies, ordered query, response separation and monitored cleanup.".
-spec run() -> ok.
run() ->
    Pin = binary:copy(<<"a">>, 40),
    Query = [pair(<<"q">>, <<"x">>), pair(<<"q">>, <<"y">>)],
    Header = #{<<"name">> => <<"X-API-KEY">>, <<"marker">> => <<"fixture_valid">>},
    Wire = #{<<"headers">> => [Header], <<"body">> => anthropic_http_comparison:bytes(<<"{}">>)},
    Request = Wire#{<<"method">> => <<"POST">>, <<"path">> => <<"/fixture">>, <<"query">> => Query},
    Record = #{
        <<"trace_version">> => 1,
        <<"reference_pin">> => Pin,
        <<"scenario">> => <<"fixture">>,
        <<"api_version">> => <<"2026-10-21">>,
        <<"producer">> => #{
            <<"sdk">> => <<"erlang">>,
            <<"revision">> => Pin,
            <<"messages_beam_sha256">> => binary:copy(<<"b">>, 64)
        },
        <<"request">> => Request,
        <<"fixture_sent">> => Wire#{<<"status">> => 200},
        <<"client_response">> => #{<<"metadata">> => <<"unsupported">>},
        <<"parsed">> => #{<<"nullable">> => null},
        <<"lifecycle">> => #{
            <<"fixture_down">> => true,
            <<"client_worker_down">> => true,
            <<"sdk_cleanup">> => <<"unsupported">>
        }
    },
    [] = mismatches(Record, Record),
    [<<"request">>] = mismatches(Record, Record#{
        <<"request">> := Request#{<<"headers">> := []}
    }),
    [<<"request">>] = mismatches(Record, Record#{
        <<"request">> := Request#{<<"query">> := lists:reverse(Query)}
    }),
    [<<"request">>] = mismatches(Record, Record#{
        <<"request">> := Request#{<<"body">> := anthropic_http_comparison:bytes(<<"{ }">>)}
    }),
    [<<"parsed">>] = mismatches(Record, Record#{<<"parsed">> := #{}}),
    comparison_coverage(Record, Wire, Pin),
    bearer_fixture(),
    Lower = Wire#{<<"headers">> := [Header#{<<"name">> := <<"x-api-key">>}]},
    adapter_failures(Pin, Record, Record#{
        <<"request">> := Request#{<<"headers">> := maps:get(<<"headers">>, Lower)},
        <<"fixture_sent">> := Lower#{<<"status">> => 200}
    }),
    invalid(fun() ->
        anthropic_http_comparison:compare(Record, Record#{
            <<"reference_pin">> := binary:copy(<<"b">>, 40)
        })
    end),
    invalid(fun() ->
        anthropic_http_comparison:compare(Record, Record#{
            <<"request">> := Request#{<<"headers">> := [pair(<<"x-api-key">>, <<"fixture-key">>)]}
        })
    end),
    invalid(fun() ->
        anthropic_http_comparison:compare(Record, maps:remove(<<"producer">>, Record))
    end),
    {200, #{
        <<"fixture_sent">> := #{<<"status">> := 200},
        <<"lifecycle">> := #{
            <<"fixture_down">> := true,
            <<"client_worker_down">> := true,
            <<"sdk_cleanup">> := <<"unsupported">>
        }
    }} = anthropic_http_comparison:with_peer(fun fixture_call/1),
    Parent = self(),
    try
        anthropic_http_comparison:with_peer(fun(_URL) ->
            Parent ! {failed_caller, self()},
            error(intentional_failure)
        end)
    of
        _ -> error(expected_fixture_failure)
    catch
        error:{fixture_worker_failed, client} -> ok
    end,
    receive
        {failed_caller, Caller} -> false = is_process_alive(Caller)
    after 1000 ->
        error(missing_failed_caller)
    end,
    io:put_chars("HTTP comparison and native fixture regressions passed\n").

-spec adapter_failures(binary(), map(), map()) -> ok.
adapter_failures(Pin, Record, Normalized) ->
    lists:foreach(
        fun({Command, Timeout, Expected}) ->
            {different, [{"report.json", Report}, {"erlang.json", Normalized}]} =
                anthropic_http_comparison:comparison(Pin, fun() -> Record end, fun() ->
                    anthropic_http_comparison:run_adapter("/bin/sh", ["-c", Command], Timeout)
                end),
            #{<<"reference_pin">> := Pin, <<"stage">> := <<"reference">>, <<"failure">> := Expected} =
                Report,
            nomatch = binary:match(
                iolist_to_binary(anthropic_inventory:encode(Report)), <<"fixture-secret">>
            )
        end,
        [
            {"printf fixture-secret; exit 7", 1000, #{
                <<"reason">> => <<"adapter_exit">>, <<"exit_status">> => 7
            }},
            {"printf fixture-secret", 1000, #{<<"reason">> => <<"malformed_adapter_output">>}},
            {"exec sleep 3", 100, #{<<"reason">> => <<"adapter_timeout">>}}
        ]
    ),
    {different, [
        {"report.json", _}, {"erlang.json", Normalized}, {"python-fixture.json", Exchange}
    ]} =
        anthropic_http_comparison:comparison(Pin, fun() -> Record end, fun() ->
            anthropic_http_comparison:with_peer(fun(URL) ->
                200 = fixture_call(URL),
                anthropic_http_comparison:run_adapter("/bin/sh", ["-c", "exit 7"], 1000)
            end)
        end),
    #{<<"request">> := #{<<"method">> := <<"POST">>}, <<"fixture_sent">> := #{<<"status">> := 200}} =
        Exchange,
    ok.

-spec comparison_coverage(map(), map(), binary()) -> ok.
comparison_coverage(Record, Wire, Pin) ->
    Observed = Wire#{<<"metadata">> => <<"observed">>, <<"status">> => 200},
    Reference = Record#{
        <<"producer">> := #{
            <<"sdk">> => <<"python">>,
            <<"revision">> => Pin,
            <<"source_sha256">> => binary:copy(<<"d">>, 64)
        },
        <<"client_response">> := Observed
    },
    #{
        <<"matched">> := Matched,
        <<"mismatches">> := [],
        <<"unsupported">> := [
            #{
                <<"section">> := <<"client_response">>,
                <<"left">> := <<"unsupported">>,
                <<"right">> := <<"observed">>
            },
            #{<<"section">> := <<"sdk_cleanup">>}
        ]
    } = anthropic_http_comparison:compare(Record, Reference),
    true = lists:member(<<"fixture_sent">>, Matched),
    false = lists:member(<<"client_response">>, Matched),
    [<<"parsed">>] = mismatches(Record, Reference#{<<"parsed">> := #{}}),
    [<<"lifecycle">>] = mismatches(Record, Reference#{
        <<"lifecycle">> := (maps:get(<<"lifecycle">>, Record))#{<<"fixture_down">> := false}
    }),
    [<<"client_response">>] = mismatches(
        Reference,
        Reference#{<<"client_response">> := Observed#{<<"status">> := 201}}
    ),
    [<<"client_response">>] = mismatches(
        Reference,
        Reference#{<<"client_response">> := Observed#{<<"headers">> := []}}
    ),
    ok.

-spec mismatches(map(), map()) -> [binary()].
mismatches(Left, Right) ->
    maps:get(<<"mismatches">>, anthropic_http_comparison:compare(Left, Right)).

-spec pair(binary(), binary()) -> map().
pair(Name, Value) ->
    #{<<"name">> => Name, <<"value">> => Value}.

-spec fixture_call(string()) -> integer().
fixture_call(URL) ->
    fixture_call(URL, [{"x-api-key", "fixture-key"}]).

-spec bearer_fixture() -> ok.
bearer_fixture() ->
    {200, #{<<"request">> := #{<<"headers">> := Captured}}} =
        anthropic_http_comparison:with_peer(fun(URL) ->
            fixture_call(URL, [{"authorization", "Bearer fixture-key"}])
        end),
    [#{<<"name">> := <<"authorization">>, <<"marker">> := <<"fixture_valid">>} = Marker] =
        [Header || #{<<"name">> := <<"authorization">>} = Header <- Captured],
    false = maps:is_key(<<"value">>, Marker),
    ok.

-spec fixture_call(string(), [{string(), string()}]) -> integer().
fixture_call(URL, Headers) ->
    {ok, _} = application:ensure_all_started(inets),
    {ok, {{_, Status, _}, _, _}} = httpc:request(
        post,
        {URL ++ "/v1/messages", Headers, "application/json", "{}"},
        [{timeout, 3000}],
        []
    ),
    Status.

-spec invalid(fun(() -> term())) -> ok.
invalid(Fun) ->
    try Fun() of
        _ -> error(expected_invalid_trace)
    catch
        error:{badmatch, _} -> ok;
        error:function_clause -> ok
    end.
