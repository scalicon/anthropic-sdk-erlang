%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT

-module(anthropic_client_beta_environment_work_SUITE).

-moduledoc "Verify work queue polling against real loopback responses with fixture credentials.".

-export([all/0, poll_null_and_work/1, poller_ack_and_stop/1]).

-doc "List the work queue wire cases.".
-spec all() -> [poll_null_and_work | poller_ack_and_stop, ...].
all() ->
    [poll_null_and_work, poller_ack_and_stop].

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
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)), api_key => "fixture-base"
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
            ok
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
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
