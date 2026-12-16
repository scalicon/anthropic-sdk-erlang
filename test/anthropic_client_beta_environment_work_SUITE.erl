%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_environment_work_SUITE).

-moduledoc "Verify work queue polling against real loopback responses with fixture credentials.".

-export([
    all/0,
    poll_null_and_work/1,
    poller_ack_and_stop/1,
    owner_death_during_ack/1,
    retry_rejected_ack/1,
    retry_unauthorized_ack/1,
    stop_auth_fallback/1,
    empty_poll_pacing/1,
    strict_environment_response/1,
    strict_work_stats/1
]).
-export([log/2]).

-doc "List the work queue wire cases.".
-spec all() ->
    [
        poll_null_and_work
        | poller_ack_and_stop
        | owner_death_during_ack
        | retry_rejected_ack
        | retry_unauthorized_ack
        | stop_auth_fallback
        | empty_poll_pacing
        | strict_environment_response
        | strict_work_stats,
        ...
    ].
all() ->
    [
        poll_null_and_work,
        poller_ack_and_stop,
        owner_death_during_ack,
        retry_rejected_ack,
        retry_unauthorized_ack,
        stop_auth_fallback,
        empty_poll_pacing,
        strict_environment_response,
        strict_work_stats
    ].

-doc "Strict work responses use distinct stats and poll models and accept an empty queue.".
-spec strict_work_stats(list()) -> ok.
strict_work_stats(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Path = <<"/v1/environments/env_fixture/work/stats">>,
    Poll = <<"/v1/environments/env_fixture/work/poll">>,
    Bad = #{<<"id">> => <<"work_fixture">>},
    Token = <<"fixture-auth">>,
    Reply = work_reply(<<"GET">>, Token, Bad),
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        routes => #{Path => [Reply], Poll => [work_reply(<<"GET">>, Token, null), Reply]}
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)),
            auth_token => binary_to_list(Token),
            max_retries => 0,
            strict_response_validation => true
        }),
        try
            {error,
                {response_validation,
                    {model_error, #{descriptor := <<"BetaSelfHostedWorkQueueStats">>}}}} =
                anthropic_client_beta_environments_work:stats(Client, #{
                    environment_id => <<"env_fixture">>
                }),
            Params = #{environment_id => <<"env_fixture">>},
            {ok, null} = anthropic_client_beta_environments_work:poll(Client, Params),
            {error, {response_validation, {model_error, #{descriptor := <<"BetaSelfHostedWork">>}}}} =
                anthropic_client_beta_environments_work:poll(Client, Params, #{
                    mode => with_metadata
                }),
            anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "A copied Client validates the environment response before returning a parsed value or metadata.".
-spec strict_environment_response(list()) -> ok.
strict_environment_response(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Path = <<"/v1/environments/env_fixture">>,
    Bad = #{<<"id">> => <<"env_fixture">>},
    Reply = #{
        expect => #{method => <<"GET">>, body => <<>>},
        response => #{
            status => 200,
            headers => #{<<"content-type">> => <<"application/json">>},
            body => iolist_to_binary(json:encode(Bad))
        }
    },
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true, routes => #{Path => [Reply, Reply, Reply]}
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)),
            api_key => "fixture",
            max_retries => 0
        }),
        try
            Params = #{environment_id => <<"env_fixture">>},
            {ok, Bad} = anthropic_client_beta_environments:retrieve(Client, Params),
            {ok, Strict} = anthropic_client:copy(Client, #{strict_response_validation => true}),
            {ok, Inherited} = anthropic_client:copy(Strict, #{}),
            {error, {response_validation, _}} =
                anthropic_client_beta_environments:retrieve(Strict, Params),
            {error, {response_validation, _}} =
                anthropic_client_beta_environments:retrieve(Inherited, Params, #{
                    mode => with_metadata
                }),
            anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Pace an empty non-draining poll and reuse its generated worker ID until the item is acknowledged.".
-spec empty_poll_pacing(list()) -> ok.
empty_poll_pacing(_) ->
    with_poll_log(fun assert_empty_pacing/0).

-doc "Verify real loopback poll timing and the sanitized idle and claim reports.".
-spec assert_empty_pacing() -> ok.
assert_empty_pacing() ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Base = <<"/v1/environments/env_fixture/work">>,
    Poll = <<Base/binary, "/poll">>,
    Ack = <<Base/binary, "/item/ack">>,
    Token = <<"fixture-env-token">>,
    Item = #{<<"id">> => <<"item">>, <<"environment_id">> => <<"env_fixture">>},
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        observer => self(),
        routes => #{
            Poll => [work_reply(<<"GET">>, Token, null), work_reply(<<"GET">>, Token, Item)],
            Ack => [work_reply(<<"POST">>, Token, #{})]
        }
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)),
            api_key => "fixture",
            max_retries => 0
        }),
        try
            {ok, Cursor} = anthropic_client_beta_environments_work:poller(
                Client,
                #{environment_id => <<"env_fixture">>, environment_key => Token, worker_id => <<>>},
                #{auto_stop => false}
            ),
            try
                Start = erlang:monotonic_time(millisecond),
                {ok, Item} = anthropic_environment_poller:next(Cursor),
                true = erlang:monotonic_time(millisecond) - Start >= 1000,
                Worker = poll_worker_id(Poll),
                Worker = poll_worker_id(Poll),
                {ok, Host} = inet:gethostname(),
                Size = length(Host),
                <<Name:Size/binary, "-", Suffix:12/binary>> = Worker,
                Name = list_to_binary(Host),
                <<_:48>> = binary:decode_hex(Suffix),
                receive
                    {fixture_request, _, #{path := Ack}} -> ok
                after 1000 -> ct:fail(missing_ack)
                end,
                ok = expect_poll_log(#{event => queue_idle}),
                ok = expect_poll_log(#{event => work_claimed}),
                ok = anthropic_https_fixture:assert_complete(Fixture)
            after
                ok = anthropic_environment_poller:close(Cursor)
            end
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Read the actual generated ID from a captured poll request.".
-spec poll_worker_id(binary()) -> binary().
poll_worker_id(Path) ->
    receive
        {fixture_request, _, #{path := Path, headers := #{<<"anthropic-worker-id">> := Worker}}} ->
            Worker
    after 1000 ->
        ct:fail(missing_poll_worker_id)
    end.

-doc "Retry a rejected item token with the environment token and disable force on the fallback.".
-spec stop_auth_fallback(list()) -> ok.
stop_auth_fallback(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    Prefix = <<"/v1/environments/env_fixture/work">>,
    Token = <<"fixture-env-token">>,
    ItemToken = <<"fixture-item-token">>,
    Secret = base64:encode(
        <<"{\"sessions_token\":\"fixture-item-token\"}">>,
        #{mode => urlsafe, padding => false}
    ),
    Item = #{
        <<"id">> => <<"item">>, <<"environment_id">> => <<"env_fixture">>, <<"secret">> => Secret
    },
    #{expect := First, response := Rejection} = Rejected = work_reply(<<"POST">>, ItemToken, #{}),
    #{expect := Last, response := #{headers := Headers} = Conflict} =
        Fallback =
        work_reply(<<"POST">>, Token, #{}),
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        routes => #{
            <<Prefix/binary, "/poll">> => [work_reply(<<"GET">>, Token, Item)],
            <<Prefix/binary, "/item/ack">> => [work_reply(<<"POST">>, Token, #{})],
            <<Prefix/binary, "/item/stop">> => [
                Rejected#{
                    expect := First#{body => <<"{\"force\":true}">>},
                    response := Rejection#{status := 401}
                },
                Fallback#{
                    expect := Last#{body => <<"{\"force\":false}">>},
                    response := Conflict#{
                        status := 409, headers := Headers#{<<"x-should-retry">> => <<"false">>}
                    }
                }
            ]
        }
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)),
            api_key => "fixture",
            max_retries => 0
        }),
        try
            {ok, Cursor} = anthropic_client_beta_environments_work:poller(
                Client, #{environment_id => <<"env_fixture">>, environment_key => Token}, #{}
            ),
            try
                {ok, Item} = anthropic_environment_poller:next(Cursor),
                ok = anthropic_environment_poller:stop(Cursor)
            after
                ok = anthropic_environment_poller:close(Cursor)
            end,
            ok = anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Re-poll after a retryable failed ACK and deliver only the subsequently acknowledged reservation.".
-spec retry_rejected_ack(list()) -> ok.
retry_rejected_ack(_) ->
    with_poll_log(fun() -> discarded_ack(429) end).

-doc "Treat a 401 from ACK as a failed reservation without treating a poll as unauthorized.".
-spec retry_unauthorized_ack(list()) -> ok.
retry_unauthorized_ack(_) ->
    with_poll_log(fun() -> discarded_ack(401) end).

-doc "Deliver only the second ACKed reservation and never stop the first rejected one.".
-spec discarded_ack(401 | 429) -> ok.
discarded_ack(Status) ->
    {ok, _} = application:ensure_all_started(anthropic),
    Prefix = <<"/v1/environments/env_fixture/work">>,
    Token = <<"fixture-env-token">>,
    First = #{<<"id">> => <<"first">>, <<"environment_id">> => <<"env_fixture">>},
    Second = First#{<<"id">> := <<"second">>},
    #{response := Rejection} = Rejected = work_reply(<<"POST">>, Token, #{}),
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        routes => #{
            <<Prefix/binary, "/poll">> => [
                work_reply(<<"GET">>, Token, First), work_reply(<<"GET">>, Token, Second)
            ],
            <<Prefix/binary, "/first/ack">> => [
                Rejected#{response := Rejection#{status := Status}}
            ],
            <<Prefix/binary, "/second/ack">> => [work_reply(<<"POST">>, Token, #{})],
            <<Prefix/binary, "/second/stop">> => [work_reply(<<"POST">>, Token, #{})]
        }
    }),
    try
        Observer = self(),
        Trace = fun
            (#{work_id := <<"first">>} = Event) ->
                _ = Observer ! {work_trace, Event},
                ok;
            (_) ->
                ok
        end,
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)),
            api_key => "fixture",
            max_retries => 0,
            tracing => Trace
        }),
        try
            {ok, Cursor} = anthropic_client_beta_environments_work:poller(
                Client,
                #{environment_id => <<"env_fixture">>, environment_key => Token},
                #{block_ms => null}
            ),
            try
                {ok, Second} = anthropic_environment_poller:next(Cursor),
                receive
                    {poller_log,
                        #{event := retry, operation := ack, attempt := 1, delay_ms := Delay} =
                            Fields} ->
                        4 = map_size(Fields),
                        true = Delay >= 2000 andalso Delay < 3000,
                        ok
                after 1000 ->
                    ct:fail(missing_ack_retry_log)
                end,
                ok = expect_poll_log(#{event => work_claimed}),
                ok = rejected_trace()
            after
                ok = anthropic_environment_poller:close(Cursor)
            end,
            ok = anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Finish a rejected ACK correlation once without emitting processing or stop events.".
-spec rejected_trace() -> ok.
rejected_trace() ->
    Ref =
        receive
            {work_trace, #{event := work_received, request_id := Id}} -> Id
        after 0 -> ct:fail(no_rejected_work_trace)
        end,
    receive
        {work_trace, #{event := work_ack, request_id := Ref, outcome := error}} -> ok
    after 0 -> ct:fail(no_rejected_ack_trace)
    end,
    receive
        {work_trace, #{event := work_end, request_id := Ref, outcome := error}} -> ok
    after 0 -> ct:fail(no_rejected_end_trace)
    end,
    receive
        {work_trace, Extra} -> ct:fail({unexpected_rejected_trace, Extra})
    after 0 -> ok
    end.

-doc "Collect structured reports from the poller only and restore its original module log level.".
-spec with_poll_log(fun(() -> ok)) -> ok.
with_poll_log(Run) ->
    Name = anthropic_fixture_poll_log,
    Module = anthropic_environment_poller,
    Previous = logger:get_module_level(Module),
    ok = logger:add_handler(Name, ?MODULE, #{level => info, config => #{owner => self()}}),
    try
        ok = logger:set_module_level(Module, info),
        Run()
    after
        ok = logger:remove_handler(Name),
        case Previous of
            [{Module, Level}] -> ok = logger:set_module_level(Module, Level);
            [] -> ok = logger:unset_module_level(Module)
        end
    end.

-doc "Forward only the already-sanitized poller reports to the owning test process.".
-spec log(logger:log_event(), logger:handler_config()) -> ok.
log(
    #{msg := {report, Fields}, meta := #{domain := [anthropic, environment, poller]}},
    #{config := #{owner := Owner}}
) ->
    Owner ! {poller_log, Fields},
    ok;
log(_, _) ->
    ok.

-doc "Require the exact expected report fields, with no external payload attached.".
-spec expect_poll_log(#{event := queue_idle | work_claimed}) -> ok.
expect_poll_log(Expected) ->
    receive
        {poller_log, Expected} -> ok
    after 1000 ->
        ct:fail({missing_poller_report, Expected})
    end.

-doc "Stop an acknowledged reservation when its owner dies before the item can be handed off.".
-spec owner_death_during_ack(list()) -> ok.
owner_death_during_ack(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Prefix = <<"/v1/environments/env_fixture/work">>,
    Ack = <<Prefix/binary, "/item/ack">>,
    Token = <<"fixture-env-token">>,
    Work = #{<<"id">> => <<"item">>, <<"environment_id">> => <<"env_fixture">>},
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        routes => #{
            <<Prefix/binary, "/poll">> => [work_reply(<<"GET">>, Token, Work)],
            Ack => [work_reply(<<"POST">>, Token, #{})],
            <<Prefix/binary, "/item/stop">> => [work_reply(<<"POST">>, Token, #{})]
        }
    }),
    Parent = self(),
    Hook = fun(#{path := Target} = Request, Next) ->
        case uri_string:parse(Target) of
            #{path := Ack} ->
                Result = Next(Request),
                Parent ! {ack_observed, self()},
                receive
                    continue_ack -> Result
                end;
            _ ->
                Next(Request)
        end
    end,
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)),
            api_key => "fixture",
            middleware => [Hook]
        }),
        try
            {Owner, OwnerMonitor} = spawn_monitor(fun() ->
                {ok, Cursor} =
                    anthropic_client_beta_environments_work:poller(
                        Client,
                        #{environment_id => <<"env_fixture">>, environment_key => Token},
                        #{auto_stop => false}
                    ),
                Parent ! cursor_ready,
                receive
                    begin_poll -> ok
                end,
                Parent ! {item_delivered, anthropic_environment_poller:next(Cursor)}
            end),
            receive
                cursor_ready -> ok
            after 5000 -> error(no_cursor)
            end,
            {monitored_by, Watchers} = process_info(Owner, monitored_by),
            [CursorPid] = lists:delete(Parent, Watchers),
            CursorMonitor = monitor(process, CursorPid),
            Owner ! begin_poll,
            AckPid =
                receive
                    {ack_observed, Pid1} -> Pid1
                after 5000 -> error(no_ack)
                end,
            AckMonitor = monitor(process, AckPid),
            exit(Owner, kill),
            await_down(Owner, OwnerMonitor, killed),
            await_down(CursorPid, CursorMonitor, normal),
            await_down(AckPid, AckMonitor, any),
            receive
                {item_delivered, Unexpected} -> error({late_item, Unexpected})
            after 0 -> ok
            end,
            false = anthropic_client:is_closed(Client),
            ok = anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Confirm a process exit and report any unexpected reason.".
-spec await_down(pid(), reference(), killed | normal | any) -> ok.
await_down(Pid, Monitor, Expected) ->
    receive
        {'DOWN', Monitor, process, Pid, Reason} when Reason =:= Expected; Expected =:= any -> ok;
        {'DOWN', Monitor, process, Pid, Reason} -> error({unexpected_exit, Reason})
    after 5000 ->
        error(process_still_running)
    end.

-doc "A work cursor scopes poll and ack, stops an owned item with its own token and drains an empty queue.".
-spec poller_ack_and_stop(list()) -> ok.
poller_ack_and_stop(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Path = <<"/v1/environments/env_fixture/work">>,
    Secret = base64:encode(<<"{\"sessions_token\":\"fixture-item-token\"}">>, #{
        mode => urlsafe, padding => false
    }),
    Work = #{
        <<"id">> => <<"item">>, <<"environment_id">> => <<"env_fixture">>, <<"secret">> => Secret
    },
    Routes = #{
        <<Path/binary, "/poll">> => [
            work_reply(<<"GET">>, <<"fixture-env-token">>, Work),
            work_reply(<<"GET">>, <<"fixture-env-token">>, null)
        ],
        <<Path/binary, "/item/ack">> => [work_reply(<<"POST">>, <<"fixture-env-token">>, #{})],
        <<Path/binary, "/item/stop">> => [work_reply(<<"POST">>, <<"fixture-item-token">>, #{})]
    },
    Fixture = anthropic_https_fixture:start(#{plain_http => true, routes => Routes}),
    try
        Observer = self(),
        Trace = fun
            (#{work_id := _} = Event) ->
                _ = Observer ! {work_trace, Event},
                ok;
            (_) ->
                ok
        end,
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)),
            api_key => "fixture-base",
            tracing => Trace
        }),
        try
            Params = #{
                environment_id => <<"env_fixture">>, environment_key => <<"fixture-env-token">>
            },
            {ok, Cursor} = anthropic_client_beta_environments_work:poller(Client, Params, #{
                drain => true, block_ms => null
            }),
            try
                {ok, Work} = anthropic_environment_poller:next(Cursor),
                eof = anthropic_environment_poller:next(Cursor),
                eof = anthropic_environment_poller:next(Cursor),
                ok = anthropic_https_fixture:assert_complete(Fixture)
            after
                ok = anthropic_environment_poller:close(Cursor)
            end,
            false = anthropic_client:is_closed(Client),
            ok = assert_work_trace(),
            ok
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Check the complete item lifecycle and one terminal event under a common correlation.".
-spec assert_work_trace() -> ok.
assert_work_trace() ->
    Ref =
        receive
            {work_trace, #{event := work_received, request_id := Id, work_id := <<"item">>}} -> Id
        after 1000 -> ct:fail(missing_work_receive)
        end,
    ok = lists:foreach(
        fun(Event) ->
            receive
                {work_trace, #{
                    event := Event, request_id := Ref, environment_id := <<"env_fixture">>
                }} ->
                    ok;
                {work_trace, Other} ->
                    ct:fail({wrong_work_trace, Other})
            after 1000 -> ct:fail({missing_work_trace, Event})
            end
        end,
        [work_ack, work_processing, work_stop, work_end]
    ),
    receive
        {work_trace, Other} -> ct:fail({duplicate_work_trace, Other})
    after 0 -> ok
    end.

-doc "Serve a captured work request with a validated Bearer header and explicit JSON entity.".
-spec work_reply(<<_:24>> | <<_:32>>, <<_:64, _:_*8>>, null | #{<<_:16, _:_*32>> => binary()}) ->
    #{
        expect := #{method := <<_:24>> | <<_:32>>, headers := #{<<_:104>> => <<_:120, _:_*8>>}},
        response := #{status := 200, headers := #{<<_:96>> => <<_:128>>}, body := binary()}
    }.
work_reply(Method, Token, Entity) ->
    #{
        expect => #{
            method => Method, headers => #{<<"authorization">> => <<"Bearer ", Token/binary>>}
        },
        response => #{
            status => 200,
            headers => #{<<"content-type">> => <<"application/json">>},
            body => iolist_to_binary(json:encode(Entity))
        }
    }.

-doc "Distinguish an empty poll from a returned work item, retaining metadata from both replies.".
-spec poll_null_and_work(list()) -> ok.
poll_null_and_work(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Work = #{<<"id">> => <<"work_fixture">>},
    Replies = [
        #{id => <<"poll-empty">>, worker => <<"worker_named">>, body => <<"null">>},
        #{
            id => <<"poll-item">>,
            worker => <<"worker_explicit">>,
            body => iolist_to_binary(json:encode(Work))
        }
    ],
    Route = [
        #{
            expect => #{
                method => <<"GET">>,
                query => <<"block_ms=10">>,
                headers => #{
                    <<"anthropic-worker-id">> => Worker,
                    <<"anthropic-beta">> => <<"managed-agents-2026-04-01">>
                }
            },
            response => #{
                status => 200,
                headers => #{<<"content-type">> => <<"application/json">>, <<"request-id">> => Id},
                body => Contents
            }
        }
     || #{id := Id, worker := Worker, body := Contents} <- Replies
    ],
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        routes => #{<<"/v1/environments/env_fixture/work/poll">> => Route}
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)),
            api_key => "fixture",
            max_retries => 0
        }),
        try
            Params = #{
                environment_id => <<"env_fixture">>,
                block_ms => 10,
                anthropic_worker_id => <<"worker_named">>
            },
            {ok, #{value := null, metadata := #{request_id := <<"poll-empty">>}}} =
                anthropic_client_beta_environments_work:poll(Client, Params, #{
                    mode => with_metadata
                }),
            {ok, #{value := Work, metadata := #{request_id := <<"poll-item">>}}} =
                anthropic_client_beta_environments_work:poll(Client, Params, #{
                    mode => with_metadata,
                    headers => [
                        #{name => <<"Anthropic-Worker-Id">>, value => <<"worker_explicit">>}
                    ]
                }),
            anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.
