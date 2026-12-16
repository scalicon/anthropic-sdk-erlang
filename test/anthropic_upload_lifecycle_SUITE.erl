%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_upload_lifecycle_SUITE).

-moduledoc "Exercise multipart source ownership, retry gating and connection retirement over loopback.".

-export([all/0, owner_death/1, retry_gate/1, entity_retirement/1]).

-type mode() :: parsed | raw | lazy.
-type cleanup() :: ok | {error, fixture_cancel}.
-type fixture() :: #{client := anthropic_client:client(), listener := gen_tcp:socket()}.
-type outcome() :: {ok, done} | {error, term()}.

-doc "Run the public multipart lifecycle regressions.".
-spec all() -> [owner_death | retry_gate | entity_retirement, ...].
all() -> [owner_death, retry_gate, entity_retirement].

-doc "Release owned sources after both buffered and lazy request owners die during their first read.".
-spec owner_death(list()) -> ok.
owner_death(_) ->
    lists:foreach(
        fun(Mode) ->
            with_fixture(fun(#{client := Client, listener := Listener}) ->
                Producer = producer(self(), ok),
                Test = self(),
                Other = Producer#{
                    close := fun(_) ->
                        Test ! second_owned_closed,
                        ok
                    end
                },
                Borrowed = maps:remove(close, Producer#{ownership := borrowed}),
                {Owner, Monitor} = launch(Client, Mode, [Producer, Other, Borrowed]),
                {ok, Upload} = gen_tcp:accept(Listener, 3000),
                try
                    <<"/upload">> = target(Upload, <<>>),
                    Writer = await_read(),
                    exit(Owner, kill),
                    await_down(Monitor),
                    await_down(Writer),
                    await_cleanup(),
                    receive
                        second_owned_closed -> ok
                    after 4000 -> error(second_owned_not_closed)
                    end,
                    receive
                        producer_closed -> error(repeated_close);
                        producer_cancelled -> error(repeated_cancel)
                    after 0 -> ok
                    end
                after
                    ok = gen_tcp:close(Upload)
                end
            end)
        end,
        [parsed, lazy]
    ),
    owner_death_before_write().

-doc "Close acquired sources when the caller dies inside middleware before transport admission.".
-spec owner_death_before_write() -> ok.
owner_death_before_write() ->
    with_fixture(fun(#{client := Client, listener := Listener}) ->
        Test = self(),
        Hook = fun(_, _) ->
            Test ! before_write,
            receive
                continue -> {error, unexpected_continue}
            end
        end,
        {ok, View} = anthropic_client:with_options(Client, #{middleware => [Hook]}),
        {Owner, Monitor} = launch(View, lazy, [producer(Test, ok)]),
        receive
            before_write -> ok
        after 3000 -> error(no_middleware)
        end,
        exit(Owner, kill),
        await_down(Monitor),
        receive
            producer_closed -> ok
        after 4000 -> error(producer_not_closed)
        end,
        receive
            producer_cancelled -> error(spurious_cancel);
            {producer_read, _} -> error(late_producer_read)
        after 0 -> ok
        end,
        {error, timeout} = gen_tcp:accept(Listener, 100),
        ok
    end).

-doc "Keep 503 and unconfirmed cancel visible without a second POST or producer rewind.".
-spec retry_gate(list()) -> ok.
retry_gate(_) ->
    lists:foreach(fun retry_gate_case/1, [503, 401]),
    ok.

-doc "Gate both status retry and credential refresh, including when middleware replaces the outcome.".
-spec retry_gate_case(401 | 503) -> ok.
retry_gate_case(Status) ->
    with_fixture(fun(#{client := Client, listener := Listener}) ->
        Test = self(),
        Fetch = fun(_) ->
            Test ! credential_fetched,
            {ok, #{
                token => <<"fixture">>, expires_at_ms => erlang:system_time(millisecond) + 60000
            }}
        end,
        Rewrite = fun(Request, Next) ->
            {error, {http_error, #{status := Status}}} = Next(Request),
            {ok, #{status => 200, headers => [], body => <<"{}">>}}
        end,
        {ok, Retrying} = anthropic_client:with_options(Client, #{
            max_retries => 1, credentials => #{fetch => Fetch}, middleware => [Rewrite]
        }),
        {Owner, Monitor} = launch(Retrying, parsed, [producer(self(), {error, fixture_cancel})]),
        {ok, Upload} = gen_tcp:accept(Listener, 3000),
        try
            <<"/upload">> = target(Upload, <<>>),
            Writer = await_read(),
            ok = reply(Upload, Status, <<"{}">>),
            {error, {http_error, #{status := Status, body := #{}, upload_cleanup := unconfirmed}}} =
                result(Owner, Monitor),
            await_down(Writer),
            await_cleanup(),
            receive
                producer_rewound -> error(rewind_after_unconfirmed_cancel)
            after 0 -> ok
            end,
            {error, timeout} = gen_tcp:accept(Listener, 100),
            receive
                credential_fetched -> ok
            after 0 -> error(no_initial_credential_fetch)
            end,
            receive
                credential_fetched -> error(replayed_credentials)
            after 0 -> ok
            end,
            ok
        after
            ok = gen_tcp:close(Upload)
        end
    end).

-doc "Retire early H1 entities for both representations, both terminal forms and success/error outcomes.".
-spec entity_retirement(list()) -> ok.
entity_retirement(_) ->
    lists:foreach(
        fun({Mode, Status, Bytes}) ->
            with_fixture(fun(Fixture) -> retirement_case(Fixture, Mode, Status, Bytes) end)
        end,
        [
            {Mode, Status, Bytes}
         || Mode <- [raw, lazy], Status <- [200, 413], Bytes <- [<<>>, <<"{}">>]
        ]
    ),
    ok.

-doc "Verify the next request is observed on a fresh socket after the first representation finishes.".
-spec retirement_case(fixture(), mode(), 200 | 413, binary()) -> ok.
retirement_case(#{client := Client, listener := Listener}, Mode, Status, Bytes) ->
    {Owner, Monitor} = launch(Client, Mode, [producer(self(), ok)]),
    {ok, Upload} = gen_tcp:accept(Listener, 3000),
    try
        <<"/upload">> = target(Upload, <<>>),
        Writer = await_read(),
        ok = reply(Upload, Status, Bytes),
        ok =
            case {Status, result(Owner, Monitor)} of
                {200, {ok, done}} -> ok;
                {413, {error, {http_error, #{status := 413}}}} -> ok
            end,
        await_down(Writer),
        await_cleanup(),
        Test = self(),
        {Next, NextMonitor} = spawn_monitor(fun() ->
            Test ! {next, self(), anthropic_client:get(Client, #{path => <<"/next">>})}
        end),
        {ok, Fresh} = gen_tcp:accept(Listener, 3000),
        try
            <<"/next">> = target(Fresh, <<>>),
            ok = reply(Fresh, 200, <<"{}">>),
            receive
                {next, Next, {ok, #{}}} -> ok
            after 3000 -> error(next_request_failed)
            end,
            await_down(NextMonitor)
        after
            ok = gen_tcp:close(Fresh)
        end
    after
        ok = gen_tcp:close(Upload)
    end.

-doc "Start the Client with fake auth and unwind its context and the listener after each case.".
-spec with_fixture(fun((fixture()) -> ok)) -> ok.
with_fixture(Run) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, Listener} = gen_tcp:listen(0, [binary, {active, false}, {ip, {127, 0, 0, 1}}]),
    {ok, {_, Port}} = inet:sockname(Listener),
    {ok, Client} = anthropic_client:new(#{
        api_key => "fixture",
        max_retries => 0,
        base_url => "http://127.0.0.1:" ++ integer_to_list(Port)
    }),
    try
        Run(#{client => Client, listener => Listener})
    after
        ok = anthropic_client:close(Client),
        ok = gen_tcp:close(Listener)
    end.

-doc "Expose source callbacks whose effects and cancellation acknowledgement the fixture can observe.".
-spec producer(pid(), cleanup()) ->
    #{
        ownership := owned,
        replay := rewind,
        read := fun((term()) -> eof),
        cancel := fun((term()) -> cleanup()),
        rewind := fun((term()) -> ok),
        close := fun((term()) -> ok)
    }.
producer(Test, CancelResult) ->
    #{
        ownership => owned,
        replay => rewind,
        read => fun(_) ->
            Test ! {producer_read, self()},
            receive
                never -> eof
            end
        end,
        cancel => fun(_) ->
            Test ! producer_cancelled,
            CancelResult
        end,
        rewind => fun(_) ->
            Test ! producer_rewound,
            ok
        end,
        close => fun(_) ->
            Test ! producer_closed,
            ok
        end
    }.

-doc "Issue a POST in a monitored owner and consume any lazy body in that same process.".
-spec launch(anthropic_client:client(), mode(), [map()]) -> {pid(), reference()}.
launch(Client, Mode, Producers) ->
    Test = self(),
    Parts = [#{name => <<"part">>, source => #{producer => P}} || P <- Producers],
    spawn_monitor(fun() ->
        Result = anthropic_client:post(Client, #{
            path => <<"/upload">>,
            mode => Mode,
            body => #{multipart => Parts},
            timeout => #{total_ms => 4500}
        }),
        Test ! {upload, self(), consume(Mode, Result)}
    end).

-doc "Leave errors intact and confirm ownership cleanup for an opened lazy body.".
-spec consume(mode(), {ok, term()} | {error, term()}) -> outcome().
consume(lazy, {ok, Body}) ->
    try
        {ok, _} = anthropic_body:buffer(Body),
        {ok, done}
    after
        ok = anthropic_body:close(Body)
    end;
consume(_, {ok, _}) ->
    {ok, done};
consume(_, {error, _} = Error) ->
    Error.

-doc "Observe the producer's actual invocation before the peer responds or kills its owner.".
-spec await_read() -> reference().
await_read() ->
    receive
        {producer_read, Writer} -> monitor(process, Writer)
    after 3000 -> error(no_producer_read)
    end.

-doc "Confirm both explicit release callbacks.".
-spec await_cleanup() -> ok.
await_cleanup() ->
    receive
        producer_cancelled -> ok
    after 4000 -> error(producer_not_cancelled)
    end,
    receive
        producer_closed -> ok
    after 4000 -> error(producer_not_closed)
    end.

-doc "Read the request target observed on this socket, independent of TCP fragmentation.".
-spec target(gen_tcp:socket(), binary()) -> binary().
target(Socket, Bytes) ->
    case binary:match(Bytes, <<"\r\n\r\n">>) of
        nomatch ->
            {ok, More} = gen_tcp:recv(Socket, 0, 3000),
            target(Socket, <<Bytes/binary, More/binary>>);
        _ ->
            [RequestLine | _] = binary:split(Bytes, <<"\r\n">>, [global]),
            [_, Path, _] = binary:split(RequestLine, <<" ">>, [global]),
            Path
    end.

-doc "Send a complete response while the request upload is still open.".
-spec reply(gen_tcp:socket(), 200 | 401 | 413 | 503, binary()) -> ok | {error, term()}.
reply(Socket, Status, Body) ->
    gen_tcp:send(Socket, [
        "HTTP/1.1 ",
        integer_to_list(Status),
        " Fixture\r\n",
        "Content-Type: application/json\r\nContent-Length: ",
        integer_to_list(byte_size(Body)),
        "\r\n\r\n",
        Body
    ]).

-doc "Receive the result before confirming request owner termination.".
-spec result(pid(), reference()) -> outcome().
result(Owner, Monitor) ->
    receive
        {upload, Owner, Result} ->
            await_down(Monitor),
            Result
    after 4000 -> error(no_upload_result)
    end.

-doc "Confirm termination rather than assuming an exit signal completed cleanup.".
-spec await_down(reference()) -> ok.
await_down(Monitor) ->
    receive
        {'DOWN', Monitor, process, _, _} -> ok
    after 4000 -> error(process_still_alive)
    end.
