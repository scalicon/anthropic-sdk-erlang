%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT
%%
%% Licensed under the MIT License. See LICENSE in the project root.

-module(anthropic_retry).

-moduledoc """
The retry policy shared by requests and stream openings.

It follows `_should_retry`, `_calculate_retry_timeout` and
`_parse_retry_after_header` of `anthropic/_base_client.py` in the Python SDK
at commit `22feda09`.

A result is retried when it is:

  * an `http_error` with the header `x-should-retry: true`, or, with no such
    header, with status `408`, `409`, `429` or `5xx`. `x-should-retry: false`
    is never retried;
  * a failure of `httpc` itself, such as a refused connection or `timeout`.

Anything else is returned as is, in particular a `401`, and an answer that
was received but is not what was asked for.

The wait before a retry is `retry-after-ms`, or `retry-after` in seconds or as
an HTTP date, when the answer has one that is positive. Otherwise it is
`0.5 * 2^Retry` seconds, at most 8, lowered by up to 25% at random.

`httpc` also resends a request on its own when the answer is a `503` with a
`Retry-After` of one or two digits of seconds. That cannot be turned off, and
those answers never reach this module until `httpc` gives up.
""".

-export([run/2]).

-define(INITIAL_DELAY_MS, 500).
-define(MAX_DELAY_MS, 8000).
-define(MAX_SLEEP_MS, 4294967000).

-doc """
Calls `Fun` and calls it again while its result is retryable, up to
`max_retries` of `Client` more times. Returns the last result.

`max_retries` counts attempts after the first one, so `0` calls `Fun` once.
Only the opening of a request is retried: `Fun` must return before anything is
handed to the consumer.
""".
-spec run(Client :: anthropic_client:client(), Fun :: fun(() -> Result)) -> Result when
    Result :: {ok, term()} | {error, term()}.
run(Client, Fun) ->
    attempt(Fun, 0, maps:get(max_retries, Client, 2)).

%% ===================
%% Internal functions
%% ===================

-spec attempt(fun(() -> Result), non_neg_integer(), non_neg_integer()) -> Result when
    Result :: {ok, term()} | {error, term()}.
attempt(Fun, Retries, MaxRetries) ->
    Result = Fun(),
    case Retries < MaxRetries andalso should_retry(Result) of
        true ->
            timer:sleep(delay(Result, Retries)),
            attempt(Fun, Retries + 1, MaxRetries);
        false ->
            Result
    end.

-spec should_retry({ok, term()} | {error, term()}) -> boolean().
should_retry({ok, _}) ->
    false;
should_retry({error, {http_error, #{status := Status, headers := Headers}}}) ->
    case proplists:get_value("x-should-retry", Headers) of
        "true" -> true;
        "false" -> false;
        _ -> Status =:= 408 orelse Status =:= 409 orelse Status =:= 429 orelse Status >= 500
    end;
should_retry({error, {Tag, _}}) when
    Tag =:= invalid_response; Tag =:= invalid_content_type; Tag =:= not_a_stream
->
    false;
should_retry({error, _}) ->
    true.

-spec delay({error, term()} | {ok, term()}, non_neg_integer()) -> non_neg_integer().
delay({error, {http_error, #{headers := Headers}}}, Retries) ->
    case retry_after_ms(Headers) of
        Ms when is_number(Ms), Ms > 0 -> min(round(Ms), ?MAX_SLEEP_MS);
        _ -> backoff(Retries)
    end;
delay(_, Retries) ->
    backoff(Retries).

-spec backoff(non_neg_integer()) -> non_neg_integer().
backoff(Retries) ->
    Base = min(?INITIAL_DELAY_MS * (1 bsl min(Retries, 20)), ?MAX_DELAY_MS),
    round(Base * (1 - 0.25 * rand:uniform())).

-doc "Milliseconds asked for by the headers, or `undefined`. The first header that parses wins.".
-spec retry_after_ms([{string(), string()}]) -> number() | undefined.
retry_after_ms(Headers) ->
    case to_number(proplists:get_value("retry-after-ms", Headers)) of
        {ok, Ms} ->
            Ms;
        error ->
            case proplists:get_value("retry-after", Headers) of
                undefined ->
                    undefined;
                Value ->
                    case to_number(Value) of
                        {ok, Seconds} -> Seconds * 1000;
                        error -> http_date_ms(Value)
                    end
            end
    end.

-spec to_number(string() | undefined) -> {ok, number()} | error.
to_number(undefined) ->
    error;
to_number(Value) ->
    Str = string:trim(Value),
    case string:to_float(Str) of
        {Float, ""} ->
            {ok, Float};
        _ ->
            case string:to_integer(Str) of
                {Int, ""} -> {ok, Int};
                _ -> error
            end
    end.

-spec http_date_ms(nonempty_string()) -> integer() | undefined.
http_date_ms(Value) ->
    case httpd_util:convert_request_date(Value) of
        bad_date ->
            undefined;
        DateTime ->
            (calendar:datetime_to_gregorian_seconds(DateTime) -
                calendar:datetime_to_gregorian_seconds(calendar:universal_time())) * 1000
    end.
