%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT

-module(anthropic_environment_worker_SUITE).

-moduledoc "Verify first lease heartbeat, work ownership and owner-scoped credentials.".

-export([all/0, refused_claim/1]).

-doc "Return the local worker contract tests.".
-spec all() -> [refused_claim, ...].
all() ->
    [refused_claim].

-doc "A rejected ownership precondition must not trigger Session dispatch or stop another owner's work.".
-spec refused_claim(list()) -> ok.
refused_claim(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Path = <<"/v1/environments/env_fixture/work/item_fixture/heartbeat">>,
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        routes => #{
            Path => [
                #{
                    expect => #{
                        method => <<"POST">>,
                        query => <<"expected_last_heartbeat=NO_HEARTBEAT">>,
                        headers => #{<<"authorization">> => <<"Bearer fixture-work-key">>}
                    },
                    response => #{
                        status => 412,
                        headers => #{<<"content-type">> => <<"application/json">>},
                        body => <<"{\"error\":{\"message\":\"owned elsewhere\"}}">>
                    }
                }
            ]
        }
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)), api_key => "fixture"
        }),
        try
            {ok, Worker} = anthropic_client_beta_environments_work:worker(
                Client, #{
                    environment_id => <<"env_fixture">>,
                    environment_key => <<"fixture-work-key">>,
                    tools => []
                }
            ),
            try
                Item = #{
                    work_id => <<"item_fixture">>,
                    session_id => <<"session_fixture">>,
                    environment_id => <<"env_fixture">>,
                    work_secret => <<"invalid-fixture-secret">>
                },
                {error, {worker_operation, {http_error, #{status := 412}}}} =
                    anthropic_environment_worker:handle_item(Worker, Item),
                ok = anthropic_https_fixture:assert_complete(Fixture)
            after
                ok = anthropic_environment_worker:close(Worker)
            end,
            false = anthropic_client:is_closed(Client),
            ok
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.
