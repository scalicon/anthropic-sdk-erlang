%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_transport_SUITE).

-moduledoc "Exercise Client ownership, monitored callbacks and injected buffered transport.".

-export([log/2]).

-export([
    all/0,
    end_per_suite/1,
    init_per_suite/1,
    supervision/1,
    response_before_peer_close/1,
    redacted_status/1,
    release_failure/1,
    long_pool_budget/1,
    idle_pool_expiry/1,
    http1_queue_deadline/1,
    trace_deadline/1,
    wire_methods/1,
    ordered_request_copy/1,
    deprecated_models/1,
    context_and_deadline/1,
    timeout_view/1,
    close_from_callback/1,
    adapter_owner_down/1,
    unconfirmed_close/1,
    owner_death/1,
    credential_ownership/1,
    credential_deadline/1,
    provider_cache_and_errors/1,
    provider_401_refresh/1,
    cancelled_provider_refresh/1,
    provider_refresh_waiters/1,
    late_provider_rejection/1,
    profile_selection/1,
    malformed_buffered_responses/1,
    cancel_cleanup/1,
    middleware_retry/1,
    middleware_boundaries/1,
    middleware_deadline/1,
    queued_owner_death/1,
    app_shutdown/1,
    status_classes/1,
    file_payloads/1
]).

-doc "Run deterministic lifecycle scenarios without a real credential or external service.".
-spec all() ->
    [
        supervision
        | response_before_peer_close
        | redacted_status
        | release_failure
        | long_pool_budget
        | idle_pool_expiry
        | http1_queue_deadline
        | trace_deadline
        | wire_methods
        | ordered_request_copy
        | deprecated_models
        | context_and_deadline
        | timeout_view
        | close_from_callback
        | adapter_owner_down
        | unconfirmed_close
        | owner_death
        | credential_ownership
        | credential_deadline
        | provider_cache_and_errors
        | provider_401_refresh
        | cancelled_provider_refresh
        | provider_refresh_waiters
        | late_provider_rejection
        | profile_selection
        | malformed_buffered_responses
        | cancel_cleanup
        | middleware_retry
        | middleware_boundaries
        | middleware_deadline
        | queued_owner_death
        | app_shutdown
        | status_classes
        | file_payloads,
        ...
    ].
all() ->
    [
        supervision,
        response_before_peer_close,
        redacted_status,
        release_failure,
        long_pool_budget,
        idle_pool_expiry,
        http1_queue_deadline,
        trace_deadline,
        wire_methods,
        ordered_request_copy,
        deprecated_models,
        context_and_deadline,
        timeout_view,
        close_from_callback,
        adapter_owner_down,
        unconfirmed_close,
        owner_death,
        credential_ownership,
        credential_deadline,
        provider_cache_and_errors,
        provider_401_refresh,
        cancelled_provider_refresh,
        provider_refresh_waiters,
        late_provider_rejection,
        profile_selection,
        malformed_buffered_responses,
        cancel_cleanup,
        middleware_retry,
        middleware_boundaries,
        middleware_deadline,
        queued_owner_death,
        app_shutdown,
        status_classes,
        file_payloads
    ].

-doc "Start the supervision tree for the loopback cases.".
-spec init_per_suite(list()) -> list().
init_per_suite(Config) ->
    {ok, _} = application:ensure_all_started(anthropic),
    Config.

-doc "Leave application shutdown to Common Test after the suites finish.".
-spec end_per_suite(list()) -> ok.
end_per_suite(_) -> ok.

-doc "Consume complete buffered and lazy replies even when the peer closes each HTTP/1.1 connection.".
-spec response_before_peer_close(list()) -> ok.
response_before_peer_close(_) ->
    {ok, _} = application:ensure_all_started(cowboy),
    Route = <<"/v1/models/model_fixture">>,
    Payload = <<"{\"id\":\"model_fixture\",\"type\":\"model\"}">>,
    Step = #{
        expect => #{method => <<"GET">>},
        response => #{
            status => 200,
            headers => #{<<"content-type">> => <<"application/json">>},
            body => Payload
        }
    },
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true, max_keepalive => 1, routes => #{Route => lists:duplicate(12, Step)}
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)),
            api_key => "fixture",
            max_retries => 0
        }),
        try
            Params = #{model_id => <<"model_fixture">>},
            lists:foreach(
                fun(_) ->
                    {ok, #{<<"id">> := <<"model_fixture">>}} =
                        anthropic_client_models:retrieve(Client, Params),
                    {ok, Raw} = anthropic_client_models:retrieve(Client, Params, #{mode => raw}),
                    Payload = anthropic_response:body(Raw),
                    {ok, Body} = anthropic_client_models:retrieve(Client, Params, #{mode => lazy}),
                    try
                        {ok, Response} = anthropic_body:buffer(Body),
                        Payload = anthropic_response:body(Response)
                    after
                        ok = anthropic_body:close(Body)
                    end
                end,
                lists:seq(1, 4)
            ),
            anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "When a buffered caller dies, the driver cancels and confirms the injected transport handle.".
-spec adapter_owner_down(list()) -> ok.
adapter_owner_down(_) ->
    Parent = self(),
    Adapter = #{
        start => fun(#{ref := Ref}) ->
            Parent ! {adapter_started, Ref},
            {ok, Ref}
        end,
        cancel => fun(Ref) ->
            Parent ! {adapter_cancel, Ref},
            ok
        end,
        await_cleanup => fun(Ref) ->
            Parent ! {adapter_clean, Ref},
            ok
        end
    },
    {ok, Client} = anthropic_client:new(#{api_key => "fixture", transport => Adapter}),
    {Owner, Monitor} = spawn_monitor(fun() ->
        anthropic_client:get(Client, #{path => <<"/hold">>})
    end),
    Ref =
        receive
            {adapter_started, Id} -> Id
        after 1000 -> error(adapter_not_started)
        end,
    exit(Owner, kill),
    receive
        {'DOWN', Monitor, process, Owner, killed} -> ok
    after 1000 -> error(owner_alive)
    end,
    receive
        {adapter_cancel, Ref} -> ok
    after 1000 -> error(adapter_not_cancelled)
    end,
    receive
        {adapter_clean, Ref} -> ok
    after 1000 -> error(adapter_not_clean)
    end,
    false = anthropic_client:is_closed(Client),
    ok = anthropic_client:close(Client).

-doc "Reject a foreign context, bound settings admission, and distinguish coordinator death from close.".
-spec context_and_deadline(list()) -> ok.
context_and_deadline(_) ->
    {ok, Client} = anthropic_client:new(#{api_key => "fixture", timeout => #{total_ms => 40}}),
    #{client_context := #{coordinator := Pid} = Identity} = anthropic_client:config(Client),
    {error, client_closed} = anthropic_client:control(
        Identity#{context := make_ref()}, settings, infinity
    ),
    ok = sys:suspend(Pid),
    try
        {Elapsed, {error, timeout}} = timer:tc(
            fun() -> anthropic_client:get(Client, #{path => <<"/fixture">>}) end, millisecond
        ),
        true = Elapsed < 1000
    after
        ok = sys:resume(Pid)
    end,
    Monitor = monitor(process, Pid),
    exit(Pid, kill),
    receive
        {'DOWN', Monitor, process, Pid, killed} -> ok
    after 1000 -> error(coordinator_alive)
    end,
    {error, cleanup_timeout} = anthropic_client:close(Client),
    ok.

-doc "A middleware callback can request close and the coordinator completes it without self-wait.".
-spec close_from_callback(list()) -> ok.
close_from_callback(_) ->
    Parent = self(),
    Adapter = adapter(fun(_) ->
        Parent ! unexpected_dispatch,
        {error, unexpected_dispatch}
    end),
    {ok, Client} = anthropic_client:new(#{api_key => "fixture", transport => Adapter}),
    {ok, View} = anthropic_client:with_options(Client, #{
        middleware => [
            fun(_, _) ->
                ok = anthropic_client:close(Client),
                {error, cancelled}
            end
        ]
    }),
    {error, cancelled} = anthropic_client:get(View, #{path => <<"/fixture">>}),
    ok = anthropic_client:close(Client),
    true = anthropic_client:is_closed(View),
    receive
        unexpected_dispatch -> error(unexpected_dispatch)
    after 0 -> ok
    end.

-doc "Check the coordinator is supervised, temporary and starts without touching credentials.".
-spec supervision(list()) -> ok.
supervision(_) ->
    #{strategy := one_for_one, intensity := 3, period := 5} =
        element(1, element(2, anthropic_sup:init([]))),
    Test = self(),
    Credentials = #{
        fetch => fun(_) ->
            Test ! fetched,
            {error, unexpected_fetch}
        end
    },
    {ok, Client} = anthropic_client:new(#{credentials => Credentials}),
    #{client_context := #{coordinator := Pid}} = anthropic_client:config(Client),
    [{Id, Pid, worker, [anthropic_client]}] = [
        Child
     || {_, ChildPid, _, _} = Child <- supervisor:which_children(anthropic_sup), ChildPid =:= Pid
    ],
    {ok, #{restart := temporary, shutdown := 5000, type := worker}} =
        supervisor:get_childspec(anthropic_sup, Id),
    Monitor = monitor(process, Pid),
    ok = anthropic_client:close(Client),
    Deadline = erlang:monotonic_time(millisecond) + 5000,
    receive
        {'DOWN', Monitor, process, Pid, {shutdown, {client_closed, Id}}} -> ok;
        {'DOWN', Monitor, process, Pid, Reason} -> error({unexpected_coordinator_exit, Reason})
    after 5000 -> error(coordinator_did_not_stop)
    end,
    {error, not_found} = wait_for_child_removal(Id, Deadline),
    receive
        fetched -> error(credential_fetch_during_init)
    after 0 -> ok
    end.

-doc "Wait for the supervisor to consume the terminated temporary child's exit signal.".
-spec wait_for_child_removal(reference(), integer()) ->
    {error, not_found} | {error, {child_still_present, supervisor:child_spec()}}.
wait_for_child_removal(Id, Deadline) ->
    case supervisor:get_childspec(anthropic_sup, Id) of
        {error, not_found} = Removed ->
            Removed;
        {ok, Spec} ->
            case Deadline - erlang:monotonic_time(millisecond) of
                Remaining when Remaining > 0 ->
                    receive
                    after min(5, Remaining) -> wait_for_child_removal(Id, Deadline)
                    end;
                _ ->
                    {error, {child_still_present, Spec}}
            end
    end.

-doc "Return the same cleanup error from all views when owned transport cannot confirm close.".
-spec unconfirmed_close(list()) -> ok.
unconfirmed_close(_) ->
    Adapter = (adapter(fun(_) -> {error, unexpected_dispatch} end))#{
        ownership => owned,
        close => fun() ->
            exit(self(), kill),
            ok
        end
    },
    {ok, Client} = anthropic_client:new(#{api_key => "fixture", transport => Adapter}),
    {ok, Copy} = anthropic_client:copy(Client, #{}),
    {error, cleanup_timeout} = anthropic_client:close(Client),
    true = anthropic_client:is_closed(Copy),
    {error, cleanup_timeout} = anthropic_client:close(Copy),
    {error, client_closed} = anthropic_client:get(Copy, #{path => <<"/fixture">>}),
    ok.

-doc "Creator death leaves shared views usable; explicit close cleans the owned adapter once.".
-spec owner_death(list()) -> ok.
owner_death(_) ->
    Test = self(),
    Adapter = (adapter(fun(_) -> {error, unexpected_dispatch} end))#{
        ownership => owned,
        close => fun() ->
            Test ! owner_cleanup,
            ok
        end
    },
    {Owner, Monitor} = spawn_monitor(fun() ->
        {ok, Client} = anthropic_client:new(#{api_key => "fixture", transport => Adapter}),
        Test ! {client, Client},
        receive
            stop -> ok
        end
    end),
    Client =
        receive
            {client, Value} -> Value
        after 1000 -> error(no_client)
        end,
    {ok, Copy} = anthropic_client:copy(Client, #{}),
    Owner ! stop,
    receive
        {'DOWN', Monitor, process, Owner, normal} -> ok
    after 1000 -> error(owner_alive)
    end,
    false = anthropic_client:is_closed(Copy),
    ok = anthropic_client:close(Copy),
    receive
        owner_cleanup -> ok
    after 1000 -> error(no_owned_cleanup)
    end,
    true = anthropic_client:is_closed(Client),
    ok = anthropic_client:close(Client),
    {error, client_closed} = anthropic_client:get(Client, #{path => <<"/fixture">>}),
    receive
        owner_cleanup -> error(repeated_cleanup)
    after 0 -> ok
    end.

-doc "Close owned credentials once per context and leave a borrowed provider open.".
-spec credential_ownership(list()) -> ok.
credential_ownership(_) ->
    credential_close_case(owned),
    credential_close_case(borrowed).

-doc "Close a copy twice while checking the provider callback contract for the configured ownership.".
-spec credential_close_case(owned | borrowed) -> ok.
credential_close_case(Ownership) ->
    Test = self(),
    Provider = #{
        fetch => fun(_) ->
            Test ! unexpected_fetch,
            {error, unexpected_fetch}
        end,
        ownership => Ownership,
        close => fun() ->
            Test ! {credential_closed, Ownership},
            ok
        end
    },
    {ok, Client} = anthropic_client:new(#{credentials => Provider}),
    {ok, View} = anthropic_client:copy(Client, #{}),
    case Ownership of
        owned ->
            {error, <<"Owned credentials belong to the shared Client context">>} =
                anthropic_client:copy(View, #{api_key => "replacement"}),
            ok;
        borrowed ->
            {ok, _} = anthropic_client:copy(View, #{api_key => "replacement"}),
            ok
    end,
    ok = anthropic_client:close(View),
    ok = anthropic_client:close(Client),
    case Ownership of
        owned ->
            receive
                {credential_closed, owned} -> ok
            after 1000 -> error(missing_owned_close)
            end;
        borrowed ->
            ok
    end,
    receive
        {credential_closed, Ownership} -> error(duplicate_or_borrowed_close);
        unexpected_fetch -> error(fetch_during_config_or_close)
    after 0 -> ok
    end.

-doc "Cancel a hanging profile credential at the deadline before any transport is started.".
-spec credential_deadline(list()) -> ok.
credential_deadline(_) ->
    Test = self(),
    Provider = #{
        fetch => fun(_) ->
            Test ! {fetch, self()},
            receive
                never -> {error, unexpected_resume}
            end
        end
    },
    Adapter = adapter(fun(_) ->
        Test ! unexpected_dispatch,
        {error, unexpected_dispatch}
    end),
    {ok, Client} = anthropic_client:new(#{
        profile => <<"local">>,
        transport => Adapter,
        profiles => #{<<"local">> => #{credentials => Provider}}
    }),
    {error, timeout} = anthropic_client:get(Client, #{
        path => <<"/fixture">>, timeout => #{total_ms => 1000}
    }),
    Fetcher =
        receive
            {fetch, Pid} -> Pid
        after 0 -> error(no_fetch)
        end,
    false = is_process_alive(Fetcher),
    receive
        unexpected_dispatch -> error(late_dispatch)
    after 0 -> ok
    end,
    ok = anthropic_client:close(Client).

-doc "Map pinned generic status classes while preserving the parsed-mode error shape.".
-spec status_classes(list()) -> ok.
status_classes(_) ->
    Cases = [
        {400, bad_request},
        {401, authentication},
        {402, payment_required},
        {403, permission_denied},
        {404, not_found},
        {408, request_timeout},
        {409, conflict},
        {412, precondition_failed},
        {413, content_too_large},
        {422, unprocessable_entity},
        {429, rate_limit},
        {431, request_header_fields_too_large},
        {499, client_closed_request},
        {500, internal_server},
        {501, http_not_implemented},
        {503, service_unavailable},
        {504, gateway_timeout},
        {529, overloaded},
        {418, api_status}
    ],
    lists:foreach(
        fun({Status, Class}) ->
            Adapter = adapter(fun(#{owner := Owner, ref := Ref}) ->
                Owner !
                    {anthropic_transport, Ref,
                        {ok, #{
                            status => Status,
                            headers => [#{name => <<"request-id">>, value => <<"fixture-id">>}],
                            body => <<"{\"error\":{\"message\":\"fixture\"}}">>
                        }}},
                {ok, Ref}
            end),
            {ok, Client} = anthropic_client:new(#{
                api_key => "fixture", transport => Adapter, max_retries => 0
            }),
            {error,
                {http_error, #{
                    status := Status,
                    class := Class,
                    request_id := "fixture-id",
                    body := #{<<"error">> := #{<<"message">> := <<"fixture">>}}
                }}} =
                anthropic_client:get(Client, #{path => <<"/fixture">>, mode => with_metadata}),
            {error, {http_error, Parsed}} = anthropic_client:get(Client, #{path => <<"/fixture">>}),
            false = maps:is_key(class, Parsed),
            ok = anthropic_client:close(Client)
        end,
        Cases
    ).

-doc "Read named bytes and nested files, and refuse directories or symlinks as single-file payloads.".
-spec file_payloads(list()) -> ok.
file_payloads(Config) ->
    Root = filename:join(proplists:get_value(priv_dir, Config), "payload"),
    Nested = filename:join(Root, "nested"),
    File = filename:join(Nested, "sample.txt"),
    ok = filelib:ensure_dir(File),
    ok = file:write_file(File, <<"fixture">>),
    {ok, #{filename := <<"sample.txt">>, content := <<"fixture">>}} =
        anthropic_files:file_from_path(File),
    {ok, [#{filename := <<"payload/nested/sample.txt">>, content := <<"fixture">>}]} =
        anthropic_files:files_from_dir(Root),
    {error, unsupported_file_type} = anthropic_files:file_from_path(Root),
    Link = filename:join(Root, "link"),
    ok = file:make_symlink(File, Link),
    {error, unsupported_file_type} = anthropic_files:files_from_dir(Root),
    ok = file:delete(Link).

-doc "Closing the client interrupts startup; the operation result follows its cleanup acknowledgement.".
-spec cancel_cleanup(list()) -> ok.
cancel_cleanup(_) ->
    Test = self(),
    Adapter = #{
        start => fun(#{ref := Ref}) ->
            Test ! {started, Ref},
            receive
                never -> {error, unexpected_resume}
            end
        end,
        cancel => fun(Ref) ->
            Test ! {cancel, Ref},
            ok
        end,
        await_cleanup => fun(Ref) ->
            Test ! {clean, Ref},
            ok
        end,
        close => fun() ->
            Test ! borrowed_close,
            ok
        end
    },
    {ok, Client} = anthropic_client:new(#{api_key => "fixture", transport => Adapter}),
    {ok, Copy} = anthropic_client:copy(Client, #{}),
    Caller = spawn(fun() ->
        Test ! {result, anthropic_client:get(Client, #{path => <<"/fixture">>})}
    end),
    Ref =
        receive
            {started, R} -> R
        after 1000 -> error(no_attempt)
        end,
    ok = anthropic_client:close(Client),
    receive
        {cancel, Ref} -> ok
    after 1000 -> error(no_cancel)
    end,
    receive
        {clean, Ref} -> ok
    after 1000 -> error(no_cleanup_ack)
    end,
    receive
        {result, {error, cancelled}} -> ok
    after 1000 -> error({no_caller_result, Caller})
    end,
    true = anthropic_client:is_closed(Copy),
    ok = anthropic_client:close(Copy),
    receive
        borrowed_close -> error(closed_borrowed_adapter)
    after 0 -> ok
    end.

-doc "Give each retry a fresh one-shot middleware continuation and report real transport attempts.".
-spec middleware_retry(list()) -> ok.
middleware_retry(_) ->
    Test = self(),
    Adapter = adapter(fun(#{attempt := Number, owner := Owner, ref := Ref}) ->
        Test ! {sent, Number},
        Status =
            case Number of
                0 -> 429;
                1 -> 200
            end,
        Owner !
            {anthropic_transport, Ref,
                {ok, #{
                    status => Status,
                    headers => [#{name => <<"retry-after-ms">>, value => <<"1">>}],
                    body => <<"{\"ok\":true}">>
                }}},
        {ok, Ref}
    end),
    Hook = fun(#{retries_taken := Count} = Request, Next) ->
        Test ! {hook_retry, Count},
        Result = Next(Request),
        {error, {callback_failed, middleware}} = Next(Request),
        Result
    end,
    {ok, Client} = anthropic_client:new(#{
        api_key => "fixture",
        transport => Adapter,
        middleware => [Hook],
        tracing => fun(Event) ->
            Test ! {trace, Event},
            ok
        end
    }),
    {ok, #{<<"ok">> := true}} = anthropic_client:get(Client, #{path => <<"/fixture">>}),
    receive
        {hook_retry, 0} -> ok
    after 0 -> error(no_initial_hook)
    end,
    receive
        {hook_retry, 1} -> ok
    after 0 -> error(no_retry_hook)
    end,
    receive
        {sent, 0} -> ok
    after 0 -> error(no_first_attempt)
    end,
    receive
        {sent, 1} -> ok
    after 0 -> error(no_retry)
    end,
    receive
        {sent, _} -> error(extra_wire_attempt)
    after 0 -> ok
    end,
    receive
        {trace, #{event := attempt_stop, attempt := 0, wire := true}} -> ok
    after 0 -> error(no_trace)
    end,
    ok = anthropic_client:close(Client).

-doc "Middleware can replace a query, short-circuit the wire, and reject a protected rewrite.".
-spec middleware_boundaries(list()) -> ok.
middleware_boundaries(_) ->
    Test = self(),
    Adapter = adapter(fun(#{owner := Owner, ref := Ref, url := Url}) ->
        Test ! {middleware_wire_url, Url},
        Owner ! {anthropic_transport, Ref, {ok, #{status => 200, headers => [], body => <<"{}">>}}},
        {ok, Ref}
    end),
    Rewrite = fun(Request, Next) ->
        Next(Request#{query => [#{name => <<"rewritten">>, value => <<"yes">>}]})
    end,
    {ok, Client} = anthropic_client:new(#{
        api_key => "fixture",
        base_url => "http://fixture.invalid",
        transport => Adapter,
        default_query => [#{name => <<"default">>, value => <<"yes">>}],
        middleware => [Rewrite],
        tracing => fun(Event) ->
            Test ! {trace_boundary, Event},
            ok
        end
    }),
    Request = #{
        path => <<"/fixture?uri=yes">>,
        query => [#{name => <<"obsolete">>, value => <<"yes">>}]
    },
    try
        {ok, #{}} = anthropic_client:get(Client, Request),
        receive
            {middleware_wire_url,
                <<"http://fixture.invalid/fixture?uri=yes&default=yes&rewritten=yes">>} ->
                ok;
            {middleware_wire_url, Other} ->
                error({unexpected_query, Other})
        after 1000 -> error(no_middleware_rewrite)
        end,
        receive
            {trace_boundary, #{event := attempt_stop, wire := true}} -> ok
        after 1000 -> error(missing_wire_trace)
        end,
        Synthetic = fun(_, _) ->
            {ok, #{status => 200, headers => [], body => <<"{\"local\":true}">>}}
        end,
        {ok, Short} = anthropic_client:copy(Client, #{middleware => [Synthetic]}),
        {ok, #{<<"local">> := true}} = anthropic_client:get(Short, Request),
        receive
            {trace_boundary, #{event := attempt_stop, wire := false}} -> ok
        after 1000 -> error(missing_short_circuit_trace)
        end,
        Invalid = fun(R, Next) ->
            Next(R#{headers => [#{name => <<"Authorization">>, value => <<"invalid">>}]})
        end,
        {ok, Forbidden} = anthropic_client:copy(Client, #{middleware => [Invalid]}),
        {error, {invalid_option, headers}} = anthropic_client:get(Forbidden, Request),
        Throwing = fun
            (#{path := <<"http://fixture.invalid/failure">>}, _) ->
                Test ! middleware_attempted,
                error(fixture_exception);
            (R, Next) ->
                Next(R)
        end,
        {ok, Broken} = anthropic_client:copy(Client, #{middleware => [Throwing]}),
        {error, {callback_failed, middleware}} =
            anthropic_client:get(Broken, Request#{path := <<"/failure">>}),
        receive
            middleware_attempted -> ok
        after 1000 -> error(no_callback_attempt)
        end,
        receive
            {middleware_wire_url, _} -> error(unexpected_middleware_wire);
            middleware_attempted -> error(retried_callback_exception)
        after 0 -> ok
        end
    after
        ok = anthropic_client:close(Client)
    end.

-doc "A middleware's shortened total bounds transport and stops further SDK retries.".
-spec middleware_deadline(list()) -> ok.
middleware_deadline(_) ->
    Test = self(),
    Adapter = adapter(fun(_) ->
        Test ! timeout_wire,
        {ok, make_ref()}
    end),
    Hook = fun(R, Next) -> Next(R#{timeout => #{total_ms => 100}}) end,
    {ok, Client} = anthropic_client:new(#{
        api_key => "fixture",
        transport => Adapter,
        middleware => [Hook],
        timeout => #{total_ms => 1500},
        max_retries => 2
    }),
    try
        {Elapsed, {error, timeout}} = timer:tc(anthropic_client, get, [
            Client, #{path => <<"/fixture">>}
        ]),
        true = Elapsed < 800000,
        receive
            timeout_wire -> ok
        after 0 -> error(no_timeout_wire)
        end,
        receive
            timeout_wire -> error(retried_after_total)
        after 0 -> ok
        end
    after
        ok = anthropic_client:close(Client)
    end.

-doc "Reclaim a dead waiter's slot and stop its driver while the admitted request is still active.".
-spec queued_owner_death(list()) -> ok.
queued_owner_death(_) ->
    Test = self(),
    Adapter = adapter(fun(#{owner := Owner, ref := Ref}) ->
        Test ! {queued_wire, Owner, Ref},
        {ok, Ref}
    end),
    {ok, Client} = anthropic_client:new(#{
        api_key => "fixture",
        transport => Adapter,
        max_retries => 0,
        transport_limits => #{max_requests => 1, pool_wait => true, max_waiters => 1}
    }),
    #{client_context := #{coordinator := Coord}} = anthropic_client:config(Client),
    Request = #{path => <<"/fixture">>},
    First = spawn(fun() -> Test ! {first_queued, anthropic_client:get(Client, Request)} end),
    try
        {Owner, Ref} =
            receive
                {queued_wire, O, R} -> {O, R}
            after 1000 -> error(no_first_wire)
            end,
        Second = spawn(fun() -> anthropic_client:get(Client, Request) end),
        Driver = queued_driver(Coord, erlang:monotonic_time(millisecond) + 1000),
        Down = monitor(process, Driver),
        exit(Second, kill),
        receive
            {'DOWN', Down, process, Driver, _} -> ok
        after 1000 -> error(queued_driver_alive)
        end,
        #{admissions := []} = sys:get_state(Coord),
        {error, timeout} = anthropic_client:get(Client, Request#{timeout => #{total_ms => 40}}),
        Owner ! {anthropic_transport, Ref, {ok, #{status => 200, headers => [], body => <<"{}">>}}},
        receive
            {first_queued, {ok, #{}}} -> ok
        after 1000 -> error(first_interrupted)
        end,
        receive
            {queued_wire, _, _} -> error(expired_waiter_sent)
        after 0 -> ok
        end
    after
        ok = anthropic_client:close(Client),
        exit(First, kill)
    end.

-doc "Observe the queued buffered driver before killing its original owner.".
-spec queued_driver(pid(), integer()) -> pid().
queued_driver(Coord, Deadline) ->
    case sys:get_state(Coord) of
        #{admissions := [#{from := {Pid, _}}]} ->
            Pid;
        #{admissions := []} ->
            true = erlang:monotonic_time(millisecond) < Deadline,
            receive
            after 2 -> queued_driver(Coord, Deadline)
            end
    end.

-doc "Application shutdown closes owned adapter and provider exactly once and leaves borrowed resources open.".
-spec app_shutdown(list()) -> ok.
app_shutdown(_) ->
    Test = self(),
    Adapter = adapter(fun(_) -> {error, unused} end),
    Owned = Adapter#{
        ownership => owned,
        close => fun() ->
            Test ! owned_adapter_closed,
            ok
        end
    },
    Borrowed = Adapter#{
        close => fun() ->
            Test ! borrowed_adapter_closed,
            ok
        end
    },
    Provider = #{
        ownership => owned,
        fetch => fun(_) -> {error, unused} end,
        close => fun() ->
            Test ! owned_provider_closed,
            ok
        end
    },
    {ok, _} = anthropic_client:new(#{credentials => Provider, transport => Owned}),
    {ok, _} = anthropic_client:new(#{api_key => "fixture", transport => Borrowed}),
    try
        ok = application:stop(anthropic),
        receive
            owned_adapter_closed -> ok
        after 0 -> error(owned_adapter_open)
        end,
        receive
            owned_provider_closed -> ok
        after 0 -> error(owned_provider_open)
        end,
        receive
            borrowed_adapter_closed -> error(closed_borrowed_adapter);
            owned_adapter_closed -> error(double_adapter_close);
            owned_provider_closed -> error(double_provider_close)
        after 0 -> ok
        end
    after
        {ok, _} = application:ensure_all_started(anthropic)
    end.

-doc "Wrap a fake starter with deterministic cancel and cleanup callbacks.".
-spec adapter(fun((anthropic_transport_adapter:attempt()) -> {ok, term()} | {error, atom()})) ->
    anthropic_transport_adapter:adapter().
adapter(Start) ->
    #{start => Start, cancel => fun(_) -> ok end, await_cleanup => fun(_) -> ok end}.

-doc "OTP status cannot expose a synthetic credential or callback closure payload.".
-spec redacted_status(list()) -> ok.
redacted_status(_) ->
    Marker = <<"secret-fixture-marker">>,
    Hook = fun(_) ->
        self() ! Marker,
        ok
    end,
    {ok, Client} = anthropic_client:new(#{api_key => binary_to_list(Marker), tracing => Hook}),
    #{client_context := #{coordinator := Pid}} = anthropic_client:config(Client),
    nomatch = binary:match(iolist_to_binary(io_lib:format("~p", [sys:get_status(Pid)])), Marker),
    Redacted = anthropic_client:format_status(#{
        state => #{context => make_ref(), closed => false, credentials => Marker},
        log => [Marker],
        message => Marker,
        reason => {failure, Marker}
    }),
    nomatch = binary:match(iolist_to_binary(io_lib:format("~p", [Redacted])), Marker),
    ok = logger:add_handler(anthropic_fixture_diagnostics, ?MODULE, #{
        config => #{owner => self(), coordinator => Pid}
    }),
    try
        _ = sys:replace_state(Pid, fun(State) -> State#{requests := Marker} end),
        {error, client_closed} = anthropic_client:get(Client, #{path => <<"/fixture">>}),
        receive
            {coordinator_report, Report} ->
                nomatch = binary:match(iolist_to_binary(io_lib:format("~p", [Report])), Marker),
                ok
        after 2000 -> error(no_crash_report)
        end
    after
        ok = logger:remove_handler(anthropic_fixture_diagnostics)
    end.

-doc "Capture fixture coordinator termination and structured model warnings used by these tests.".
-spec log(logger:log_event(), #{config := #{owner := pid(), coordinator => pid()}}) -> ok.
log(
    #{msg := {report, #{label := {gen_server, terminate}} = Report}, meta := #{pid := Pid}},
    #{config := #{owner := Owner, coordinator := Pid}}
) ->
    Owner ! {coordinator_report, Report},
    ok;
log(
    #{msg := {report, #{event := anthropic_model_deprecated} = Report}},
    #{config := #{owner := Owner}}
) ->
    Owner ! {model_warning, Report},
    ok;
log(_, _) ->
    ok.

-doc "Lose the coordinator after response delivery but before release for both public request paths.".
-spec release_failure(list()) -> ok.
release_failure(_) ->
    release_case(buffered),
    release_case(sse).

-doc "Suspend the coordinator, finish the wire response, and wait for the release call before killing it.".
-spec release_case(buffered | sse) -> ok.
release_case(Mode) ->
    {ok, _} = application:ensure_all_started(cowboy),
    Fixture = anthropic_https_fixture:start(#{plain_http => true, observer => self()}),
    {ok, Client} = anthropic_client:new(#{
        api_key => "fixture", base_url => binary_to_list(maps:get(url, Fixture)), max_retries => 0
    }),
    #{client_context := #{coordinator := Pid}} = anthropic_client:config(Client),
    Parent = self(),
    Ref = make_ref(),
    Reader = spawn(fun() -> Parent ! {Ref, read_release_case(Client, Mode, Ref, Parent)} end),
    try
        Peer =
            receive
                {fixture_request, Handler, _} -> Handler
            after 2000 -> error(no_request)
            end,
        prepare_release(Mode, Reader, Ref),
        ok = sys:suspend(Pid),
        _ =
            case Mode of
                buffered ->
                    Peer ! release;
                sse ->
                    Peer !
                        {finish, <<"event: message_stop\ndata: {\"type\":\"message_stop\"}\n\n">>}
            end,
        await_release(Pid, erlang:monotonic_time(millisecond) + 2000),
        exit(Pid, kill),
        receive
            {Ref, {error, cleanup_timeout}} -> ok
        after 2000 -> error(lost_cleanup_failure)
        end
    after
        exit(Reader, kill),
        exit(Pid, kill),
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Read a public buffered or SSE result under the test's release barrier.".
-spec read_release_case(anthropic_client:client(), buffered | sse, reference(), pid()) ->
    anthropic_http:dispatch_result()
    | {ok, anthropic_stream:event(), anthropic_stream:stream()}
    | eos.
read_release_case(Client, buffered, _, _) ->
    anthropic_client:get(Client, #{path => <<"/v1/hold">>});
read_release_case(Client, sse, Ref, Parent) ->
    {ok, Stream} = anthropic_client_messages:create(Client, #{
        model => <<"fixture">>, max_tokens => 1, messages => [], stream => true
    }),
    Parent ! {ready, Ref},
    receive
        {read, Ref} -> anthropic_stream:next(Stream)
    end.

-doc "Wait for SSE handoff before suspending the coordinator.".
-spec prepare_release(buffered | sse, pid(), reference()) -> ok.
prepare_release(buffered, _, _) ->
    ok;
prepare_release(sse, Reader, Ref) ->
    receive
        {ready, Ref} ->
            Reader ! {read, Ref},
            ok
    after 2000 -> error(no_handoff)
    end.

-doc "Observe the exact checkin barrier without sleeping through a race.".
-spec await_release(pid(), integer()) -> ok.
await_release(Pid, Deadline) ->
    {messages, Messages} = process_info(Pid, messages),
    case
        lists:any(
            fun
                ({'$gen_call', _, {_, {checkin, _, true}}}) -> true;
                (_) -> false
            end,
            Messages
        )
    of
        true ->
            ok;
        false ->
            true = erlang:monotonic_time(millisecond) < Deadline,
            timer:sleep(1),
            await_release(Pid, Deadline)
    end.

-doc "A queue with no total deadline can hold an admission beyond the service-call timeout.".
-spec long_pool_budget(list()) -> ok.
long_pool_budget(_) ->
    Parent = self(),
    Adapter = adapter(fun(#{owner := Owner, ref := Ref}) ->
        Parent ! {started, Owner, Ref},
        {ok, Ref}
    end),
    {ok, Client} = anthropic_client:new(#{
        api_key => "fixture",
        transport => Adapter,
        transport_limits => #{max_requests => 1, pool_wait => true, max_waiters => 1}
    }),
    First = spawn(fun() ->
        Parent ! {first, anthropic_client:get(Client, #{path => <<"/first">>})}
    end),
    {Receiver, R1} =
        receive
            {started, P1, Ref1} -> {P1, Ref1}
        after 2000 -> error(no_first)
        end,
    Second = spawn(fun() ->
        Parent ! {second, anthropic_client:get(Client, #{path => <<"/second">>})}
    end),
    try
        receive
            {second, _} -> error(queue_clipped)
        after 5200 -> ok
        end,
        Reply = {ok, #{status => 200, headers => [], body => <<"{}">>}},
        Receiver ! {anthropic_transport, R1, Reply},
        receive
            {first, {ok, #{}}} -> ok
        after 2000 -> error(no_first_result)
        end,
        receive
            {started, P2, R2} -> P2 ! {anthropic_transport, R2, Reply}
        after 2000 -> error(no_second)
        end,
        receive
            {second, {ok, #{}}} -> ok
        after 2000 -> error(no_second_result)
        end
    after
        exit(First, kill),
        exit(Second, kill),
        ok = anthropic_client:close(Client)
    end.

-doc "Traces cannot exceed total budget, and a trace exception does not change the request result.".
-spec trace_deadline(list()) -> ok.
trace_deadline(_) ->
    Parent = self(),
    Adapter = adapter(fun(#{owner := Receiver, ref := Ref}) ->
        Parent ! sent,
        Receiver !
            {anthropic_transport, Ref, {ok, #{status => 200, headers => [], body => <<"{}">>}}},
        {ok, Ref}
    end),
    {ok, Client} = anthropic_client:new(#{api_key => "fixture", transport => Adapter}),
    {ok, Expiring} = anthropic_client:copy(Client, #{
        timeout => #{total_ms => 35},
        tracing => fun(Event) ->
            Parent ! {trace_started, maps:get(event, Event)},
            timer:sleep(300),
            ok
        end
    }),
    {error, timeout} = anthropic_client:get(Expiring, #{path => <<"/fixture">>}),
    receive
        {trace_started, operation_start} -> ok
    after 1000 -> error(no_opening_trace)
    end,
    receive
        sent -> error(sent_after_deadline);
        {trace_started, _} -> error(trace_after_deadline)
    after 0 -> ok
    end,
    {ok, Throwing} = anthropic_client:copy(Client, #{
        tracing => fun(Event) ->
            case maps:get(event, Event) of
                operation_start -> error(fixture_trace);
                _ -> ok
            end
        end
    }),
    {ok, #{}} = anthropic_client:get(Throwing, #{path => <<"/fixture">>}),
    receive
        sent -> ok
    after 1000 -> error(no_successful_request)
    end,
    ok = anthropic_client:close(Client).

-doc "Copy inherits untouched deadline phases, allows deliberate clearing, and preserves the parent.".
-spec timeout_view(list()) -> ok.
timeout_view(_) ->
    Test = self(),
    Adapter = adapter(fun(#{owner := Owner, ref := Ref, deadline_ms := Deadline}) ->
        Test ! {timeout_wire, Deadline},
        Owner ! {anthropic_transport, Ref, {ok, #{status => 200, headers => [], body => <<"{}">>}}},
        {ok, Ref}
    end),
    {ok, Client} = anthropic_client:new(#{
        api_key => "fixture",
        base_url => "http://fixture.invalid",
        transport => Adapter,
        timeout => #{connect_ms => 100, receive_ms => 200, total_ms => 0}
    }),
    Request = #{path => <<"/fixture">>},
    try
        {ok, Limited} = anthropic_client:copy(Client, #{timeout => #{receive_ms => 300}}),
        {error, timeout} = anthropic_client:get(Limited, Request),
        receive
            {timeout_wire, _} -> error(deadline_discarded)
        after 0 -> ok
        end,
        {ok, Unlimited} = anthropic_client:copy(Limited, #{
            connect_timeout => 400, timeout => #{total_ms => undefined}
        }),
        #{connect_timeout := 400, timeout := Phases} = anthropic_client:config(Unlimited),
        #{receive_ms := 300, total_ms := undefined} = Phases,
        false = maps:is_key(connect_ms, Phases),
        {ok, #{}} = anthropic_client:get(Unlimited, Request),
        receive
            {timeout_wire, undefined} -> ok
        after 1000 -> error(no_unlimited_call)
        end,
        {ok, Reauthenticated} = anthropic_client:copy(Client, #{
            auth_token => "fixture-view", timeout => #{total_ms => undefined}
        }),
        #{timeout := #{connect_ms := 100, receive_ms := 200, total_ms := undefined}} =
            anthropic_client:config(Reauthenticated),
        {error, timeout} = anthropic_client:get(Client, Request),
        {error, <<"Invalid or conflicting timeout settings">>} = anthropic_client:copy(Client, #{
            recv_timeout => 10, timeout => #{receive_ms => 20}
        }),
        ok
    after
        ok = anthropic_client:close(Client)
    end.

-doc "Observe HTTP/1.1 keepalive reuse, confirmed idle expiry, and a new physical connection.".
-spec idle_pool_expiry(list()) -> ok.
idle_pool_expiry(_) ->
    {ok, _} = application:ensure_all_started(cowboy),
    Reply = #{response => #{status => 200, headers => #{}, body => <<"{}">>}},
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true, observer => self(), routes => #{<<"/pool">> => [Reply, Reply, Reply]}
    }),
    Opts = #{
        api_key => "fixture",
        base_url => binary_to_list(maps:get(url, Fixture)),
        max_retries => 0
    },
    {error, _} = anthropic_client:new(Opts#{
        transport_limits => #{max_connections => 1, max_idle_connections => 2}
    }),
    {ok, Client} = anthropic_client:new(Opts#{
        transport_limits => #{
            max_connections => 1, max_idle_connections => 1, keepalive_expiry_ms => 1500
        }
    }),
    Request = #{path => <<"/pool">>},
    try
        {ok, #{}} = anthropic_client:get(Client, Request),
        First = pool_peer(),
        Monitor = monitor(process, First),
        {ok, #{}} = anthropic_client:get(Client, Request),
        First = pool_peer(),
        receive
            {'DOWN', Monitor, process, First, _} -> ok
        after 4000 -> error(idle_connection_retained)
        end,
        {ok, #{}} = anthropic_client:get(Client, Request),
        true = First =/= pool_peer(),
        ok = anthropic_https_fixture:assert_complete(Fixture)
    after
        ok = anthropic_client:close(Client),
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Expire an HTTP/1.1 connection waiter without interrupting the admitted wire request.".
-spec http1_queue_deadline(list()) -> ok.
http1_queue_deadline(_) ->
    {ok, _} = application:ensure_all_started(cowboy),
    Fixture = anthropic_https_fixture:start(#{plain_http => true, observer => self()}),
    {ok, Client} = anthropic_client:new(#{
        api_key => "fixture",
        base_url => binary_to_list(maps:get(url, Fixture)),
        max_retries => 0,
        transport_limits => #{
            max_requests => 2, max_connections => 1, pool_wait => true, max_waiters => 1
        }
    }),
    Test = self(),
    Path = <<"/v1/hold">>,
    try
        spawn_link(fun() -> Test ! {first_http1, anthropic_client:get(Client, #{path => Path})} end),
        Handler =
            receive
                {fixture_request, Peer, #{version := 'HTTP/1.1', path := Path}} -> Peer
            after 1000 -> error(no_http1_request)
            end,
        {error, timeout} = anthropic_client:get(Client, #{
            path => Path, timeout => #{total_ms => 300}
        }),
        receive
            {fixture_request, _, _} -> error(expired_waiter_sent)
        after 0 -> ok
        end,
        Handler ! release,
        receive
            {first_http1, {error, {invalid_response, <<"released">>}}} -> ok
        after 1000 -> error(first_http1_interrupted)
        end
    after
        ok = anthropic_client:close(Client),
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Read the physical connection PID from Cowboy's observed request.".
-spec pool_peer() -> pid().
pool_peer() ->
    receive
        {fixture_request, _, #{connection := Connection}} -> Connection
    after 1000 -> error(no_pool_capture)
    end.

-doc "Exercise all public method wrappers with request bytes, ordered query, protected auth and metadata.".
-spec wire_methods(list()) -> ok.
wire_methods(_) ->
    {ok, _} = application:ensure_all_started(cowboy),
    Cases = [
        {get, <<"GET">>},
        {post, <<"POST">>},
        {put, <<"PUT">>},
        {patch, <<"PATCH">>},
        {delete, <<"DELETE">>}
    ],
    Reply = #{status => 200, headers => #{<<"request-id">> => <<"req_fixture">>}, body => <<"{}">>},
    Steps = [
        #{
            expect => #{
                method => Wire,
                query => <<"x=first&x=second">>,
                headers => #{<<"authorization">> => <<"Bearer fixture">>},
                body =>
                    case Method of
                        get -> <<>>;
                        _ -> <<"{\"test\":true}">>
                    end
            },
            response => Reply
        }
     || {Method, Wire} <- Cases
    ],
    Fixture = anthropic_https_fixture:start(#{plain_http => true, routes => #{<<"/wire">> => Steps}}),
    {ok, Client} = anthropic_client:new(#{
        api_key => "fixture",
        base_url => binary_to_list(maps:get(url, Fixture)),
        max_retries => 0
    }),
    try
        lists:foreach(
            fun({Method, _}) ->
                Options = #{
                    path => <<"/wire">>,
                    mode => with_metadata,
                    query => [
                        #{name => <<"x">>, value => <<"first">>},
                        #{name => <<"x">>, value => <<"second">>}
                    ]
                },
                Request =
                    case Method of
                        get -> Options;
                        _ -> Options#{body => #{bytes => <<"{\"test\":true}">>}}
                    end,
                {ok, #{value := #{}, metadata := #{status := 200, request_id := <<"req_fixture">>}}} =
                    apply(anthropic_client, Method, [Client, Request])
            end,
            Cases
        ),
        ok = anthropic_https_fixture:assert_complete(Fixture)
    after
        ok = anthropic_client:close(Client),
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Verify the pinned deprecation entries and a current-model control through public Messages creation.".
-spec deprecated_models(list()) -> ok.
deprecated_models(_) ->
    Adapter = adapter(fun(#{owner := Owner, ref := Ref}) ->
        Owner ! {anthropic_transport, Ref, {ok, #{status => 200, headers => [], body => <<"{}">>}}},
        {ok, Ref}
    end),
    {ok, Client} = anthropic_client:new(#{
        api_key => "fixture", transport => Adapter, base_url => "http://fixture.invalid"
    }),
    ok = logger:add_handler(anthropic_fixture_models, ?MODULE, #{config => #{owner => self()}}),
    Params = #{max_tokens => 8, messages => [#{role => <<"user">>, content => <<"fixture">>}]},
    try
        lists:foreach(
            fun({Model, Date}) ->
                {ok, #{}} = anthropic_client_messages:create(Client, Params#{model => Model}),
                receive
                    {model_warning, #{model := Model, end_of_life := Date}} -> ok
                after 1000 -> error({missing_model_warning, Model})
                end
            end,
            [
                {<<"claude-mythos-preview">>, <<"2026-06-30">>},
                {<<"claude-opus-4-5">>, <<"2027-01-22">>},
                {<<"claude-opus-4-5-20251101">>, <<"2027-01-22">>}
            ]
        ),
        {ok, #{}} = anthropic_client_messages:create(Client, Params#{model => <<"fixture-current">>}),
        receive
            {model_warning, Report} -> error({unexpected_model_warning, Report})
        after 0 -> ok
        end
    after
        ok = logger:remove_handler(anthropic_fixture_models),
        ok = anthropic_client:close(Client)
    end.

-doc "Copy preserves the original request and independently replaces inherited duplicate queries and headers.".
-spec ordered_request_copy(list()) -> ok.
ordered_request_copy(_) ->
    Test = self(),
    Adapter = adapter(fun(
        #{owner := Owner, ref := Ref, url := Url, headers := Headers, body := Body}
    ) ->
        Test ! {copy_wire, Url, Headers, Body},
        Owner ! {anthropic_transport, Ref, {ok, #{status => 200, headers => [], body => <<"{}">>}}},
        {ok, Ref}
    end),
    {ok, Client} = anthropic_client:new(#{
        api_key => "fixture",
        transport => Adapter,
        base_url => "http://fixture.invalid",
        default_query => [
            #{name => <<"x">>, value => <<"from-client">>},
            #{name => <<"x">>, value => <<"second-client">>},
            #{name => <<"remove">>, value => <<"from-client">>}
        ],
        default_headers => [
            #{name => <<"x-retain">>, value => <<"client">>},
            #{name => <<"x-remove">>, value => <<"client">>}
        ]
    }),
    Original = #{
        method => post, path => <<"/old?x=path&keep=yes">>, body => #{bytes => <<"original">>}
    },
    try
        {ok, Copy} = anthropic_client:copy_request(Original, #{
            path => <<"/new?x=path&keep=yes">>,
            query => [
                #{name => <<"x">>, value => <<"one">>},
                #{name => <<"x">>, value => <<"two">>},
                #{name => <<"remove">>, value => omit}
            ],
            headers => [#{name => <<"X-Remove">>, value => omit}],
            body => #{bytes => <<"copy">>}
        }),
        {ok, #{}} = anthropic_client:request(Client, Copy),
        {ok, #{}} = anthropic_client:request(Client, Original),
        receive
            {copy_wire, <<"http://fixture.invalid/new?keep=yes&x=one&x=two">>, Headers, <<"copy">>} ->
                [<<"client">>] = [V || #{name := <<"x-retain">>, value := V} <- Headers],
                [] = [V || #{name := <<"x-remove">>, value := V} <- Headers]
        after 1000 -> error(no_copy_request)
        end,
        receive
            {copy_wire,
                <<"http://fixture.invalid/old?keep=yes&x=from-client&x=second-client&remove=from-client">>,
                OriginalHeaders, <<"original">>} ->
                [<<"client">>] = [V || #{name := <<"x-remove">>, value := V} <- OriginalHeaders],
                ok
        after 1000 -> error(no_original_request)
        end
    after
        ok = anthropic_client:close(Client)
    end.

-doc "Validate rejected provider tokens and isolate valid caches by provider and effective origin.".
-spec provider_cache_and_errors(list()) -> ok.
provider_cache_and_errors(_) ->
    Parent = self(),
    Adapter = adapter(fun(#{owner := Receiver, ref := Ref, headers := Headers}) ->
        [Auth] = [Value || #{name := <<"authorization">>, value := Value} <- Headers],
        Parent ! {sent_auth, Auth},
        Receiver !
            {anthropic_transport, Ref, {ok, #{status => 200, headers => [], body => <<"{}">>}}},
        {ok, Ref}
    end),
    Source = provider(Parent, <<"source">>),
    Other = provider(Parent, <<"other">>),
    {ok, Client} = anthropic_client:new(#{
        transport => Adapter,
        base_url => "https://one.invalid",
        profile => <<"fixture">>,
        profiles => #{<<"fixture">> => #{credentials => Source}}
    }),
    {ok, NewOrigin} = anthropic_client:copy(Client, #{base_url => "https://two.invalid"}),
    {ok, NewSource} = anthropic_client:copy(Client, #{credentials => Other}),
    Options = #{path => <<"/fixture">>, max_retries => 0},
    try
        {ok, #{}} = anthropic_client:get(Client, Options),
        provider_observation(<<"https://one.invalid">>, <<"source">>),
        {ok, #{}} = anthropic_client:get(Client, Options),
        receive
            {sent_auth, <<"Bearer source">>} -> ok
        after 1000 -> error(no_cached_auth)
        end,
        {ok, #{}} = anthropic_client:get(NewOrigin, Options),
        provider_observation(<<"https://two.invalid">>, <<"source">>),
        {ok, #{}} = anthropic_client:get(NewSource, Options),
        provider_observation(<<"https://one.invalid">>, <<"other">>),
        lists:foreach(
            fun(Token) ->
                Bad = #{fetch => fun(_) -> {ok, Token} end},
                {ok, Rejected} = anthropic_client:copy(Client, #{credentials => Bad}),
                {error, {callback_failed, credentials}} = anthropic_client:get(Rejected, Options)
            end,
            [
                #{token => <<"expired">>, expires_at_ms => 0},
                #{
                    token => <<"invalid\r\nvalue">>,
                    expires_at_ms => erlang:system_time(millisecond) + 10000
                }
            ]
        ),
        receive
            {sent_auth, _} -> error(rejected_token_sent);
            {provider_fetch, _, _} -> error(unexpected_fetch)
        after 0 -> ok
        end
    after
        ok = anthropic_client:close(Client)
    end.

-doc "Supply a fake provider payload with an observable fetch origin.".
-spec provider(pid(), binary()) -> anthropic_client:credentials().
provider(Parent, Token) ->
    #{
        fetch => fun(#{base_url := Origin}) ->
            Parent ! {provider_fetch, Origin, Token},
            {ok, #{token => Token, expires_at_ms => erlang:system_time(millisecond) + 30000}}
        end
    }.

-doc "Require a distinct provider fetch and its matching observed wire credential.".
-spec provider_observation(<<_:152>>, <<_:40, _:_*8>>) -> ok.
provider_observation(Origin, Token) ->
    receive
        {provider_fetch, Origin, Token} -> ok
    after 1000 -> error(no_provider_fetch)
    end,
    receive
        {sent_auth, <<"Bearer ", Token/binary>>} -> ok
    after 1000 -> error(no_provider_auth)
    end.

-doc "A provider 401 refreshes once within the SDK retry budget; zero retries preserves the response.".
-spec provider_401_refresh(list()) -> ok.
provider_401_refresh(_) ->
    provider_refresh_case(0),
    provider_refresh_case(1).

-doc "Owner death and deadline expiry during a 401 refresh prevent late sends and cache publication.".
-spec cancelled_provider_refresh(list()) -> ok.
cancelled_provider_refresh(_) ->
    interrupted_refresh(owner_death),
    interrupted_refresh(deadline),
    interrupted_refresh(before_refresh).

-doc "Run both interruption paths through the same provider, cache and public adapter boundaries.".
-spec interrupted_refresh(owner_death | deadline | before_refresh) -> ok.
interrupted_refresh(Interrupt) ->
    Parent = self(),
    Fetches = atomics:new(1, []),
    Source = #{
        fetch => fun(_) ->
            Count = atomics:add_get(Fetches, 1, 1),
            case Count of
                2 when Interrupt =/= before_refresh ->
                    Parent ! {refreshing, self()},
                    receive
                        resume -> ok
                    end;
                _ ->
                    ok
            end,
            {ok, #{
                token => integer_to_binary(Count),
                expires_at_ms => erlang:system_time(millisecond) + 30000
            }}
        end
    },
    Adapter = adapter(fun(#{owner := Owner, ref := Ref, headers := Fields}) ->
        [Auth] = [V || #{name := <<"authorization">>, value := V} <- Fields],
        Parent ! {attempt_auth, Auth},
        Code =
            case Auth of
                <<"Bearer 1">> -> 401;
                _ -> 200
            end,
        Headers =
            case Interrupt of
                before_refresh -> [#{name => <<"retry-after-ms">>, value => <<"10000">>}];
                _ -> [#{name => <<"retry-after-ms">>, value => <<"1">>}]
            end,
        Owner !
            {anthropic_transport, Ref,
                {ok, #{status => Code, headers => Headers, body => <<"{}">>}}},
        {ok, Ref}
    end),
    {ok, Client} = anthropic_client:new(#{
        credentials => Source, transport => Adapter, base_url => "http://fixture.invalid"
    }),
    {ok, View} = anthropic_client:copy(Client, #{}),
    Request = #{path => <<"/fixture">>},
    TimedRequest =
        case Interrupt of
            owner_death -> Request;
            deadline -> Request#{timeout => #{total_ms => 2000}};
            before_refresh -> Request#{timeout => #{total_ms => 500}}
        end,
    {Owner, Mon} = spawn_monitor(fun() ->
        Parent ! {refresh_result, anthropic_client:get(Client, TimedRequest)}
    end),
    try
        receive
            {attempt_auth, <<"Bearer 1">>} -> ok
        after 3000 -> error(no_first_attempt)
        end,
        assert_refresh_phase(Interrupt, Owner, Mon),
        Expected =
            case Interrupt of
                before_refresh -> 2;
                _ -> 3
            end,
        ExpectedAuth = <<"Bearer ", (integer_to_binary(Expected))/binary>>,
        {ok, #{}} = anthropic_client:get(View, Request),
        receive
            {attempt_auth, ExpectedAuth} -> ok
        after 3000 -> error(no_fresh_auth)
        end,
        Expected = atomics:get(Fetches, 1),
        receive
            {attempt_auth, _} -> error(late_wire_attempt)
        after 0 -> ok
        end
    after
        ok = anthropic_client:close(Client)
    end.

-doc "Observe the fetch barrier before interrupting it, or prove deadline expired before entry.".
-spec assert_refresh_phase(owner_death | deadline | before_refresh, pid(), reference()) -> ok.
assert_refresh_phase(before_refresh, Owner, Mon) ->
    interrupt_refresh(deadline, Owner, Mon),
    receive
        {refreshing, _} -> error(unexpected_refresh)
    after 0 -> ok
    end;
assert_refresh_phase(Interrupt, Owner, Mon) ->
    Fetch =
        receive
            {refreshing, Pid} -> Pid
        after 3000 -> error(no_refresh)
        end,
    FetchMon = monitor(process, Fetch),
    interrupt_refresh(Interrupt, Owner, Mon),
    receive
        {'DOWN', FetchMon, process, Fetch, _} -> ok
    after 3000 -> error(fetch_alive)
    end,
    Fetch ! resume,
    ok.

-doc "Distinguish forced owner death from a public deadline error and normal exit.".
-spec interrupt_refresh(owner_death | deadline, pid(), reference()) -> ok.
interrupt_refresh(owner_death, Owner, Mon) ->
    exit(Owner, kill),
    receive
        {'DOWN', Mon, process, Owner, killed} -> ok
    after 1000 -> error(owner_alive)
    end;
interrupt_refresh(deadline, Owner, Mon) ->
    receive
        {refresh_result, {error, timeout}} -> ok
    after 3000 -> error(no_deadline_result)
    end,
    receive
        {'DOWN', Mon, process, Owner, normal} -> ok
    after 1000 -> error(owner_alive)
    end.

-doc "Concurrent cache misses share a fetch; a waiting operation can expire without cancelling it.".
-spec provider_refresh_waiters(list()) -> ok.
provider_refresh_waiters(_) ->
    Test = self(),
    Source = #{
        fetch => fun(_) ->
            Test ! {fetch_started, self()},
            receive
                serve ->
                    {ok, #{
                        token => <<"shared">>,
                        expires_at_ms => erlang:system_time(millisecond) + 30000
                    }}
            end
        end
    },
    Adapter = adapter(fun(#{owner := Owner, ref := Ref}) ->
        Owner ! {anthropic_transport, Ref, {ok, #{status => 200, headers => [], body => <<"{}">>}}},
        {ok, Ref}
    end),
    {ok, Client} = anthropic_client:new(#{
        credentials => Source, transport => Adapter, base_url => "http://fixture.invalid"
    }),
    Request = #{path => <<"/fixture">>},
    try
        spawn_link(fun() -> Test ! {leader_result, anthropic_client:get(Client, Request)} end),
        Fetch =
            receive
                {fetch_started, Pid} -> Pid
            after 1000 -> error(no_fetch)
            end,
        {error, timeout} = anthropic_client:get(Client, Request#{timeout => #{total_ms => 200}}),
        receive
            {fetch_started, _} -> error(duplicate_fetch)
        after 0 -> ok
        end,
        true = is_process_alive(Fetch),
        spawn_link(fun() -> Test ! {waiter_result, anthropic_client:get(Client, Request)} end),
        Fetch ! serve,
        receive
            {leader_result, {ok, #{}}} -> ok
        after 1000 -> error(no_leader_result)
        end,
        receive
            {waiter_result, {ok, #{}}} -> ok
        after 1000 -> error(no_waiter_result)
        end,
        receive
            {fetch_started, _} -> error(duplicate_fetch)
        after 0 -> ok
        end
    after
        ok = anthropic_client:close(Client)
    end.

-doc "A late 401 from the old token leaves an already refreshed token in the shared cache.".
-spec late_provider_rejection(list()) -> ok.
late_provider_rejection(_) ->
    Test = self(),
    Fetches = atomics:new(1, []),
    Source = #{
        fetch => fun(_) ->
            N = atomics:add_get(Fetches, 1, 1),
            {ok, #{
                token => integer_to_binary(N),
                expires_at_ms => erlang:system_time(millisecond) + 30000
            }}
        end
    },
    Adapter = adapter(fun(#{owner := Owner, ref := Ref, url := Url, headers := Fields}) ->
        [Auth] = [V || #{name := <<"authorization">>, value := V} <- Fields],
        Test ! {wire, Url, Auth, Owner, Ref},
        {ok, Ref}
    end),
    {ok, Client} = anthropic_client:new(#{
        credentials => Source,
        transport => Adapter,
        base_url => "http://fixture.invalid",
        max_retries => 1
    }),
    try
        Slow = spawn_link(fun() ->
            Test ! {slow_result, anthropic_client:get(Client, #{path => <<"/slow">>})}
        end),
        First =
            receive
                {wire, <<"http://fixture.invalid/slow">>, <<"Bearer 1">>, Pid, Ref} -> {Pid, Ref}
            after 1000 -> error(no_slow_request)
            end,
        spawn_link(fun() ->
            Test ! {fast_result, anthropic_client:get(Client, #{path => <<"/fast">>})}
        end),
        reply_provider_wire(fast, 1, 401),
        reply_provider_wire(fast, 2, 200),
        receive
            {fast_result, {ok, #{}}} -> ok
        after 1000 -> error(no_fast_result)
        end,
        {Owner, RequestRef} = First,
        Owner !
            {anthropic_transport, RequestRef,
                {ok, #{status => 401, headers => [], body => <<"{}">>}}},
        reply_provider_wire(slow, 2, 200),
        receive
            {slow_result, {ok, #{}}} -> ok
        after 1000 -> error({no_slow_result, Slow})
        end,
        2 = atomics:get(Fetches, 1),
        ok
    after
        ok = anthropic_client:close(Client)
    end.

-doc "Check the actual request URL and authorization before completing the injected wire attempt.".
-spec reply_provider_wire(fast | slow, 1 | 2, 200 | 401) -> ok.
reply_provider_wire(Route, Credential, Status) ->
    Url = <<"http://fixture.invalid/", (atom_to_binary(Route))/binary>>,
    Auth = <<"Bearer ", (integer_to_binary(Credential))/binary>>,
    receive
        {wire, Url, Auth, Owner, Ref} ->
            Owner !
                {anthropic_transport, Ref,
                    {ok, #{status => Status, headers => [], body => <<"{}">>}}},
            ok;
        {wire, ObservedUrl, ObservedAuth, _, _} ->
            error({unexpected_wire, ObservedUrl, ObservedAuth})
    after 1000 -> error(no_wire_attempt)
    end.

-doc "Reject unknown, empty, or conflicting profiles before callbacks, and resolve the selected profile's origin.".
-spec profile_selection(list()) -> ok.
profile_selection(_) ->
    Test = self(),
    Provider = provider(Test, <<"selected">>),
    Profiles = #{
        <<"named">> => #{
            credentials => Provider,
            base_url => "http://profile.invalid",
            headers => [#{name => <<"x-profile">>, value => <<"selected">>}]
        },
        <<"other">> => #{
            credentials => provider(Test, <<"other">>), base_url => "http://second.invalid"
        }
    },
    Opts = #{profiles => Profiles},
    {error, _} = anthropic_client:new(Opts#{profile => <<"NAMED">>}),
    {error, _} = anthropic_client:new(Opts#{profile => <<>>}),
    {error, _} = anthropic_client:new(Opts#{profile => <<"named">>, api_key => "fake-conflict"}),
    Adapter = adapter(fun(#{owner := Owner, ref := Ref, url := Url, headers := Fields}) ->
        [Auth] = [V || #{name := <<"authorization">>, value := V} <- Fields],
        Tags = [V || #{name := <<"x-profile">>, value := V} <- Fields],
        Test ! {profile_wire, Url, Auth, Tags},
        Owner ! {anthropic_transport, Ref, {ok, #{status => 200, headers => [], body => <<"{}">>}}},
        {ok, Ref}
    end),
    {ok, Client} = anthropic_client:new(Opts#{
        profile => <<"named">>, api_key => undefined, transport => Adapter
    }),
    try
        receive
            {provider_fetch, _, _} -> error(fetch_at_construction)
        after 0 -> ok
        end,
        {ok, #{}} = anthropic_client:get(Client, #{path => <<"/fixture">>}),
        receive
            {provider_fetch, <<"http://profile.invalid">>, <<"selected">>} -> ok
        after 1000 -> error(no_profile_fetch)
        end,
        receive
            {profile_wire, <<"http://profile.invalid/fixture">>, <<"Bearer selected">>, [
                <<"selected">>
            ]} ->
                ok
        after 1000 -> error(no_profile_origin)
        end,
        {error, <<"Invalid profiles registry">>} =
            anthropic_client:copy(Client, #{profiles => #{<<255>> => #{credentials => Provider}}}),
        {error, <<"legacy_x_api_key requires an API key">>} =
            anthropic_client:copy(Client, #{auth_mode => legacy_x_api_key}),
        {ok, Other} = anthropic_client:copy(Client, #{profile => <<"other">>}),
        {ok, #{}} = anthropic_client:get(Other, #{path => <<"/fixture">>}),
        receive
            {provider_fetch, <<"http://second.invalid">>, <<"other">>} -> ok
        after 1000 -> error(no_copied_profile_fetch)
        end,
        receive
            {profile_wire, <<"http://second.invalid/fixture">>, <<"Bearer other">>, []} -> ok
        after 1000 -> error(no_copied_profile_wire)
        end,
        {ok, Explicit} = anthropic_client:copy(Client, #{base_url => "http://explicit.invalid"}),
        {ok, Retained} = anthropic_client:copy(Explicit, #{profile => <<"other">>}),
        {ok, #{}} = anthropic_client:get(Retained, #{path => <<"/fixture">>}),
        receive
            {provider_fetch, <<"http://explicit.invalid">>, <<"other">>} -> ok
        after 1000 -> error(no_explicit_origin_fetch)
        end,
        receive
            {profile_wire, <<"http://explicit.invalid/fixture">>, <<"Bearer other">>, []} -> ok
        after 1000 -> error(explicit_origin_lost)
        end,
        {ok, #{}} = anthropic_client:get(Client, #{path => <<"/fixture">>}),
        receive
            {profile_wire, <<"http://profile.invalid/fixture">>, <<"Bearer selected">>, [
                <<"selected">>
            ]} ->
                ok
        after 1000 -> error(parent_profile_changed)
        end
    after
        ok = anthropic_client:close(Client)
    end.

-doc "Preserve the same malformed-success error in parsed and metadata modes.".
-spec malformed_buffered_responses(list()) -> ok.
malformed_buffered_responses(_) ->
    Body = <<"{broken">>,
    Adapter = adapter(fun(#{owner := Owner, ref := Ref}) ->
        Owner ! {anthropic_transport, Ref, {ok, #{status => 200, headers => [], body => Body}}},
        {ok, Ref}
    end),
    {ok, Client} = anthropic_client:new(#{
        api_key => "fake-fixture", base_url => "http://fixture.invalid", transport => Adapter
    }),
    try
        Request = #{path => <<"/fixture">>},
        {error, {invalid_response, Body}} = anthropic_client:get(Client, Request),
        {error, {invalid_response, Body}} = anthropic_client:get(Client, Request#{
            mode => with_metadata
        }),
        ok
    after
        ok = anthropic_client:close(Client)
    end.

-doc "Observe attempts and token replacements through the public adapter contract.".
-spec provider_refresh_case(0 | 1) -> ok.
provider_refresh_case(Budget) ->
    Parent = self(),
    Fetched = atomics:new(1, []),
    Credentials = #{
        fetch => fun(_) ->
            N = atomics:add_get(Fetched, 1, 1),
            {ok, #{
                token => integer_to_binary(N),
                expires_at_ms => erlang:system_time(millisecond) + 30000
            }}
        end
    },
    Adapter = adapter(fun(#{owner := Owner, ref := Ref, headers := Fields}) ->
        [Auth] = [V || #{name := <<"authorization">>, value := V} <- Fields],
        Parent ! {attempt_auth, Auth},
        Status =
            case Auth of
                <<"Bearer 1">> -> 401;
                <<"Bearer 2">> -> 200
            end,
        Owner !
            {anthropic_transport, Ref, {ok, #{status => Status, headers => [], body => <<"{}">>}}},
        {ok, Ref}
    end),
    {ok, Client} = anthropic_client:new(#{
        credentials => Credentials, transport => Adapter, max_retries => Budget
    }),
    try
        Result = anthropic_client:get(Client, #{path => <<"/fixture">>}),
        receive
            {attempt_auth, <<"Bearer 1">>} -> ok
        after 1000 -> error(no_first_attempt)
        end,
        case Budget of
            0 ->
                {error, {http_error, #{status := 401}}} = Result,
                1 = atomics:get(Fetched, 1);
            1 ->
                {ok, #{}} = Result,
                receive
                    {attempt_auth, <<"Bearer 2">>} -> ok
                after 1000 -> error(no_refresh_attempt)
                end,
                2 = atomics:get(Fetched, 1)
        end,
        receive
            {attempt_auth, _} -> error(unexpected_retry)
        after 0 -> ok
        end
    after
        ok = anthropic_client:close(Client)
    end.
