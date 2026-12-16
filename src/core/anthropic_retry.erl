%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_retry).

-moduledoc """
The retry policy shared by requests and stream openings.

It follows `_should_retry`, `_calculate_retry_timeout` and
`_parse_retry_after_header` of `anthropic/_base_client.py` in the Python SDK
at commit `c7000d81a2ebb2c449b4b46d4aa70718e1ee5df5`.

A result is retried when it is:

  * an `http_error` with the header `x-should-retry: true`, or, with no such
    header, with status `408`, `409`, `429` or `5xx`. `x-should-retry: false`
    is never retried;
  * a transport failure, such as a refused connection or `timeout`.

Anything else is returned as is, in particular a `401`, and an answer that
was received but is not what was asked for.

The wait before a retry is `retry-after-ms`, or `retry-after` in seconds or as
an HTTP date, when the answer has one that is positive. Otherwise it is
`0.5 * 2^Retry` seconds, at most 8, lowered by up to 25% at random.

Gun uses retry=0. The SDK owns retry decisions and the per-request budget.
""".

-export([run/2, run/3, run/4, run/5, remaining/1]).

-define(INITIAL_DELAY_MS, 500).
-define(MAX_DELAY_MS, 8000).
-define(MAX_SLEEP_MS, 4294967000).

-type opts() :: #{
    max_retries => non_neg_integer() | infinity,
    retry_first_401 => fun(() -> boolean()),
    read_deadline => fun(() -> integer() | infinity)
}.

-type retry_state(Result) :: #{
    read_deadline := fun(() -> integer() | infinity),
    ref := reference(),
    retries := non_neg_integer(),
    limit := non_neg_integer() | infinity,
    discard := fun((Result) -> ok),
    retry_first_401 := fun(() -> boolean())
}.

-doc """
Calls `Fun` and calls it again while its result is retryable, up to
`max_retries` of `Client` more times. Returns the last result.

`max_retries` counts attempts after the first one, so `0` calls `Fun` once.
Only the opening of a request is retried: `Fun` must return before anything is
handed to the consumer.
""".
-spec run(Client :: #{max_retries := non_neg_integer()}, Fun :: fun(() -> Result)) -> Result when
    Result :: {ok, term()} | {error, term()}.
run(Client, Fun) ->
    run(Client, infinity, fun(_) -> Fun() end).

-doc "Run SDK attempts and backoff within a single monotonic deadline.".
-spec run(opts(), integer() | infinity, fun((timeout()) -> Result)) ->
    Result | {error, timeout}
when
    Result :: {ok, term()} | {error, term()}.
run(Client, Deadline, Fun) ->
    run(Client, Deadline, make_ref(), fun(Time, _) -> Fun(Time) end).

-doc "Run attempts within a deadline and interrupt backoff on operation cancellation.".
-spec run(
    opts(),
    integer() | infinity,
    reference(),
    fun((timeout(), non_neg_integer()) -> Result)
) ->
    Result | {error, timeout | cancelled}
when
    Result :: {ok, term()} | {error, term()}.
run(Client, Deadline, Ref, Fun) ->
    run(Client, Deadline, Ref, Fun, fun(_) -> ok end).

-doc "Discard an unhanded result if cancellation or deadline wins after an attempt produces it.".
-spec run(
    opts(),
    integer() | infinity,
    reference(),
    fun((timeout(), non_neg_integer()) -> Result),
    fun((Result) -> ok)
) ->
    Result | {error, timeout | cancelled}
when
    Result :: {ok, term()} | {error, term()}.
run(Client, Deadline, Ref, Fun, Discard) ->
    attempt(Fun, #{
        read_deadline => maps:get(read_deadline, Client, fun() -> Deadline end),
        ref => Ref,
        retries => 0,
        limit => maps:get(max_retries, Client, 2),
        discard => Discard,
        retry_first_401 => maps:get(retry_first_401, Client, fun() -> false end)
    }).

-doc "Start a transport attempt only while time remains in the shared deadline.".
-spec attempt(fun((timeout(), non_neg_integer()) -> Result), retry_state(Result)) ->
    Result | {error, timeout | cancelled}
when
    Result :: {ok, term()} | {error, term()}.
attempt(Fun, #{ref := Ref, read_deadline := ReadDeadline, retries := Retries} = State) ->
    Deadline = ReadDeadline(),
    case anthropic_callback:check(Ref, Deadline) of
        {error, _} = Error -> Error;
        ok -> finish(Fun(remaining(Deadline), Retries), Fun, State)
    end.

-doc "Clamp backoff to the remaining deadline and return the last non-retryable result.".
-spec finish(Result, fun((timeout(), non_neg_integer()) -> Result), retry_state(Result)) ->
    Result | {error, timeout | cancelled}
when
    Result :: {ok, term()} | {error, term()}.
finish(
    Result,
    Fun,
    #{
        read_deadline := ReadDeadline,
        ref := Ref,
        retries := Retries,
        limit := Limit,
        discard := Discard
    } =
        State
) ->
    Deadline = ReadDeadline(),
    case anthropic_callback:check(Ref, Deadline) of
        {error, _} = Error ->
            ok = Discard(Result),
            Error;
        ok ->
            case (Limit =:= infinity orelse Retries < Limit) andalso retry_attempt(Result, State) of
                true ->
                    Wait = min(remaining(Deadline), delay(Result, Retries)),
                    receive
                        {anthropic_cancel, Ref} -> {error, cancelled}
                    after Wait ->
                        attempt(Fun, State#{retries := Retries + 1})
                    end;
                false ->
                    Result
            end
    end.

-doc "Allow one replay of a rejected provider token without modifying the observed response.".
-spec retry_attempt({ok, term()} | {error, term()}, retry_state(term())) -> boolean().
retry_attempt({error, {http_error, #{upload_cleanup := unconfirmed}}}, _) ->
    false;
retry_attempt({error, {http_error, #{entity_failure := #{cleanup := unconfirmed}}}}, _) ->
    false;
retry_attempt({error, {http_error, #{status := 401}}} = Result, #{
    retries := 0, retry_first_401 := Refresh
}) ->
    Refresh() orelse should_retry(Result);
retry_attempt(Result, _) ->
    should_retry(Result).

-doc "Compute remaining milliseconds from the monotonic clock.".
-spec remaining(integer() | infinity) -> timeout().
remaining(infinity) -> infinity;
remaining(Deadline) -> max(0, Deadline - erlang:monotonic_time(millisecond)).

-doc "Classify a completed attempt using the explicit retry header or status policy.".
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
    Tag =:= invalid_response;
    Tag =:= invalid_content_type;
    Tag =:= not_a_stream;
    Tag =:= callback_failed;
    Tag =:= body_error;
    Tag =:= response_error;
    Tag =:= producer_error;
    Tag =:= invalid_option
->
    false;
should_retry({error, cancelled}) ->
    false;
should_retry({error, cleanup_timeout}) ->
    false;
should_retry({error, _}) ->
    true.

-doc "Prefer a positive server retry delay; otherwise use jittered SDK backoff.".
-spec delay({error, term()} | {ok, term()}, non_neg_integer()) -> non_neg_integer().
delay({error, {http_error, #{headers := Headers}}}, Retries) ->
    case retry_after_ms(Headers) of
        Ms when is_number(Ms), Ms > 0 -> min(round(Ms), ?MAX_SLEEP_MS);
        _ -> backoff(Retries)
    end;
delay(_, Retries) ->
    backoff(Retries).

-doc "Compute bounded exponential backoff with jitter.".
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

-doc "Parse an integer or decimal without allowing trailing data.".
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

-doc "Convert an HTTP retry date to milliseconds relative to wall-clock UTC.".
-spec http_date_ms(nonempty_string()) -> integer() | undefined.
http_date_ms(Value) ->
    try cow_date:parse_date(list_to_binary(Value)) of
        DateTime ->
            (calendar:datetime_to_gregorian_seconds(DateTime) -
                calendar:datetime_to_gregorian_seconds(calendar:universal_time())) * 1000
    catch
        error:_ -> undefined
    end.
