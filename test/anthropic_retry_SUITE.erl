%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_retry_SUITE).

-moduledoc """
Common Test suite for the retry policy of `anthropic_retry`, through
`anthropic_client_messages:create/2` and `stream/2`.

Each case starts its own local `anthropic_https_server` with a list of canned
answers, the Nth request getting the Nth one, and counts the requests it got.
The answers carry `retry-after-ms` so that the cases do not wait for the backoff.

Cases:
  `retry_then_ok` - a `429` followed by a `200` succeeds, with two requests.
  `exhausted` - with `max_retries => 2` a `500` that never goes away is
    returned after three requests.
  `no_retries` - `max_retries => 0` sends one request.
  `not_retryable` - a `401` is returned after one request.
  `connection_failure` - a refused connection is retried and then returned.
  `should_retry_header` - `x-should-retry` overrides the status.
  `retry_after_formats` - `retry-after-ms`, `retry-after` in seconds and as a
    date are waited for.
  `service_unavailable_retry_after` - a `503` with `Retry-After` and
    `max_retries => 0` sends one request.
  `service_unavailable_short_retry_after` - a `503` with a short `Retry-After`
    is returned with one wire send when `max_retries => 0`.
  `stream_open_retried` - a stream is opened after a `429`.
  `stream_error_not_restarted` - an `error` event of a stream being read does
    not send another request.
""".

-export([
    all/0,
    connection_failure/1,
    end_per_suite/1,
    exhausted/1,
    init_per_suite/1,
    no_retries/1,
    not_retryable/1,
    retry_after_formats/1,
    retry_then_ok/1,
    service_unavailable_retry_after/1,
    service_unavailable_short_retry_after/1,
    should_retry_header/1,
    stream_error_not_restarted/1,
    stream_open_retried/1
]).

all() ->
    [
        retry_then_ok,
        exhausted,
        no_retries,
        not_retryable,
        connection_failure,
        should_retry_header,
        retry_after_formats,
        service_unavailable_retry_after,
        service_unavailable_short_retry_after,
        stream_open_retried,
        stream_error_not_restarted
    ].

init_per_suite(Config) ->
    {ok, _} = application:ensure_all_started(anthropic),
    Config.

end_per_suite(_) ->
    ok.

%% ===================
%% Cases
%% ===================

-doc "a `429` followed by a `200` succeeds, with two requests.".
retry_then_ok(_) ->
    {Server, Client} = start([failure(429), ok()], #{}),
    {ok, #{<<"id">> := <<"msg_1">>}} = anthropic_client_messages:create(Client, params()),
    2 = count(Server),
    stop(Server).

-doc "with `max_retries => 2` a `500` that never goes away is returned after three requests.".
exhausted(_) ->
    {Server, Client} = start([failure(500)], #{max_retries => 2}),
    {error, {http_error, #{status := 500}}} = anthropic_client_messages:create(Client, params()),
    3 = count(Server),
    stop(Server).

-doc "`max_retries => 0` sends one request.".
no_retries(_) ->
    {Server, Client} = start([failure(429), ok()], #{max_retries => 0}),
    {error, {http_error, #{status := 429}}} = anthropic_client_messages:create(Client, params()),
    1 = count(Server),
    stop(Server).

-doc "a `401` is returned after one request.".
not_retryable(_) ->
    {Server, Client} = start([failure(401), ok()], #{}),
    {error, {http_error, #{status := 401}}} = anthropic_client_messages:create(Client, params()),
    1 = count(Server),
    stop(Server).

-doc "a refused connection is retried and then returned.".
connection_failure(_) ->
    {Server, Client} = start([ok()], #{max_retries => 1}),
    ok = stop(Server),
    %% One retry waits at least 0.5 s less the 25% jitter, so the failure was retried.
    {Elapsed, {error, _}} = timer:tc(
        fun() ->
            anthropic_client_messages:create(Client, params())
        end,
        millisecond
    ),
    true = Elapsed >= 370.

-doc "`x-should-retry` overrides the status.".
should_retry_header(_) ->
    {Server, Client} = start(
        [{400, [{"x-should-retry", "true"}, {"retry-after-ms", "1"}], <<"{}">>}, ok()], #{}
    ),
    {ok, _} = anthropic_client_messages:create(Client, params()),
    2 = count(Server),
    ok = stop(Server),
    {Server2, Client2} = start([{500, [{"x-should-retry", "false"}], <<"{}">>}, ok()], #{}),
    {error, {http_error, #{status := 500}}} = anthropic_client_messages:create(Client2, params()),
    1 = count(Server2),
    stop(Server2).

-doc "`retry-after-ms`, `retry-after` in seconds and as a date are waited for.".
retry_after_formats(_) ->
    [
        begin
            {Server, Client} = start([{429, [Header()], <<"{}">>}, ok()], #{}),
            {Elapsed, {ok, _}} = timer:tc(
                fun() ->
                    anthropic_client_messages:create(Client, params())
                end,
                millisecond
            ),
            true = Elapsed >= Min,
            true = Elapsed < Max,
            2 = count(Server),
            stop(Server)
        end
     || {Header, Min, Max} <- [
            {
                fun() ->
                    {"retry-after-ms", "300"}
                end,
                300,
                1500
            },
            {
                fun() ->
                    {"retry-after", "1"}
                end,
                1000,
                2500
            },
            {
                fun() ->
                    {"retry-after", "0.5"}
                end,
                500,
                1500
            },
            {
                fun() ->
                    {"retry-after", date_in(3)}
                end,
                1500,
                4500
            }
        ]
    ].

%% An expired Retry-After date cannot schedule a future transport replay.
-doc "An expired Retry-After date preserves the 503 status and header without replay.".
service_unavailable_retry_after(_) ->
    Header = date_in(-60),
    {Server, Client} = start([{503, [{"retry-after", Header}], <<"{}">>}, ok()], #{max_retries => 0}),
    {error, {http_error, #{status := 503, headers := Headers}}} =
        anthropic_client_messages:create(Client, params()),
    Header = proplists:get_value("retry-after", Headers),
    1 = count(Server),
    stop(Server).

-doc "Gun does not replay a 503 with a short Retry-After when SDK retries are disabled.".
service_unavailable_short_retry_after(_) ->
    {Server, Client} = start([{503, [{"retry-after", "1"}], <<"{}">>}, ok()], #{max_retries => 0}),
    {error, {http_error, #{status := 503, headers := Headers}}} =
        anthropic_client_messages:create(Client, params()),
    "1" = proplists:get_value("retry-after", Headers),
    1 = count(Server),
    stop(Server).

-doc "a stream is opened after a `429`.".
stream_open_retried(_) ->
    Test = self(),
    Hook = fun(#{retries_taken := Attempt} = Request, Next) ->
        Test ! {stream_attempt, Attempt},
        Result = Next(Request),
        {error, {callback_failed, middleware}} = Next(Request),
        Result
    end,
    {Server, Client} = start([failure(429), stream_ok()], #{middleware => [Hook]}),
    {ok, Stream} = anthropic_client_messages:create(Client, (params())#{stream => true}),
    {ok, #{<<"type">> := <<"message_start">>}, Stream1} = anthropic_stream:next(Stream),
    eos = anthropic_stream:next(Stream1),
    receive
        {stream_attempt, 0} -> ok
    after 0 -> error(no_initial_stream_hook)
    end,
    receive
        {stream_attempt, 1} -> ok
    after 0 -> error(no_retry_stream_hook)
    end,
    2 = count(Server),
    stop(Server).

-doc "an `error` event of a stream being read does not send another request.".
stream_error_not_restarted(_) ->
    Error =
        <<"event: error\ndata: {\"type\":\"error\",\"error\":{\"type\":\"overloaded_error\"}}\n\n">>,
    {Server, Client} = start(
        [
            {200, [{content_type, "text/event-stream"}], Error}, stream_ok()
        ],
        #{}
    ),
    {ok, Stream} = anthropic_client_messages:create(Client, (params())#{stream => true}),
    {error, {api_error, _}} = anthropic_stream:next(Stream),
    1 = count(Server),
    stop(Server).

%% ===================
%% Helpers
%% ===================

start(Responses, ClientOpts) ->
    CertsDir = filename:join(filename:dirname(code:which(?MODULE)), "anthropic_https_SUITE_data"),
    {ok, Server, Port} = anthropic_https_fixture:start_response(CertsDir, Responses),
    {ok, Client} = anthropic_client:new(
        maps:merge(
            #{
                api_key => "sk-ant-test",
                base_url => "https://127.0.0.1:" ++ integer_to_list(Port),
                cacertfile => filename:join(CertsDir, "ca.pem")
            },
            ClientOpts
        )
    ),
    {Server, Client}.

stop(Server) ->
    anthropic_https_fixture:stop(Server).

%% An HTTP date `Seconds` from now.
date_in(Seconds) ->
    Now = calendar:datetime_to_gregorian_seconds(calendar:universal_time()),
    binary_to_list(
        cow_date:rfc1123(calendar:gregorian_seconds_to_datetime(Now + Seconds))
    ).

count(Server) ->
    length(anthropic_https_fixture:requests(Server)).

failure(Code) ->
    {Code, [{content_type, "application/json"}, {"retry-after-ms", "1"}], <<"{}">>}.

ok() ->
    {200, [{content_type, "application/json"}], <<"{\"id\":\"msg_1\"}">>}.

stream_ok() ->
    Event = <<"event: message_start\ndata: {\"type\":\"message_start\"}\n\n">>,
    {200, [{content_type, "text/event-stream"}], Event}.

params() ->
    #{
        model => <<"claude-haiku-4-5-20251001">>,
        max_tokens => 1024,
        messages => [#{role => <<"user">>, content => <<"What is 2+2?">>}]
    }.
