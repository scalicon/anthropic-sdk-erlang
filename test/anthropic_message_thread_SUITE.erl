%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT

-module(anthropic_message_thread_SUITE).

-moduledoc "Capture immutable beta thread turns, stored history and bounded replay for a lost continuation.".

-export([all/0, replay_lost_thread/1]).

-doc "List the public thread loopback scenarios.".
-spec all() -> [replay_lost_thread, ...].
all() -> [replay_lost_thread].

-doc "A recognized lost thread replays full history while an ordinary failure performs no new wire attempt.".
-spec replay_lost_thread(list()) -> ok.
replay_lost_thread(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    First = reply(<<"first">>),
    Second = reply(<<"second">>),
    Lost = #{<<"error">> => #{<<"details">> => #{<<"error_code">> => <<"thread_not_found">>}}},
    Other = #{<<"error">> => #{<<"details">> => #{<<"error_code">> => <<"unrecognized">>}}},
    Replies = [step(200, First), step(404, Lost), step(200, Second), step(400, Other)],
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true, observer => self(), routes => #{<<"/v1/messages">> => Replies}
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)),
            api_key => "fixture",
            max_retries => 0
        }),
        try
            {ok, Initial} = anthropic_client_beta_messages:thread(Client, #{
                model => <<"model-fixture">>, max_tokens => 12
            }),
            receive
                {fixture_request, _, _} -> ct:fail(unexpected_constructor_request)
            after 0 -> ok
            end,
            A = #{role => <<"user">>, content => <<"one">>},
            B = #{role => <<"user">>, content => <<"two">>},
            {ok, First, Continued} = anthropic_message_thread:send(
                Initial, #{messages => [A]}, #{}
            ),
            {ok, Second, Replayed} = anthropic_message_thread:send(
                Continued, #{messages => [B]}, #{timeout => #{total_ms => 3000}}
            ),
            #{previous_message_id := undefined, messages := []} = anthropic_message_thread:state(
                Initial
            ),
            #{previous_message_id := <<"first">>} = anthropic_message_thread:state(Continued),
            #{previous_message_id := <<"second">>} = anthropic_message_thread:state(Replayed),
            {error, {thread_request, {http_error, #{status := 400}}}} =
                anthropic_message_thread:send(Replayed, #{messages => []}, #{}),
            ok = assert_wire([capture() || _ <- lists:seq(1, 4)]),
            ok = anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Return a canned message with the fields used by conversation history.".
-spec reply(<<_:40, _:_*8>>) -> anthropic_structured_output:message().
reply(Id) ->
    #{
        <<"id">> => Id,
        <<"content">> => [#{<<"type">> => <<"text">>, <<"text">> => <<"reply">>}],
        <<"stop_reason">> => <<"end_turn">>,
        <<"usage">> => #{}
    }.

-doc "Expect the thread beta header and return the selected server outcome.".
-spec step(200 | 400 | 404, anthropic_structured_output:message()) ->
    #{
        expect := #{method := <<_:32>>, headers := #{binary() => binary()}},
        response := #{
            status := 200 | 400 | 404, headers := #{binary() => binary()}, body := binary()
        }
    }.
step(Status, Value) ->
    #{
        expect => #{
            method => <<"POST">>,
            headers => #{<<"anthropic-beta">> => <<"message-threads-2026-08-12">>}
        },
        response => #{
            status => Status,
            headers => #{<<"content-type">> => <<"application/json">>},
            body => iolist_to_binary(json:encode(Value))
        }
    }.

-doc "Check observed create, continuation delta, full history replay and final continuation.".
-spec assert_wire([#{body := binary()}]) -> ok.
assert_wire(Requests) ->
    [Create, Delta, Replay, Last] = [json:decode(Body) || #{body := Body} <- Requests],
    #{
        <<"thread">> := #{<<"type">> := <<"create">>},
        <<"messages">> := [#{<<"content">> := <<"one">>}]
    } = Create,
    #{
        <<"thread">> := #{<<"type">> := <<"continue">>, <<"previous_message_id">> := <<"first">>},
        <<"messages">> := [#{<<"content">> := <<"two">>}]
    } = Delta,
    #{
        <<"thread">> := #{<<"type">> := <<"create">>},
        <<"messages">> := [
            #{<<"content">> := <<"one">>},
            #{<<"role">> := <<"assistant">>},
            #{<<"content">> := <<"two">>}
        ]
    } = Replay,
    #{
        <<"thread">> := #{<<"type">> := <<"continue">>, <<"previous_message_id">> := <<"second">>},
        <<"messages">> := []
    } = Last,
    ok.

-doc "Obtain the recorded request without reading the fixture setup or keys.".
-spec capture() -> #{body := binary()}.
capture() ->
    receive
        {fixture_request, _, #{body := _} = Request} -> Request
    after 1000 -> ct:fail(missing_thread_request)
    end.
