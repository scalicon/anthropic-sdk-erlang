%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_messages_batches_SUITE).

-moduledoc """
Common Test suite for `anthropic_client_messages_batches`.

The requests go to a local `anthropic_https_fixture` that answers with a canned
HTTP response, as in `anthropic_client_messages_SUITE`. `results/2` makes two
requests (the batch, then its `results_url`), so the `results_*` cases give the
server one response per request, in order.

Cases:
  `create` - a 200 answer gives the new batch.
  `retrieve` - a 200 answer gives the batch.
  `list` - a 200 answer gives the page of batches.
  `cancel` - a 200 answer gives the canceling batch.
  `delete` - a 200 answer gives the deleted batch.
  `results_ended` - the JSON Lines results file gives one map per request.
  `results_canceled` - the results of a canceled batch, not in request order.
  `results_in_progress` - a batch without `results_url` gives `{error, _}`.
  `retrieve_not_found` - a 404 gives `{http_error, ...}`.
  `missing_requests` - `create/2` without requests gives `{error, _}`.
  `empty_id` - every function that takes an id gives `{error, _}` for `<<>>`.
""".

-export([
    all/0,
    cancel/1,
    create/1,
    strict_create/1,
    strict_members/1,
    strict_list/1,
    strict_results_jsonl/1,
    delete/1,
    empty_id/1,
    end_per_suite/1,
    end_per_testcase/2,
    init_per_suite/1,
    init_per_testcase/2,
    list/1,
    missing_requests/1,
    results_canceled/1,
    results_ended/1,
    results_in_progress/1,
    results_cross_origin/1,
    path_segments/1,
    invalid_path/1,
    results_template/1,
    invalid_results_template/1,
    retrieve/1,
    retrieve_not_found/1
]).

all() ->
    [
        create,
        strict_create,
        strict_members,
        strict_list,
        strict_results_jsonl,
        retrieve,
        list,
        cancel,
        delete,
        results_ended,
        results_canceled,
        results_in_progress,
        results_cross_origin,
        retrieve_not_found,
        missing_requests,
        empty_id,
        path_segments,
        invalid_path,
        results_template,
        invalid_results_template
    ].

init_per_suite(Config) ->
    {ok, _} = application:ensure_all_started(anthropic),
    Config.

end_per_suite(_) ->
    ok.

init_per_testcase(Case, Config) when Case =:= path_segments; Case =:= invalid_path ->
    start(response(retrieve), Config);
init_per_testcase(strict_create, Config) ->
    Reply = json_response(#{id => <<"incomplete_batch">>}),
    start([Reply, Reply], Config);
init_per_testcase(strict_members, Config) ->
    Reply = json_response(#{id => <<"incomplete_batch">>}),
    start(lists:duplicate(7, Reply), Config);
init_per_testcase(strict_list, Config) ->
    Good = json_response(#{data => []}),
    Bad = json_response(#{data => [#{id => <<"incomplete_batch">>}]}),
    start([Good, Bad, Bad], Config);
init_per_testcase(strict_results_jsonl, Config) ->
    start(
        [
            json_response((batch_a_ended())#{<<"results_url">> => <<"files/{message_batch_id}">>}),
            {200, [{content_type, "application/binary"}], <<"{\"custom_id\":\"fixture\"}\n">>}
        ],
        Config
    );
init_per_testcase(results_template, Config) ->
    start(
        [
            json_response(#{results_url => <<"files/{message_batch_id}?id={message_batch_id}">>}),
            {200, [{content_type, "application/binary"}], <<"{\"custom_id\":\"fixture\"}\n">>}
        ],
        Config
    );
init_per_testcase(invalid_results_template, Config) ->
    start(json_response(#{results_url => <<"files/../{message_batch_id}">>}), Config);
init_per_testcase(Case, Config) ->
    start(response(Case), Config).

end_per_testcase(_, Config) ->
    anthropic_https_fixture:stop(proplists:get_value(server, Config)).

%% ===================
%% Cases
%% ===================

-doc "a 200 answer gives the new batch.".
create(Config) ->
    {ok, #{
        <<"id">> := <<"msgbatch_01Q7rXk2WmNa9TfBv3LcYpHd">>,
        <<"type">> := <<"message_batch">>,
        <<"processing_status">> := <<"in_progress">>,
        <<"request_counts">> := #{<<"processing">> := 2},
        <<"results_url">> := null
    }} = anthropic_client_messages_batches:create(client(Config), #{requests => requests()}).

-doc "Stable and beta batch creation validate incomplete server replies against their own models.".
-spec strict_create(list()) -> ok.
strict_create(Config) ->
    Client = client(Config),
    try
        {ok, Strict} = anthropic_client:copy(Client, #{strict_response_validation => true}),
        Params = #{requests => requests()},
        {error, {response_validation, {model_error, #{descriptor := <<"MessageBatch">>}}}} =
            anthropic_client_messages_batches:create(Strict, Params),
        {error, {response_validation, {model_error, #{descriptor := <<"BetaMessageBatch">>}}}} =
            anthropic_client_beta_messages_batches:create(Strict, Params),
        ok
    after
        ok = anthropic_client:close(Client)
    end.

-doc "Buffered stable calls and beta member calls reject malformed batches with namespace-specific models.".
-spec strict_members(list()) -> ok.
strict_members(Config) ->
    Client = client(Config),
    try
        {ok, Strict} = anthropic_client:copy(Client, #{strict_response_validation => true}),
        Id = batch_a_id(),
        Params = #{message_batch_id => Id},
        {error, {response_validation, {model_error, #{descriptor := <<"MessageBatch">>}}}} =
            anthropic_client_messages_batches:retrieve(Strict, Id),
        {error, {response_validation, {model_error, #{descriptor := <<"MessageBatch">>}}}} =
            anthropic_client_messages_batches:cancel(Strict, Id),
        {error, {response_validation, {model_error, #{descriptor := <<"DeletedMessageBatch">>}}}} =
            anthropic_client_messages_batches:delete(Strict, Id),
        {error, {response_validation, {model_error, #{descriptor := <<"BetaMessageBatch">>}}}} =
            anthropic_client_beta_messages_batches:retrieve(Strict, Params),
        {error, {response_validation, {model_error, #{descriptor := <<"BetaMessageBatch">>}}}} =
            anthropic_client_beta_messages_batches:cancel(Strict, Params),
        {error,
            {response_validation, {model_error, #{descriptor := <<"BetaDeletedMessageBatch">>}}}} =
            anthropic_client_beta_messages_batches:delete(Strict, Params),
        {error, {response_validation, {model_error, #{descriptor := <<"BetaMessageBatch">>}}}} =
            anthropic_client_beta_messages_batches:results(Strict, Params),
        ok
    after
        ok = anthropic_client:close(Client)
    end.

-doc "Strict list accepts omitted cursors and checks malformed items in buffered and Page modes.".
-spec strict_list(list()) -> ok.
strict_list(Config) ->
    Client = client(Config),
    try
        {ok, Strict} = anthropic_client:copy(Client, #{strict_response_validation => true}),
        {ok, #{<<"data">> := []}} = anthropic_client_messages_batches:list(Strict),
        {error, {response_validation, {model_error, #{descriptor := <<"Messages.BatchPage">>}}}} =
            anthropic_client_messages_batches:list(Strict),
        {error,
            {page_error, #{
                reason :=
                    {dispatch,
                        {response_validation,
                            {model_error, #{descriptor := <<"Beta.Messages.BatchPage">>}}}}
            }}} = anthropic_client_beta_messages_batches:list(Strict, #{}, #{mode => page}),
        ok
    after
        ok = anthropic_client:close(Client)
    end.

-doc "A strict Client validates the lookup and keeps JSONL records with missing model fields.".
-spec strict_results_jsonl(list()) -> ok.
strict_results_jsonl(Config) ->
    Client = client(Config),
    try
        {ok, Strict} = anthropic_client:copy(Client, #{strict_response_validation => true}),
        {ok, [#{<<"custom_id">> := <<"fixture">>}]} =
            anthropic_client_messages_batches:results(Strict, batch_a_id(), #{}),
        ok
    after
        ok = anthropic_client:close(Client)
    end.

-doc "a 200 answer gives the batch.".
retrieve(Config) ->
    {ok, #{
        <<"id">> := <<"msgbatch_01Q7rXk2WmNa9TfBv3LcYpHd">>,
        <<"processing_status">> := <<"in_progress">>
    }} =
        anthropic_client_messages_batches:retrieve(client(Config), batch_a_id()).

%% Newest first: batch B was created after batch A.
-doc "a 200 answer gives the page of batches.".
list(Config) ->
    {ok, #{
        <<"data">> := [
            #{<<"id">> := <<"msgbatch_01Z8sMw4KhRe6JdUq2VnTgCx">>},
            #{<<"id">> := <<"msgbatch_01Q7rXk2WmNa9TfBv3LcYpHd">>}
        ],
        <<"has_more">> := false,
        <<"first_id">> := <<"msgbatch_01Z8sMw4KhRe6JdUq2VnTgCx">>,
        <<"last_id">> := <<"msgbatch_01Q7rXk2WmNa9TfBv3LcYpHd">>
    }} = anthropic_client_messages_batches:list(client(Config), #{limit => 2}).

-doc "a 200 answer gives the canceling batch.".
cancel(Config) ->
    {ok, #{
        <<"processing_status">> := <<"canceling">>,
        <<"cancel_initiated_at">> := <<"2026-11-15T11:19:01.717573+00:00">>
    }} =
        anthropic_client_messages_batches:cancel(client(Config), batch_b_id()).

-doc "a 200 answer gives the deleted batch.".
delete(Config) ->
    {ok, #{
        <<"id">> := <<"msgbatch_01Q7rXk2WmNa9TfBv3LcYpHd">>,
        <<"type">> := <<"message_batch_deleted">>
    }} =
        anthropic_client_messages_batches:delete(client(Config), batch_a_id()).

%% Each line of the results file is one map, in the order of the file.
-doc "the JSON Lines results file gives one map per request.".
results_ended(Config) ->
    {ok, [
        #{
            <<"custom_id">> := <<"my-first-request">>,
            <<"result">> := #{
                <<"type">> := <<"succeeded">>,
                <<"message">> := #{
                    <<"content">> := [
                        #{
                            <<"text">> :=
                                <<"Hello! 👋 Nice to meet you. How can I help you today?"/utf8>>
                        }
                    ]
                }
            }
        },
        #{
            <<"custom_id">> := <<"my-second-request">>,
            <<"result">> := #{
                <<"type">> := <<"errored">>,
                <<"error">> := #{
                    <<"error">> := #{
                        <<"type">> := <<"invalid_request_error">>,
                        <<"message">> := <<"max_tokens: Field required">>
                    }
                }
            }
        }
    ]} = anthropic_client_messages_batches:results(client(Config), batch_a_id()).

%% Both requests of batch B were canceled before they ran; the file lists them in another order.
-doc "Decode canceled batch results delimited by CR, including the final line without a terminator.".
results_canceled(Config) ->
    {ok, [
        #{<<"custom_id">> := <<"req-2">>, <<"result">> := #{<<"type">> := <<"canceled">>}},
        #{<<"custom_id">> := <<"req-1">>, <<"result">> := #{<<"type">> := <<"canceled">>}}
    ]} = anthropic_client_messages_batches:results(client(Config), batch_b_id()).

%% The batch has no `results_url` yet, so nothing is downloaded.
-doc "a batch without `results_url` gives `{error, _}`.".
results_in_progress(Config) ->
    {error, <<"No results_url for the given batch; has it finished processing? in_progress">>} =
        anthropic_client_messages_batches:results(client(Config), batch_a_id()).

-doc "Reject a cross-origin results URL after the batch lookup, before downloading.".
results_cross_origin(Config) ->
    {error, {invalid_option, path}} =
        anthropic_client_messages_batches:results(client(Config), batch_a_id()),
    [#{method := "GET"}] =
        anthropic_https_fixture:requests(proplists:get_value(server, Config)).

%% Retrieving batch A after it was deleted.
-doc "a 404 gives `{http_error, ...}`.".
retrieve_not_found(Config) ->
    {error,
        {http_error, #{
            status := 404,
            request_id := "req_011CaBAaT5qNs6PuW8yZrBmH",
            body := #{
                <<"error">> := #{
                    <<"type">> := <<"not_found_error">>,
                    <<"message">> :=
                        <<"Message Batch `msgbatch_01Q7rXk2WmNa9TfBv3LcYpHd` not found.">>
                }
            }
        }}} = anthropic_client_messages_batches:retrieve(client(Config), batch_a_id()).

-doc "`create/2` without requests gives `{error, _}`.".
missing_requests(Config) ->
    lists:foreach(
        fun(Params) ->
            {error, _} = anthropic_client_messages_batches:create(client(Config), Params),
            ok
        end,
        [#{}, #{requests => []}]
    ),
    [] = anthropic_https_fixture:requests(proplists:get_value(server, Config)).

-doc "every function that takes an id gives `{error, _}` for `<<>>`.".
empty_id(Config) ->
    lists:foreach(
        fun(Fun) ->
            {error, _} = anthropic_client_messages_batches:Fun(client(Config), <<>>),
            ok
        end,
        [retrieve, delete, cancel, results]
    ).

-doc "Observe one encoded ID segment in GET, DELETE and POST on the public API.".
-spec path_segments(list()) -> ok.
path_segments(Config) ->
    Client = client(Config),
    ID = <<"é/%:@?&="/utf8>>,
    {ok, _} = anthropic_client_messages_batches:retrieve(Client, ID),
    {ok, _} = anthropic_client_messages_batches:delete(Client, ID),
    {ok, _} = anthropic_client_messages_batches:cancel(Client, ID),
    Target = "/v1/messages/batches/%C3%A9%2F%25:@%3F&=",
    Cancel = Target ++ "/cancel",
    [
        #{uri := Target, method := "GET"},
        #{uri := Target, method := "DELETE"},
        #{uri := Cancel, method := "POST"}
    ] =
        anthropic_https_fixture:requests(proplists:get_value(server, Config)),
    ok.

-doc "Reject unsafe IDs at all four public entrypoints before any wire request.".
-spec invalid_path(list()) -> ok.
invalid_path(Config) ->
    Client = client(Config),
    lists:foreach(
        fun(ID) ->
            lists:foreach(
                fun(Fun) ->
                    {error, {invalid_option, path}} =
                        anthropic_client_messages_batches:Fun(Client, ID)
                end,
                [retrieve, delete, cancel, results]
            )
        end,
        [<<".">>, <<"..;param">>, <<";empty">>, <<255>>]
    ),
    [] = anthropic_https_fixture:requests(proplists:get_value(server, Config)),
    ok.

-doc "Interpolate a returned path and query template while preserving the client base path.".
-spec results_template(list()) -> ok.
results_template(Config) ->
    #{base_url := Base} = anthropic_client:config(client(Config)),
    {ok, View} = anthropic_client:copy(client(Config), #{base_url => Base ++ "/prefix"}),
    {ok, [#{<<"custom_id">> := <<"fixture">>}]} =
        anthropic_client_messages_batches:results(View, <<"x/y&z">>),
    [#{uri := "/prefix/v1/messages/batches/x%2Fy&z"}, #{uri := "/prefix/files/x%2Fy&z?id=x/y%26z"}] =
        anthropic_https_fixture:requests(proplists:get_value(server, Config)),
    ok.

-doc "Reject a returned template with an unsafe segment after lookup and before the results GET.".
-spec invalid_results_template(list()) -> ok.
invalid_results_template(Config) ->
    {error, {invalid_option, path}} =
        anthropic_client_messages_batches:results(client(Config), batch_a_id()),
    [#{method := "GET"}] = anthropic_https_fixture:requests(proplists:get_value(server, Config)),
    ok.

%% ===================
%% Helpers
%% ===================

certs_dir() ->
    filename:join(filename:dirname(code:which(?MODULE)), "anthropic_https_SUITE_data").

start(Response, Config) ->
    {ok, Server, Port} = anthropic_https_fixture:start_response(certs_dir(), Response),
    {ok, Client} = anthropic_client:new(#{
        api_key => "sk-ant-test",
        base_url => "https://127.0.0.1:" ++ integer_to_list(Port),
        cacertfile => filename:join(certs_dir(), "ca.pem")
    }),
    [{server, Server}, {client, Client} | Config].

client(Config) ->
    proplists:get_value(client, Config).

batch_a_id() ->
    <<"msgbatch_01Q7rXk2WmNa9TfBv3LcYpHd">>.

batch_b_id() ->
    <<"msgbatch_01Z8sMw4KhRe6JdUq2VnTgCx">>.

%% The requests of batch A. The second has no `max_tokens`: the batch accepts
%% it and the request ends as `errored`.
requests() ->
    [
        #{
            custom_id => <<"my-first-request">>,
            params => #{
                model => <<"claude-haiku-4-5-20251001">>,
                max_tokens => 64,
                messages => [#{role => <<"user">>, content => <<"Hello, world">>}]
            }
        },
        #{
            custom_id => <<"my-second-request">>,
            params => #{
                model => <<"claude-haiku-4-5-20251001">>,
                messages => [#{role => <<"user">>, content => <<"Hi again, friend">>}]
            }
        }
    ].

%% Canned answer {Code, Headers, Body} for each case. Cases that never reach
%% the server (`missing_requests`, `empty_id`) get a harmless empty object.
response(create) ->
    json_response(batch_a_in_progress());
response(retrieve) ->
    json_response("req_011CaB8yR3nLq4MsU6wXoZjF", batch_a_in_progress());
response(results_in_progress) ->
    json_response("req_011CaB8yR3nLq4MsU6wXoZjF", batch_a_in_progress());
response(results_cross_origin) ->
    json_response("req_fixture", (batch_a_ended())#{
        <<"results_url">> => <<"http://127.0.0.1:1/results">>
    });
response(results_ended) ->
    [
        json_response("req_011CaB8yR3nLq4MsU6wXoZjF", batch_a_ended()),
        results_response(
            "req_011CaB9zS4pMr5NtV7xYqAkG", batch_a_id(), batch_a_results(), <<"\r\n">>
        )
    ];
response(results_canceled) ->
    [
        json_response("req_011CaB8yR3nLq4MsU6wXoZjF", batch_b_ended()),
        results_response("req_011CaB9zS4pMr5NtV7xYqAkG", batch_b_id(), batch_b_results(), <<"\r">>)
    ];
response(list) ->
    json_response(#{
        <<"data">> => [batch_b_canceling(), batch_a_in_progress()],
        <<"has_more">> => false,
        <<"first_id">> => batch_b_id(),
        <<"last_id">> => batch_a_id()
    });
response(cancel) ->
    json_response(batch_b_canceling());
response(delete) ->
    json_response(#{<<"id">> => batch_a_id(), <<"type">> => <<"message_batch_deleted">>});
response(retrieve_not_found) ->
    {404,
        [
            {content_type, "application/json"},
            {"request-id", "req_011CaBAaT5qNs6PuW8yZrBmH"}
            | api_headers()
        ],
        json(#{
            <<"type">> => <<"error">>,
            <<"error">> => #{
                <<"type">> => <<"not_found_error">>,
                <<"message">> => <<"Message Batch `msgbatch_01Q7rXk2WmNa9TfBv3LcYpHd` not found.">>
            },
            <<"request_id">> => <<"req_011CaBAaT5qNs6PuW8yZrBmH">>
        })};
response(_) ->
    json_response(#{}).

%% The run recorded the `request-id` of the retrieve, results and 404 answers
%% only; the other answers are sent without one.
json_response(Term) ->
    {200, [{content_type, "application/json"} | api_headers()], json(Term)}.

json_response(RequestId, Term) ->
    {200, [{content_type, "application/json"}, {"request-id", RequestId} | api_headers()],
        json(Term)}.

%% The results file is sent as an `application/x-jsonl` attachment.
results_response(RequestId, BatchId, Lines, Separator) ->
    {200,
        [
            {content_type, "application/x-jsonl"},
            {"content-disposition",
                "attachment; filename*=utf-8''" ++ binary_to_list(BatchId) ++ "_results.jsonl"},
            {"request-id", RequestId}
            | api_headers()
        ],
        iolist_to_binary(lists:join(Separator, [json(Line) || Line <- Lines]))}.

json(Term) ->
    iolist_to_binary(json:encode(Term)).

%% Headers of a real /v1/messages/batches answer. `connection` and
%% `content-length` are left to httpd; organization and workspace ids are dummies.
api_headers() ->
    [
        {"date", "Sun, 15 Nov 2026 11:21:07 GMT"},
        {"strict-transport-security", "max-age=31536000; includeSubDomains; preload"},
        {"anthropic-organization-id", "00000000-0000-0000-0000-000000000000"},
        {"anthropic-workspace-id", "wrkspc_00000000000000000000000000"},
        {"cache-control", "private, no-store"},
        {"server", "cloudflare"},
        {"vary", "Accept-Encoding"},
        {"content-security-policy", "default-src 'none'; frame-ancestors 'none'"},
        {"server-timing", "x-originResponse;dur=93"},
        {"cf-cache-status", "DYNAMIC"},
        {"x-robots-tag", "none"},
        {"cf-ray", "a5b0c1d2e3f40516-SOF"}
    ].

%% Batch A as `create/2`, `retrieve/2` and `list/2` returned it while it ran.
batch_a_in_progress() ->
    #{
        <<"id">> => <<"msgbatch_01Q7rXk2WmNa9TfBv3LcYpHd">>,
        <<"type">> => <<"message_batch">>,
        <<"processing_status">> => <<"in_progress">>,
        <<"request_counts">> => #{
            <<"processing">> => 2,
            <<"succeeded">> => 0,
            <<"errored">> => 0,
            <<"canceled">> => 0,
            <<"expired">> => 0
        },
        <<"ended_at">> => null,
        <<"created_at">> => <<"2026-11-15T11:19:00.212387+00:00">>,
        <<"expires_at">> => <<"2026-11-16T11:19:00.212387+00:00">>,
        <<"archived_at">> => null,
        <<"cancel_initiated_at">> => null,
        <<"results_url">> => null
    }.

%% The API gives an absolute `results_url` on its own host; the path alone
%% keeps the download on the local server.
batch_a_ended() ->
    #{
        <<"id">> => <<"msgbatch_01Q7rXk2WmNa9TfBv3LcYpHd">>,
        <<"type">> => <<"message_batch">>,
        <<"processing_status">> => <<"ended">>,
        <<"request_counts">> => #{
            <<"processing">> => 0,
            <<"succeeded">> => 1,
            <<"errored">> => 1,
            <<"canceled">> => 0,
            <<"expired">> => 0
        },
        <<"ended_at">> => <<"2026-11-15T11:20:56.807110+00:00">>,
        <<"created_at">> => <<"2026-11-15T11:19:00.212387+00:00">>,
        <<"expires_at">> => <<"2026-11-16T11:19:00.212387+00:00">>,
        <<"archived_at">> => null,
        <<"cancel_initiated_at">> => null,
        <<"results_url">> =>
            <<"/v1/messages/batches/msgbatch_01Q7rXk2WmNa9TfBv3LcYpHd/results">>
    }.

%% Batch B as `cancel/2` and `list/2` returned it.
batch_b_canceling() ->
    #{
        <<"id">> => <<"msgbatch_01Z8sMw4KhRe6JdUq2VnTgCx">>,
        <<"type">> => <<"message_batch">>,
        <<"processing_status">> => <<"canceling">>,
        <<"request_counts">> => #{
            <<"processing">> => 2,
            <<"succeeded">> => 0,
            <<"errored">> => 0,
            <<"canceled">> => 0,
            <<"expired">> => 0
        },
        <<"ended_at">> => null,
        <<"created_at">> => <<"2026-11-15T11:19:01.060607+00:00">>,
        <<"expires_at">> => <<"2026-11-16T11:19:01.060607+00:00">>,
        <<"archived_at">> => null,
        <<"cancel_initiated_at">> => <<"2026-11-15T11:19:01.717573+00:00">>,
        <<"results_url">> => null
    }.

batch_b_ended() ->
    #{
        <<"id">> => <<"msgbatch_01Z8sMw4KhRe6JdUq2VnTgCx">>,
        <<"type">> => <<"message_batch">>,
        <<"processing_status">> => <<"ended">>,
        <<"request_counts">> => #{
            <<"processing">> => 0,
            <<"succeeded">> => 0,
            <<"errored">> => 0,
            <<"canceled">> => 2,
            <<"expired">> => 0
        },
        <<"ended_at">> => <<"2026-11-15T11:19:16.864395+00:00">>,
        <<"created_at">> => <<"2026-11-15T11:19:01.060607+00:00">>,
        <<"expires_at">> => <<"2026-11-16T11:19:01.060607+00:00">>,
        <<"archived_at">> => null,
        <<"cancel_initiated_at">> => <<"2026-11-15T11:19:01.717573+00:00">>,
        <<"results_url">> =>
            <<"/v1/messages/batches/msgbatch_01Z8sMw4KhRe6JdUq2VnTgCx/results">>
    }.

%% Lines of the results file of batch A.
batch_a_results() ->
    [
        #{
            <<"custom_id">> => <<"my-first-request">>,
            <<"result">> => #{
                <<"type">> => <<"succeeded">>,
                <<"message">> => #{
                    <<"model">> => <<"claude-haiku-4-5-20251001">>,
                    <<"id">> => <<"msg_011CaB7xQ9mKp2LrT5vWnYhE">>,
                    <<"type">> => <<"message">>,
                    <<"role">> => <<"assistant">>,
                    <<"content">> => [
                        #{
                            <<"type">> => <<"text">>,
                            <<"text">> =>
                                <<"Hello! 👋 Nice to meet you. How can I help you today?"/utf8>>
                        }
                    ],
                    <<"container">> => null,
                    <<"stop_reason">> => <<"end_turn">>,
                    <<"stop_sequence">> => null,
                    <<"stop_details">> => null,
                    <<"usage">> => #{
                        <<"input_tokens">> => 10,
                        <<"cache_creation_input_tokens">> => 0,
                        <<"cache_read_input_tokens">> => 0,
                        <<"cache_creation">> => #{
                            <<"ephemeral_5m_input_tokens">> => 0,
                            <<"ephemeral_1h_input_tokens">> => 0
                        },
                        <<"output_tokens">> => 21,
                        <<"service_tier">> => <<"batch">>,
                        <<"inference_geo">> => <<"not_available">>,
                        <<"speed">> => <<"standard">>
                    },
                    <<"diagnostics">> => null
                }
            }
        },
        #{
            <<"custom_id">> => <<"my-second-request">>,
            <<"result">> => #{
                <<"type">> => <<"errored">>,
                <<"error">> => #{
                    <<"type">> => <<"error">>,
                    <<"error">> => #{
                        <<"type">> => <<"invalid_request_error">>,
                        <<"message">> => <<"max_tokens: Field required">>,
                        <<"details">> => null
                    },
                    <<"request_id">> => null
                }
            }
        }
    ].

%% Lines of the results file of batch B.
batch_b_results() ->
    [
        #{<<"custom_id">> => <<"req-2">>, <<"result">> => #{<<"type">> => <<"canceled">>}},
        #{<<"custom_id">> => <<"req-1">>, <<"result">> => #{<<"type">> => <<"canceled">>}}
    ].
