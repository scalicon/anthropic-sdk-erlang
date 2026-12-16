%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_beta_toolset_SUITE).

-moduledoc "Exercise typed beta browser and computer drivers and family-specific runner routing.".

-export([
    all/0,
    init_per_suite/1,
    end_per_suite/1,
    browser_policies/1,
    computer_routing/1,
    close_during_action/1,
    operation_owner_death/1,
    browser_deferred_changes/1,
    local_file_policy/1,
    invalid_state_stops_runner/1,
    runner_result/1,
    member_corpus/1,
    confirmation_refusals/1,
    new_tab_state/1,
    runnable_boundaries/1,
    close_from_callback/1,
    close_budget_expiry/1,
    bounded_display/1,
    policy_outcomes/1,
    local_input_bounds/1,
    computer_result_variants/1,
    browser_report_bounds/1,
    member_switches/1
]).

-doc "Start the loopback HTTP fixture dependency for standalone suite runs.".
-spec init_per_suite(list()) -> list().
init_per_suite(Config) ->
    {ok, _} = application:ensure_all_started(cowboy),
    Config.

-doc "Leave shared applications running for subsequent suites and let each case stop its listener.".
-spec end_per_suite(list()) -> ok.
end_per_suite(_) ->
    ok.

-doc "Run local toolset contracts without opening a browser or desktop.".
-spec all() ->
    [
        browser_policies
        | computer_routing
        | close_during_action
        | operation_owner_death
        | browser_deferred_changes
        | local_file_policy
        | invalid_state_stops_runner
        | runner_result
        | member_corpus
        | confirmation_refusals
        | new_tab_state
        | runnable_boundaries
        | close_from_callback
        | close_budget_expiry
        | bounded_display
        | policy_outcomes
        | local_input_bounds
        | computer_result_variants
        | browser_report_bounds
        | member_switches,
        ...
    ].
all() ->
    [
        browser_policies,
        computer_routing,
        close_during_action,
        operation_owner_death,
        browser_deferred_changes,
        local_file_policy,
        invalid_state_stops_runner,
        runner_result,
        member_corpus,
        confirmation_refusals,
        new_tab_state,
        runnable_boundaries,
        close_from_callback,
        close_budget_expiry,
        bounded_display,
        policy_outcomes,
        local_input_bounds,
        computer_result_variants,
        browser_report_bounds,
        member_switches
    ].

-doc "Check capability switches on the definition and ensure disabled members cannot enter the borrowed driver.".
-spec member_switches(list()) -> ok.
member_switches(_) ->
    lists:foreach(
        fun({Member, Input}) -> check_member_switch(Member, Input) end,
        [
            {<<"read_console">>, #{}},
            {<<"read_network">>, #{}},
            {<<"javascript_exec">>, #{<<"text">> => <<"return 1">>}}
        ]
    ).

-doc "Compare the Browser default, explicit enable and constructor refusal for one optional member.".
-spec check_member_switch(binary(), #{binary() => json:decode_value()}) -> ok.
check_member_switch(Member, Input) ->
    Count = atomics:new(1, []),
    Driver = #{
        members => [Member],
        execute => fun(#{member := MemberName}, _) ->
            Member = MemberName,
            _ = atomics:add_get(Count, 1, 1),
            {ok, <<"observed">>}
        end,
        state => fun(_) -> {ok, #{tabs => []}} end
    },
    Call = #{id => <<"switch">>, name => Member, input => Input},
    Context = #{ref => make_ref(), deadline => infinity},
    {ok, Default} = anthropic_beta_toolsets:browser(Driver, #{}),
    try
        {error, {tool_error, [#{type := text, text := Refusal} | _]}} =
            anthropic_beta_toolset:execute(Default, Call, Context),
        {_, _} = binary:match(Refusal, <<"is not permitted">>),
        0 = atomics:get(Count, 1)
    after
        ok = anthropic_beta_toolset:close(Default)
    end,
    Options = #{configs => #{Member => #{enabled => true}}},
    Config = #{enabled => true},
    {ok, Enabled} = anthropic_beta_toolsets:browser(Driver, Options#{confirm => fun(_) -> true end}),
    try
        [Definition] = anthropic_beta_toolset:tools(Enabled),
        #{configs := #{Member := Config}} = Definition,
        {ok, [#{type := text, text := <<"observed">>} | _]} =
            anthropic_beta_toolset:execute(Enabled, Call, Context),
        1 = atomics:get(Count, 1),
        ok = anthropic_beta_toolset:close(Enabled),
        [Definition] = anthropic_beta_toolset:tools(Enabled),
        {error, closed} = anthropic_beta_toolset:execute(Enabled, Call, Context),
        ok
    after
        ok = anthropic_beta_toolset:close(Enabled)
    end.

-doc "Enforce API tab bounds locally and expose a download path only for an explicit true verdict.".
-spec browser_report_bounds(list()) -> ok.
browser_report_bounds(_) ->
    Tabs = [tab(<<"tab-", (integer_to_binary(N))/binary>>, N =:= 1) || N <- lists:seq(1, 100)],
    [Active | _] = Tabs,
    {ok, [#{type := browser_state, tabs := Tabs}]} = browser_report(#{tabs => Tabs}, fun(_) ->
        false
    end),
    Invalid = {error, {toolset_usage, invalid_browser_state}},
    Invalid = browser_report(#{tabs => Tabs ++ [tab(<<"overflow">>, false)]}, fun(_) -> false end),
    Invalid = browser_report(#{tabs => [Active, Active#{<<"active">> := false}]}, fun(_) ->
        false
    end),
    Invalid = browser_report(#{tabs => [Active#{<<"active">> := false}]}, fun(_) -> false end),
    Invalid = browser_report(#{tabs => [], state_changes => [#{<<"type">> => <<"unknown">>}]}, fun(
        _
    ) ->
        false
    end),
    Path = <<"/fixture/result.txt">>,
    Download = #{
        <<"type">> => <<"download_completed">>,
        <<"download_id">> => <<"download">>,
        <<"url">> => <<"https://fixture.invalid/">>,
        <<"path">> => Path
    },
    Report = #{tabs => [], state_changes => [Download]},
    {ok, [#{state_changes := [Download]}]} = browser_report(Report, fun(_) -> true end),
    lists:foreach(
        fun(Callback) ->
            {ok, [#{state_changes := [Hidden]}]} = browser_report(Report, Callback),
            false = maps:is_key(<<"path">>, Hidden)
        end,
        [
            fun(_) -> false end,
            fun(_) -> unexpected end,
            fun(Candidate) -> maps:get(Candidate, #{<<"/another-file">> => true}) end
        ]
    ).

-doc "Route the supplied complete report through one public Browser execution.".
-spec browser_report(
    #{
        tabs := [#{binary() => json:decode_value()}],
        state_changes => [#{binary() => json:decode_value()}]
    },
    fun((binary()) -> boolean())
) ->
    {ok, [anthropic_beta_toolset:content()]}
    | {error, anthropic_beta_toolset:reason() | {tool_error, [anthropic_beta_toolset:content()]}}.
browser_report(Report, Visible) ->
    {ok, Browser} = anthropic_beta_toolsets:browser(
        #{
            members => [<<"list_tabs">>],
            execute => fun(_, _) -> {ok, []} end,
            state => fun(_) -> {ok, Report} end
        },
        #{file_policy => #{visible => Visible}}
    ),
    try
        anthropic_beta_toolset:execute(
            Browser,
            #{id => <<"report">>, name => <<"list_tabs">>, input => #{}},
            #{ref => make_ref(), deadline => infinity}
        )
    after
        ok = anthropic_beta_toolset:close(Browser)
    end.

-doc "Check accepted PNG, GIF and WebP claims and reject malformed typed results before wire serialization.".
-spec computer_result_variants(list()) -> ok.
computer_result_variants(_) ->
    Cases = [
        {<<"screenshot">>, #{<<"data">> => <<"AA==">>}, {image, <<"AA==">>, <<"image/png">>}},
        {<<"screenshot">>, #{<<"data">> => <<"AA==">>, <<"media_type">> => <<"image/jpeg">>},
            {image, <<"AA==">>, <<"image/jpeg">>}},
        {<<"screenshot">>,
            #{
                <<"data">> => <<"AA==">>,
                <<"media_type">> => <<"image/gif">>,
                <<"width">> => null
            },
            {image, <<"AA==">>, <<"image/gif">>}},
        {<<"screenshot">>,
            #{
                <<"data">> => <<"%malformed-but-pass-through%">>,
                <<"media_type">> => <<"image/webp">>
            },
            {image, <<"%malformed-but-pass-through%">>, <<"image/webp">>}},
        {<<"screenshot">>, #{<<"data">> => 42}, {error, <<"Invalid screenshot result">>}},
        {<<"screenshot">>, #{<<"data">> => <<>>, <<"media_type">> => null},
            {error, <<"Invalid screenshot result">>}},
        {<<"cursor_position">>, #{<<"x">> => -1, <<"y">> => -2}, {text, <<"X=-1,Y=-2">>}},
        {<<"cursor_position">>, #{<<"x">> => 1}, {error, <<"Invalid toolset result">>}},
        {<<"left_mouse_down">>, null, {text, <<"Left mouse button pressed.">>}},
        {<<"left_mouse_up">>, null, {text, <<"Left mouse button released.">>}}
    ],
    lists:foreach(fun check_computer_result/1, Cases),
    Image = #{
        type => image,
        source => #{type => base64, data => <<"AA==">>, media_type => <<"image/png">>}
    },
    Empty = #{type => text, text => <<>>},
    Text = [#{type => text, text => <<"first">>}, #{type => text, text => <<"last">>}],
    [First, Last] = Text,
    ok = check_toolset_failure([Image, Empty, First, Image, Last], Text),
    Long = binary:copy(<<"é"/utf8>>, 4200),
    Cut = binary:copy(<<"é"/utf8>>, 4096),
    ok = check_toolset_failure([#{type => text, text => Long}, Image], [
        #{type => text, text => Cut}
    ]),
    ok = check_toolset_failure(
        [Image, Empty], <<"The tool call failed with an empty error message.">>
    ).

-doc "Keep the driver's local error blocks and publish only nonempty text in their original order.".
-spec check_toolset_failure(
    [anthropic_mcp:projected_content()], binary() | [anthropic_mcp:projected_content()]
) ->
    ok.
check_toolset_failure(Blocks, Expected) ->
    {ok, Toolset} = anthropic_beta_toolsets:computer(
        #{members => [<<"screenshot">>], execute => fun(_, _) -> {error, Blocks} end}, #{}
    ),
    try
        Call = #{
            id => <<"mixed">>,
            name => <<"screenshot">>,
            input => #{},
            toolset_name => <<"computer">>
        },
        Context = #{ref => make_ref(), deadline => infinity},
        {error, {tool_error, Blocks}} = anthropic_beta_toolset:execute(Toolset, Call, Context),
        {ok, Registry} = anthropic_tool:registry([Toolset]),
        {ok, #{
            tool_use_id := <<"mixed">>,
            toolset_name := <<"computer">>,
            is_error := true,
            content := Expected
        }} =
            anthropic_tool:result(Registry, Call, Context),
        ok
    after
        ok = anthropic_beta_toolset:close(Toolset)
    end.

-type result_vector() :: {
    nonempty_binary(),
    anthropic_beta_toolset:driver_result(),
    {image, binary(), binary()} | {text | error, binary()}
}.

-doc "Capture the exact rendered block for one public driver dispatch.".
-spec check_computer_result(result_vector()) -> ok.
check_computer_result({Member, Value, Expected}) ->
    {ok, Toolset} = anthropic_beta_toolsets:computer(
        #{
            members => [Member], execute => fun(_, _) -> {ok, Value} end
        },
        #{}
    ),
    try
        Result = anthropic_beta_toolset:execute(
            Toolset,
            #{id => <<"result">>, name => Member, input => #{}},
            #{ref => make_ref(), deadline => infinity}
        ),
        Expected =
            case Result of
                {ok, [#{type := text, text := Text}]} ->
                    {text, Text};
                {ok, [#{type := image, source := #{data := Bytes, media_type := Type}}]} ->
                    {image, Bytes, Type};
                {error, {tool_error, [#{type := text, text := Text}]}} ->
                    {error, Text}
            end,
        ok
    after
        ok = anthropic_beta_toolset:close(Toolset)
    end.

-doc "Allow device-specific bounds locally while retaining the region constraint for wire input.".
-spec local_input_bounds(list()) -> ok.
local_input_bounds(_) ->
    Input = #{<<"region">> => [1, 2, 3]},
    {error, {model_error, #{path := [<<"region">>]}}} =
        anthropic_serialization:serialize(<<"BetaBrowserZoomInput">>, Input, #{location => body}),
    Parent = self(),
    Driver = #{
        members => [<<"zoom">>],
        execute => fun(Action, _) ->
            Parent ! {zoom_action, maps:get(input, Action)},
            {error, <<"Driver declined this region">>}
        end,
        state => fun(_) -> {ok, #{tabs => []}} end
    },
    {ok, Toolset} = anthropic_beta_toolsets:browser(Driver, #{
        configs => #{<<"zoom">> => #{enabled => true}},
        confirm => fun(_) -> true end
    }),
    Call = #{id => <<"zoom-1">>, name => <<"zoom">>, input => Input},
    Context = #{ref => make_ref(), deadline => infinity},
    try
        {error,
            {tool_error, [
                #{type := text, text := <<"Driver declined this region">>},
                #{type := browser_state, tabs := []}
            ]}} = anthropic_beta_toolset:execute(Toolset, Call, Context),
        receive
            {zoom_action, Input} -> ok
        after 1000 ->
            ct:fail(missing_zoom_dispatch)
        end
    after
        ok = anthropic_beta_toolset:close(Toolset)
    end.

-doc "Keep contract violations, application refusal, unexpected errors and missing upload permissions distinct.".
-spec policy_outcomes(list()) -> ok.
policy_outcomes(_) ->
    Parent = self(),
    Policy = fun(_, Url) ->
        case Url of
            <<"https://fixture.invalid/false">> -> false;
            <<"https://fixture.invalid/empty">> -> {error, <<>>};
            <<"https://fixture.invalid/raise">> -> erlang:error(fixture_failure)
        end
    end,
    Driver = #{
        members => [<<"navigate">>, <<"file_upload">>],
        execute => fun(_, _) ->
            Parent ! unexpected_dispatch,
            {ok, null}
        end,
        state => fun(_) -> {ok, #{tabs => []}} end
    },
    {ok, Toolset} = anthropic_beta_toolsets:browser(Driver, #{
        configs => #{<<"file_upload">> => #{enabled => true}},
        url_policy => Policy,
        confirm => fun(_) -> true end
    }),
    try
        {ok, Registry} = anthropic_tool:registry([Toolset]),
        Context = #{ref => make_ref(), deadline => infinity},
        Base = #{id => <<"policy">>, toolset_name => <<"browser">>, name => <<"navigate">>},
        Run = fun(Call) -> anthropic_tool:result(Registry, Call, Context) end,
        {error, {toolset_usage, invalid_url_policy}} = Run(
            Base#{input => #{<<"url">> => <<"https://fixture.invalid/false">>}}
        ),
        {ok, #{
            is_error := true, content := [#{type := text, text := <<"refused by the URL policy">>}]
        }} = Run(
            Base#{input => #{<<"url">> => <<"https://fixture.invalid/raise">>}}
        ),
        {ok, #{
            is_error := true, content := <<"The tool call failed with an empty error message.">>
        }} = Run(
            Base#{input => #{<<"url">> => <<"https://fixture.invalid/empty">>}}
        ),
        Target = #{<<"target">> => #{<<"type">> => <<"ref">>, <<"ref">> => <<"file">>}},
        Upload = Base#{name := <<"file_upload">>},
        {ok, #{
            is_error := true,
            content := [#{type := text, text := <<"file_upload has no configured upload roots">>}]
        }} =
            Run(Upload#{input => Target#{<<"paths">> => [<<"/fixture/one">>]}}),
        {ok, #{
            is_error := true,
            content := [
                #{type := text, text := <<"file_upload has no configured document allowlist">>}
            ]
        }} =
            Run(Upload#{input => Target#{<<"document_ids">> => [<<"doc_fixture">>]}}),
        receive
            unexpected_dispatch -> ct:fail(policy_failure_reached_driver)
        after 0 -> ok
        end,
        ok = check_long_upload_refusal(Driver)
    after
        ok = anthropic_beta_toolset:close(Toolset)
    end.

-doc "Bound a custom native upload refusal independently of the protected driver and address policies.".
-spec check_long_upload_refusal(anthropic_beta_toolset:driver()) -> ok.
check_long_upload_refusal(Driver) ->
    Message = binary:copy(<<"x">>, 5000),
    Expected = binary:copy(<<"x">>, 4096),
    {ok, Toolset} = anthropic_beta_toolsets:browser(Driver, #{
        configs => #{<<"file_upload">> => #{enabled => true}},
        confirm => fun(_) -> true end,
        file_policy => #{paths => fun(_, _) -> {error, Message} end}
    }),
    try
        {ok, Registry} = anthropic_tool:registry([Toolset]),
        Call = #{
            id => <<"refused-upload">>,
            toolset_name => <<"browser">>,
            name => <<"file_upload">>,
            input => #{
                <<"target">> => #{<<"type">> => <<"ref">>, <<"ref">> => <<"file">>},
                <<"paths">> => [<<"/fixture/one">>]
            }
        },
        {ok, #{is_error := true, content := [#{type := text, text := Expected}]}} =
            anthropic_tool:result(Registry, Call, #{ref => make_ref(), deadline => infinity}),
        receive
            unexpected_dispatch -> ct:fail(upload_refusal_reached_driver)
        after 0 -> ok
        end
    after
        ok = anthropic_beta_toolset:close(Toolset)
    end.

-doc "Keep an unknown name inside the refusal's quotes and mark an overlong displayed tab URL.".
-spec bounded_display(list()) -> ok.
bounded_display(_) ->
    Prefix = <<"https://fixture.invalid/">>,
    LongUrl = <<Prefix/binary, (binary:copy(<<"x">>, 4200))/binary>>,
    <<Short:4095/binary, _/binary>> = LongUrl,
    Expected = <<16#2026/utf8, Short/binary>>,
    Tab = (tab(<<"top">>, true))#{
        <<"url">> := LongUrl, <<"title">> := <<"tab", 16#202e/utf8, "name\nnew">>
    },
    Refused = #{<<"type">> => <<"navigation_refused">>},
    Dialog = #{<<"type">> => <<"dialog_dismissed">>},
    Observations = atomics:new(1, []),
    Driver = #{
        members => [<<"list_tabs">>, <<"navigate">>],
        execute => fun
            (
                #{
                    member := <<"navigate">>,
                    input := #{<<"url">> := <<"back">>},
                    raw_input := #{<<"url">> := <<" BACK ">>}
                },
                _
            ) ->
                {ok, #{
                    <<"url">> => LongUrl,
                    <<"status">> => 0,
                    <<"title">> => binary:copy(<<"t">>, 4200)
                }};
            (#{member := <<"navigate">>}, _) ->
                {ok, #{<<"url">> => Prefix}};
            (_, _) ->
                {ok, null}
        end,
        state => fun(_) ->
            case atomics:add_get(Observations, 1, 1) of
                1 ->
                    {ok, #{
                        tabs => [Tab],
                        state_changes => [
                            Refused,
                            Refused,
                            Dialog#{
                                <<"kind">> => <<"alert">>,
                                <<"message">> => <<"open \"file\"", 16#202e/utf8, " now">>
                            },
                            Dialog#{<<"kind">> => <<"prompt">>}
                        ]
                    }};
                _ ->
                    {ok, #{tabs => [Tab]}}
            end
        end
    },
    {ok, Toolset} = anthropic_beta_toolsets:browser(Driver, #{}),
    try
        Context = #{ref => make_ref(), deadline => infinity},
        Call = #{id => <<"display">>, name => <<"list_tabs">>, input => #{}},
        {ok, [
            #{
                type := browser_state,
                tabs := [#{<<"url">> := Expected, <<"title">> := <<"tab name new">>}]
            }
        ]} =
            anthropic_beta_toolset:execute(Toolset, Call, Context),
        Navigation = Call#{name := <<"navigate">>},
        Title = binary:copy(<<"t">>, 4096),
        LongLine = <<"Navigated to ", Expected/binary, " — "/utf8, Title/binary, " (HTTP 0)">>,
        {ok, [
            #{type := text, text := LongLine},
            #{type := text, text := <<"A navigation was refused.">>},
            #{
                type := text,
                text := <<"An alert dialog \"open \\\"file\\\"  now\" was dismissed.">>
            },
            #{type := text, text := <<"A prompt dialog was dismissed.">>},
            #{type := browser_state}
        ]} = anthropic_beta_toolset:execute(
            Toolset, Navigation#{input := #{<<"url">> => <<" BACK ">>}}, Context
        ),
        PlainLine = <<"Navigated to ", Prefix/binary>>,
        {ok, [#{type := text, text := PlainLine}, #{type := browser_state}]} =
            anthropic_beta_toolset:execute(
                Toolset, Navigation#{input := #{<<"url">> => Prefix}}, Context
            ),
        {error,
            {tool_error, [
                #{
                    type := text, text := <<"Error: unknown browser toolset member 'test action'">>
                }
                | _
            ]}} = anthropic_beta_toolset:execute(
            Toolset, Call#{name := <<"test'\n action\t ">>}, Context
        ),
        ok
    after
        ok = anthropic_beta_toolset:close(Toolset)
    end.

-doc "Observe self-close acceptance, then await callback termination from a separate closer.".
-spec close_from_callback(list()) -> ok.
close_from_callback(_) ->
    check_self_close(confirmed).

-doc "Expose unconfirmed release when the callback never returns and observe the forced termination independently.".
-spec close_budget_expiry(list()) -> ok.
close_budget_expiry(_) ->
    check_self_close(expired).

-doc "Hold the same callback at the self-close barrier, then either release it or observe budget expiry.".
-spec check_self_close(confirmed | expired) -> ok.
check_self_close(Outcome) ->
    Parent = self(),
    Driver = #{
        members => [<<"screenshot">>],
        execute => fun(_, _) ->
            Local = self(),
            Parent ! {toolset_callback, Local},
            receive
                {close_self, Handle} ->
                    {ok, pending} = anthropic_beta_toolset:close(Handle),
                    Parent ! {close_accepted, Local}
            end,
            receive
                continue -> {ok, null}
            end
        end
    },
    {ok, Toolset} = anthropic_beta_toolsets:computer(Driver, #{}),
    {Caller, CallerRef} = spawn_monitor(fun() ->
        Call = #{id => <<"close">>, name => <<"screenshot">>, input => #{}},
        Context = #{ref => make_ref(), deadline => infinity},
        Parent ! {call_finished, anthropic_beta_toolset:execute(Toolset, Call, Context)}
    end),
    try
        Callback =
            receive
                {toolset_callback, Pid} -> Pid
            after 1000 -> ct:fail(callback_not_entered)
            end,
        CallbackRef = monitor(process, Callback),
        Callback ! {close_self, Toolset},
        receive
            {close_accepted, Callback} -> ok
        after 1000 -> ct:fail(close_acceptance_not_observed)
        end,
        true = is_process_alive(Callback),
        {Closer, CloserRef} = spawn_monitor(fun() ->
            Parent !
                {external_close, anthropic_beta_toolset:close(Toolset), is_process_alive(Callback)}
        end),
        ok = observe_close(Outcome, #{pid => Callback, ref => CallbackRef}),
        receive
            {'DOWN', CloserRef, process, Closer, normal} -> ok
        after 1000 -> ct:fail(closer_still_running)
        end
    after
        _ = exit(Caller, kill),
        _ = demonitor(CallerRef, [flush]),
        case Outcome of
            confirmed ->
                ok = anthropic_beta_toolset:close(Toolset);
            expired ->
                {error, cleanup_timeout} = anthropic_beta_toolset:close(Toolset),
                ok
        end
    end.

-doc "Verify separate close, invocation and callback terminal observations.".
-spec observe_close(confirmed | expired, #{pid := pid(), ref := reference()}) -> ok.
observe_close(confirmed, #{pid := Callback, ref := Ref}) ->
    Callback ! continue,
    receive
        {external_close, ok, false} -> ok
    after 2000 -> ct:fail(close_without_callback_termination)
    end,
    receive
        {call_finished, {error, closed}} -> ok
    after 1000 -> ct:fail(closing_action_reported_success)
    end,
    receive
        {'DOWN', Ref, process, Callback, normal} -> ok
    after 1000 -> ct:fail(callback_still_running)
    end;
observe_close(expired, #{pid := Callback, ref := Ref}) ->
    receive
        {external_close, {error, cleanup_timeout}, _} -> ok
    after 6500 -> ct:fail(missing_cleanup_timeout)
    end,
    receive
        {call_finished, {error, Failure}} when Failure =:= cancelled; Failure =:= callback_failed ->
            ok
    after 1000 -> ct:fail(expired_action_reported_success)
    end,
    receive
        {'DOWN', Ref, process, Callback, killed} -> ok
    after 1000 -> ct:fail(callback_still_running)
    end.

-doc "Separate model-visible member refusals from application misuse and confirm repeatable close.".
-spec runnable_boundaries(list()) -> ok.
runnable_boundaries(_) ->
    Parent = self(),
    Driver = #{
        members => [<<"screenshot">>],
        execute => fun(_, _) ->
            Parent ! unexpected_toolset_dispatch,
            {ok, null}
        end
    },
    {ok, Toolset} = anthropic_beta_toolsets:computer(Driver, #{}),
    try
        Context = #{ref => make_ref(), deadline => infinity},
        Call = #{
            id => <<"invoke">>, toolset_name => <<"computer">>, name => <<"absent">>, input => #{}
        },
        {ok, Registry} = anthropic_tool:registry([Toolset]),
        {ok, #{
            tool_use_id := <<"invoke">>,
            is_error := true,
            content := [
                #{type := text, text := <<"Error: unknown computer toolset member 'absent'">>}
            ]
        }} = anthropic_tool:result(Registry, Call, Context),
        {ok, #{
            tool_use_id := <<"invoke">>,
            is_error := true,
            content := [
                #{
                    type := text,
                    text :=
                        <<"The computer toolset member 'left_click' is not available in this environment.">>
                }
            ]
        }} = anthropic_tool:result(Registry, Call#{name := <<"left_click">>}, Context),
        {error, wrong_family} = anthropic_beta_toolset:execute(
            Toolset, Call#{toolset_name := <<"browser">>}, Context
        ),
        ok = anthropic_beta_toolset:close(Toolset),
        ok = anthropic_beta_toolset:close(Toolset),
        {error, {toolset_usage, closed}} =
            anthropic_tool:result(Registry, Call#{name := <<"screenshot">>}, Context),
        receive
            unexpected_toolset_dispatch -> ct:fail(refused_action_reached_driver)
        after 0 -> ok
        end
    after
        ok = anthropic_beta_toolset:close(Toolset)
    end.

-doc "Require the new tab to be active, report its own opening, and defer the separate popup notice.".
-spec new_tab_state(list()) -> ok.
new_tab_state(_) ->
    New = tab(<<"new">>, true),
    Previous = tab(<<"previous">>, true),
    Popup = tab(<<"popup">>, false),
    ActivePopup = Popup#{<<"active">> := true},
    Opened = #{<<"type">> => <<"tab_opened">>, <<"tab_id">> => <<"new">>},
    PopupOpened = Opened#{<<"tab_id">> := <<"popup">>},
    Step = atomics:new(1, []),
    State = fun(_) ->
        case atomics:add_get(Step, 1, 1) of
            1 -> {ok, #{tabs => [Previous, New#{<<"active">> := false}]}};
            2 -> {ok, #{tabs => [New, Popup], state_changes => [Opened, PopupOpened]}};
            3 -> {ok, #{tabs => [New, Popup]}};
            4 -> {ok, #{tabs => [ActivePopup]}}
        end
    end,
    Driver = #{
        members => [<<"new_tab">>, <<"get_page_text">>, <<"close_tab">>],
        state => State,
        execute => fun
            (#{member := <<"new_tab">>}, _) -> {ok, #{<<"tab_id">> => <<"new">>}};
            (#{member := <<"get_page_text">>}, _) -> {ok, <<"page">>};
            (#{member := <<"close_tab">>, input := #{<<"tab_id">> := <<"new">>}}, _) -> {ok, null}
        end
    },
    {ok, Browser} = anthropic_beta_toolsets:browser(Driver, #{}),
    try
        Context = #{ref => make_ref(), deadline => infinity},
        Call = #{id => <<"open-tab">>, name => <<"new_tab">>, input => #{}},
        {error,
            {tool_error, [
                #{
                    type := text,
                    text :=
                        <<"new_tab opened a tab, but the browser does not report it as the only active tab. Call list_tabs to see the tabs.">>
                },
                #{type := browser_state, tabs := [Previous, _]}
            ]}} = anthropic_beta_toolset:execute(Browser, Call, Context),
        {ok, [#{type := browser_state, tabs := [New, Popup], state_changes := [Opened]}]} =
            anthropic_beta_toolset:execute(Browser, Call, Context),
        {ok, [
            #{type := text, text := <<"page">>},
            #{type := browser_state, tabs := [New, Popup], state_changes := [PopupOpened]}
        ]} = anthropic_beta_toolset:execute(Browser, Call#{name := <<"get_page_text">>}, Context),
        {ok, [#{type := browser_state, tabs := [ActivePopup]} = Closed]} =
            anthropic_beta_toolset:execute(
                Browser,
                Call#{name := <<"close_tab">>, input := #{<<"tab_id">> => <<"new">>}},
                Context
            ),
        false = maps:is_key(state_changes, Closed),
        ok = atomics:put(Step, 1, 0),
        {ok, Registry} = anthropic_tool:registry([Browser]),
        {ok, #{
            is_error := true,
            toolset_name := <<"browser">>,
            tool_use_id := <<"open-tab">>,
            content := [
                #{
                    type := text,
                    text := <<
                        "new_tab opened a tab, but the browser does not report it as the only active tab. Call list_tabs to see the tabs."
                    >>
                }
            ]
        }} = anthropic_tool:result(Registry, Call#{toolset_name => <<"browser">>}, Context),
        ok
    after
        ok = anthropic_beta_toolset:close(Browser)
    end.

-doc "Construct the minimum supported fixture tab state.".
-spec tab(<<_:24, _:_*8>>, boolean()) -> #{<<_:24, _:_*8>> => <<_:24, _:_*8>> | boolean()}.
tab(Id, Active) ->
    #{
        <<"tab_id">> => Id,
        <<"active">> => Active,
        <<"title">> => <<"Fixture">>,
        <<"url">> => <<"https://fixture.invalid/">>
    }.

-doc "Separate disabled, declined and failed permission prompts and forbid driver effects in each case.".
-spec confirmation_refusals(list()) -> ok.
confirmation_refusals(_) ->
    Text = #{<<"text">> => <<"fixture only">>},
    lists:foreach(
        fun({Constructor, Member, Input}) -> check_confirmation(Constructor, Member, Input) end,
        [
            {fun anthropic_beta_toolsets:browser/2, <<"javascript_exec">>, Text},
            {fun anthropic_beta_toolsets:computer/2, <<"type">>, Text},
            {fun anthropic_beta_toolsets:computer/2, <<"key">>, Text},
            {fun anthropic_beta_toolsets:computer/2, <<"hold_key">>, Text#{<<"duration">> => 2}}
        ]
    ).

-doc "Assert exact refusal text independently of optional Browser state and preserve the driver for later calls.".
-spec check_confirmation(
    fun(
        (anthropic_beta_toolset:driver(), anthropic_beta_toolset:options()) ->
            {ok, anthropic_beta_toolset:toolset()} | {error, invalid_toolset | closed}
    ),
    binary(),
    #{binary() => json:decode_value()}
) -> ok.
check_confirmation(Constructor, Name, Input) ->
    Parent = self(),
    Driver = #{
        members => [Name],
        execute => fun(_, _) ->
            Parent ! forbidden_action,
            {ok, #{}}
        end,
        state => fun(_) -> {ok, #{tabs => []}} end
    },
    Enabled = #{configs => #{Name => #{enabled => true}}},
    {error, invalid_toolset} = Constructor(Driver, Enabled),
    {error, invalid_toolset} = Constructor(Driver, #{
        configs => #{<<"unregistered-member">> => #{enabled => true}}, confirm => fun(_) -> true end
    }),
    Context = #{ref => make_ref(), deadline => infinity},
    Call = #{id => <<"permission-check">>, name => Name, input => Input},
    Disabled = #{configs => #{Name => #{enabled => false}}},
    DisabledMessage =
        <<"The '", Name/binary,
            "' action is not permitted by this application's permissions and cannot be used in this session.">>,
    DeclinedMessage =
        <<"The user did not grant permission to run '", Name/binary,
            "'. Do not retry it unless the user asks you to.">>,
    FailedMessage =
        <<"Permission to run '", Name/binary,
            "' could not be obtained (the confirmation prompt failed). Do not retry it unless the user asks you to.">>,
    Cases = [
        {Disabled, DisabledMessage},
        {
            Enabled#{
                confirm => fun(Map) ->
                    Parent ! {confirmation_context, Map},
                    false
                end
            },
            DeclinedMessage
        },
        {
            Enabled#{confirm => fun(_) -> {error, <<"application refused">>} end},
            <<"application refused">>
        },
        {
            Enabled#{
                confirm => fun
                    (#{member := Member}) when Member =:= Name -> error(fixture_prompt_failure);
                    (_) -> false
                end
            },
            FailedMessage
        }
    ],
    lists:foreach(
        fun({Options, Message}) ->
            {ok, Toolset} = Constructor(Driver, Options),
            try
                #{configs := #{Name := ExpectedConfig}} = Options,
                [#{configs := #{Name := ExpectedConfig}}] = anthropic_beta_toolset:tools(Toolset),
                {error, {tool_error, [#{type := text, text := Message} | _]}} =
                    anthropic_beta_toolset:execute(Toolset, Call, Context),
                case Message =:= DeclinedMessage of
                    true ->
                        receive
                            {confirmation_context, #{
                                id := <<"permission-check">>,
                                member := Name,
                                input := Input,
                                raw_input := Input
                            }} ->
                                ok
                        after 1000 ->
                            ct:fail(missing_confirmation_context)
                        end;
                    false ->
                        ok
                end,
                ok
            after
                ok = anthropic_beta_toolset:close(Toolset)
            end,
            receive
                forbidden_action -> ct:fail(refused_action_reached_driver)
            after 0 -> ok
            end
        end,
        Cases
    ).

-doc "Allow only rooted upload paths and document IDs, with separate explicitly visible downloads.".
-spec local_file_policy(list()) -> ok.
local_file_policy(Config) ->
    Priv = unicode:characters_to_binary(proplists:get_value(priv_dir, Config)),
    Upload = filename:join(Priv, <<"uploads">>),
    Download = filename:join(Priv, <<"downloads">>),
    ok = file:make_dir(Upload),
    ok = file:make_dir(Download),
    Online = filename:join(Download, <<"received.pdf">>),
    File = filename:join(Upload, <<"fixture.txt">>),
    Link = filename:join(Upload, <<"escape">>),
    ok = file:write_file(File, <<"fixture">>),
    ok = file:write_file(Online, <<"public fixture">>),
    ok = file:make_symlink(Online, Link),
    {ok, Default} = anthropic_browser_file_policy:new(#{}),
    #{
        upload_roots := [],
        upload_document_ids := [],
        download_dir := undefined,
        expose_download_paths := false
    } = anthropic_browser_file_policy:settings(Default),
    {error, no_upload_roots} = anthropic_browser_file_policy:check_upload_path(Default, File),
    {error, invalid_file_policy} = anthropic_browser_file_policy:new(#{
        upload_roots => [Upload], download_dir => Upload
    }),
    {ok, Policy} = anthropic_browser_file_policy:new(#{
        upload_roots => [Upload],
        upload_document_ids => [<<"doc_fixture">>],
        download_dir => Download,
        expose_download_paths => true
    }),
    #{
        upload_roots := [Upload],
        upload_document_ids := [<<"doc_fixture">>],
        download_dir := Download,
        expose_download_paths := true
    } =
        anthropic_browser_file_policy:settings(Policy),
    {ok, File} = anthropic_browser_file_policy:check_upload_path(Policy, File),
    {error, outside_upload_roots} = anthropic_browser_file_policy:check_upload_path(Policy, Link),
    {error, outside_upload_roots} = anthropic_browser_file_policy:check_upload_path(Policy, Online),
    {error, invalid_upload_path} = anthropic_browser_file_policy:check_upload_path(
        Policy,
        <<Upload/binary, "/../downloads/received.pdf">>
    ),
    ok = verify_uploads(Policy, File, Online),
    #{
        upload_roots := [Upload],
        upload_document_ids := [<<"doc_fixture">>],
        download_dir := Download,
        expose_download_paths := true
    } =
        anthropic_browser_file_policy:settings(Policy),
    ok.

-doc "Check driver-side arguments and verify both denied uploads and disclosure filtering.".
-spec verify_uploads(anthropic_browser_file_policy:policy(), binary(), binary()) -> ok.
verify_uploads(Policy, File, Online) ->
    Test = self(),
    Change = #{
        <<"type">> => <<"download_completed">>,
        <<"download_id">> => <<"d1">>,
        <<"url">> => <<"https://fixture.invalid/received.pdf">>,
        <<"path">> => Online
    },
    Hidden = Change#{<<"download_id">> := <<"d2">>, <<"path">> := File},
    Driver = #{
        members => [<<"file_upload">>],
        execute => fun(#{input := Observed}, _) ->
            Test ! {uploaded, Observed},
            {ok, null}
        end,
        state => fun(_) -> {ok, #{tabs => [], state_changes => [Change, Hidden]}} end
    },
    #{paths := ResolvePaths} = FilePolicy = anthropic_browser_file_policy:callbacks(Policy),
    WithCapture = FilePolicy#{
        paths := fun(#{id := CallId, member := Member, tab_id := Tab} = Action, Values) ->
            Test ! {upload_policy, CallId, Member, Tab, Values},
            ResolvePaths(Action, Values)
        end
    },
    {ok, Browser} = anthropic_beta_toolsets:browser(Driver, #{
        configs => #{<<"file_upload">> => #{enabled => true}},
        confirm => fun(_) -> true end,
        file_policy => WithCapture
    }),
    try
        {ok, Registry} = anthropic_tool:registry([Browser]),
        Context = #{ref => make_ref(), deadline => infinity},
        Input = #{
            <<"target">> => #{<<"type">> => <<"ref">>, <<"ref">> => <<"file-input">>},
            <<"paths">> => [File],
            <<"tab_id">> => <<"fixture-tab">>,
            <<"document_ids">> => [<<"doc_fixture">>, <<"doc_fixture">>]
        },
        Call = #{
            id => <<"upload">>,
            name => <<"file_upload">>,
            toolset_name => <<"browser">>,
            input => Input
        },
        {ok, #{
            content := [
                #{type := text, text := <<"Uploaded.">>},
                #{type := browser_state, state_changes := [Change, ActualHidden]}
            ]
        }} = anthropic_tool:result(Registry, Call, Context),
        ExpectedHidden = maps:remove(<<"path">>, Hidden),
        ExpectedHidden = ActualHidden,
        receive
            {upload_policy, <<"upload">>, <<"file_upload">>, <<"fixture-tab">>, [File]} -> ok
        after 1000 -> ct:fail(upload_policy_not_called)
        end,
        receive
            {uploaded, Input} -> ok
        after 1000 -> ct:fail(upload_not_dispatched)
        end,
        {ok, #{
            is_error := true,
            content := [
                #{type := text, text := <<"document not in the upload allowlist">>}
            ]
        }} = anthropic_tool:result(
            Registry, Call#{input := Input#{<<"document_ids">> := [<<"other">>]}}, Context
        ),
        receive
            {uploaded, _} -> ct:fail(unapproved_upload_dispatched)
        after 0 -> ok
        end
    after
        ok = anthropic_beta_toolset:close(Browser)
    end.

-doc "Stop the Messages runner on an invalid browser inventory without sending a model-visible tool result.".
-spec invalid_state_stops_runner(list()) -> ok.
invalid_state_stops_runner(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    Use = #{
        <<"type">> => <<"tool_use">>,
        <<"id">> => <<"tool-state">>,
        <<"name">> => <<"list_tabs">>,
        <<"toolset_name">> => <<"browser">>,
        <<"input">> => #{}
    },
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        routes => #{
            <<"/v1/messages">> => [
                messages_reply(#{
                    <<"id">> => <<"first">>,
                    <<"stop_reason">> => <<"tool_use">>,
                    <<"content">> => [Use]
                })
            ]
        }
    }),
    Tab = #{
        <<"tab_id">> => <<"duplicate">>,
        <<"active">> => true,
        <<"url">> => <<"https://fixture.invalid/">>,
        <<"title">> => <<"Fixture">>
    },
    Driver = #{
        members => [<<"list_tabs">>],
        execute => fun(_, _) -> {ok, [Tab]} end,
        state => fun(_) -> {ok, #{tabs => [Tab, Tab]}} end
    },
    {ok, Browser} = anthropic_beta_toolsets:browser(Driver, #{}),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)), api_key => "fixture"
        }),
        try
            {ok, Runner} = anthropic_client_beta_messages:tool_runner(Client, #{
                model => <<"fixture">>,
                max_tokens => 24,
                thread => false,
                tools => [Browser],
                messages => [#{role => <<"user">>, content => <<"tabs">>}]
            }),
            try
                {error, {toolset_usage, invalid_browser_state}} = anthropic_tool_runner:until_done(
                    Runner
                ),
                ok = anthropic_https_fixture:assert_complete(Fixture)
            after
                ok = anthropic_tool_runner:close(Runner)
            end
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_beta_toolset:close(Browser),
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Hold driver notices across state-only results and replay the newest download change after a refusal.".
-spec browser_deferred_changes(list()) -> ok.
browser_deferred_changes(_) ->
    Step = atomics:new(1, []),
    Url = <<"https://fixture.invalid/file">>,
    Started = #{
        <<"type">> => <<"download_started">>, <<"download_id">> => <<"d1">>, <<"url">> => Url
    },
    Failed = Started#{<<"type">> := <<"download_failed">>, <<"error">> => <<"interrupted">>},
    Refused = #{<<"type">> => <<"navigation_refused">>},
    Dialog = #{
        <<"type">> => <<"dialog_dismissed">>,
        <<"kind">> => <<"confirm">>,
        <<"message">> => <<"hello">>
    },
    Driver = #{
        members => [<<"list_tabs">>, <<"navigate">>, <<"get_page_text">>],
        execute => fun
            (#{member := <<"list_tabs">>}, _) -> {ok, []};
            (#{member := <<"get_page_text">>}, _) -> {ok, <<"page">>};
            (#{member := <<"navigate">>}, _) -> ct:fail(refused_navigation_dispatched)
        end,
        state => fun(_) ->
            Changes =
                case atomics:add_get(Step, 1, 1) of
                    1 -> [Refused, Dialog];
                    2 -> [Started, Refused, Failed];
                    3 -> []
                end,
            {ok, #{tabs => [], state_changes => Changes}}
        end
    },
    {ok, Browser} = anthropic_beta_toolsets:browser(Driver, #{
        url_policy => fun(_, _) -> {error, <<"Refused">>} end
    }),
    try
        {ok, Registry} = anthropic_tool:registry([Browser]),
        Context = #{ref => make_ref(), deadline => infinity},
        Base = #{id => <<"fixture">>, toolset_name => <<"browser">>},
        {ok, #{content := [#{type := browser_state, tabs := []}]}} =
            anthropic_tool:result(Registry, Base#{name => <<"list_tabs">>, input => #{}}, Context),
        {ok, #{
            is_error := true,
            content := [
                #{type := text, text := <<"Refused">>},
                #{type := text, text := <<"A navigation was refused.">>},
                #{type := text, text := <<"A confirm dialog \"hello\" was dismissed.">>}
            ]
        }} = anthropic_tool:result(
            Registry, Base#{name => <<"navigate">>, input => #{<<"url">> => Url}}, Context
        ),
        {ok, #{
            content := [
                #{type := text, text := <<"page">>},
                #{type := browser_state, tabs := [], state_changes := [Failed]}
            ]
        }} = anthropic_tool:result(
            Registry, Base#{name => <<"get_page_text">>, input => #{}}, Context
        ),
        ok
    after
        ok = anthropic_beta_toolset:close(Browser)
    end.

-doc "Cancel and observe the dead operation's callback without closing an application-owned toolset.".
-spec operation_owner_death(list()) -> ok.
operation_owner_death(_) ->
    Test = self(),
    Driver = #{
        members => [<<"screenshot">>],
        execute => fun
            (#{id := <<"hold">>}, _) ->
                Test ! {driver_entered, self()},
                receive
                    unexpected_release -> {error, <<"driver should have been cancelled">>}
                end;
            (#{id := <<"next">>}, _) ->
                {ok, #{<<"data">> => <<"AA==">>, <<"media_type">> => <<"image/png">>}}
        end
    },
    {ok, Toolset} = anthropic_beta_toolsets:computer(Driver, #{}),
    Base = #{name => <<"screenshot">>, input => #{}},
    Context = #{ref => make_ref(), deadline => infinity},
    try
        {Owner, Monitor} = spawn_monitor(fun() ->
            _ = anthropic_beta_toolset:execute(Toolset, Base#{id => <<"hold">>}, Context)
        end),
        Callback =
            receive
                {driver_entered, Pid} -> Pid
            after 1000 -> ct:fail(driver_not_entered)
            end,
        CallbackMonitor = monitor(process, Callback),
        _ = exit(Owner, kill),
        receive
            {'DOWN', Monitor, process, Owner, killed} -> ok
        after 1000 -> ct:fail(owner_survived)
        end,
        receive
            {'DOWN', CallbackMonitor, process, Callback, killed} -> ok
        after 1000 -> ct:fail(driver_survived)
        end,
        Deadline = erlang:monotonic_time(millisecond) + 1000,
        {ok, [#{type := image}]} = await_admission(Toolset, Base#{id => <<"next">>}, #{
            ref => make_ref(), deadline => Deadline
        }),
        ok
    after
        ok = anthropic_beta_toolset:close(Toolset)
    end.

-doc "Await the monitor's admission update without treating any outcome other than busy as retryable.".
-spec await_admission(
    anthropic_beta_toolset:toolset(), anthropic_tool:call(), anthropic_tool:context()
) ->
    {ok, [anthropic_beta_toolset:content()]}
    | {error, anthropic_beta_toolset:reason() | {tool_error, [anthropic_beta_toolset:content()]}}.
await_admission(Toolset, Call, #{deadline := Deadline} = Context) ->
    case anthropic_beta_toolset:execute(Toolset, Call, Context) of
        {error, busy} ->
            case erlang:monotonic_time(millisecond) < Deadline of
                true ->
                    receive
                    after 10 -> await_admission(Toolset, Call, Context)
                    end;
                false ->
                    {error, busy}
            end;
        Result ->
            Result
    end.

-type member_vector() :: #{
    binary() := binary() | json:decode_value()
}.

-doc "Compare exact driver inputs and ordered tool results for all Browser and Computer members against the fixture corpus.".
-spec member_corpus(list()) -> ok.
member_corpus(Config) ->
    Data = filename:join(proplists:get_value(data_dir, Config), "member-corpus.json"),
    {ok, Bytes} = file:read_file(Data),
    Rows = json:decode(Bytes),
    Browser = [Row || #{<<"family">> := <<"browser">>} = Row <- Rows],
    Computer = [Row || #{<<"family">> := <<"computer">>} = Row <- Rows],
    31 = length(Browser),
    17 = length(Computer),
    verify_family(browser, Browser),
    verify_family(computer, Computer).

-doc "Use a borrowed fixture driver with explicit consent and no browser, desktop or file access.".
-spec verify_family(browser | computer, [member_vector()]) -> ok.
verify_family(Family, Rows) ->
    Owner = self(),
    Actions = maps:from_list([
        {Name, {Input, Result}}
     || #{<<"name">> := Name, <<"input">> := Input, <<"driver_result">> := Result} <- Rows
    ]),
    Names = maps:keys(Actions),
    Tab = #{
        <<"tab_id">> => <<"tab-1">>,
        <<"title">> => <<"Fixture">>,
        <<"active">> => true,
        <<"url">> => <<"https://fixture.invalid/">>
    },
    Driver = #{
        members => Names,
        execute => fun(#{member := Name, input := Actual}, _) ->
            Owner ! {fixture_call, Name, Actual},
            {_, Result} = maps:get(Name, Actions),
            {ok, Result}
        end,
        state => fun(_) -> {ok, #{tabs => [Tab]}} end
    },
    Options = #{
        confirm => fun(_) -> true end, configs => #{Name => #{enabled => true} || Name <- Names}
    },
    {ok, Toolset} = anthropic_beta_toolset:new(Family, Driver, Options),
    try
        {ok, Registry} = anthropic_tool:registry([Toolset]),
        lists:foreach(fun(Row) -> verify_member(Registry, Row) end, Rows)
    after
        ok = anthropic_beta_toolset:close(Toolset)
    end.

-doc "Assert the original tool call ID, selected family, driver arguments and every value in the resulting blocks.".
-spec verify_member(anthropic_tool:registry(), member_vector()) -> ok.
verify_member(Registry, #{
    <<"family">> := Family,
    <<"name">> := Name,
    <<"input">> := Input,
    <<"blocks">> := Expected
}) ->
    Context = #{ref => make_ref(), deadline => infinity},
    Call = #{id => <<"fixture_call">>, name => Name, input => Input, toolset_name => Family},
    {ok, #{tool_use_id := <<"fixture_call">>, toolset_name := Family, content := Blocks} = Result} =
        anthropic_tool:result(Registry, Call, Context),
    Actual = json:decode(iolist_to_binary(json:encode(Blocks))),
    case {maps:is_key(is_error, Result), Actual} of
        {false, Expected} -> ok;
        Other -> ct:fail({member_result, Family, Name, Expected, Other})
    end,
    receive
        {fixture_call, Name, Input} -> ok;
        {fixture_call, Name, Seen} -> ct:fail({member_input, Family, Name, Input, Seen})
    after 1000 ->
        ct:fail({member_not_invoked, Family, Name})
    end.

-doc "Publish a Computer result and a driver-owned missing-tab refusal in one actual Messages turn.".
-spec runner_result(list()) -> ok.
runner_result(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    Use = #{
        <<"type">> => <<"tool_use">>,
        <<"id">> => <<"shot">>,
        <<"name">> => <<"cursor_position">>,
        <<"toolset_name">> => <<"computer">>,
        <<"input">> => #{}
    },
    MissingTab = Use#{
        <<"id">> := <<"missing-tab">>,
        <<"toolset_name">> := <<"browser">>,
        <<"name">> := <<"get_page_text">>,
        <<"input">> := #{<<"tab_id">> => <<"absent">>},
        <<"caller">> => #{<<"type">> => <<"direct">>}
    },
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        observer => self(),
        routes => #{
            <<"/v1/messages">> => lists:append(
                lists:duplicate(2, [
                    messages_reply(#{
                        <<"id">> => <<"first">>,
                        <<"stop_reason">> => <<"tool_use">>,
                        <<"content">> => [Use, MissingTab]
                    }),
                    messages_reply(#{
                        <<"id">> => <<"last">>,
                        <<"stop_reason">> => <<"end_turn">>,
                        <<"content">> => []
                    })
                ])
            )
        }
    }),
    Driver = #{
        members => [<<"cursor_position">>],
        execute => fun(#{member := <<"cursor_position">>}, _) ->
            {ok, #{<<"x">> => 12, <<"y">> => 34}}
        end
    },
    TabMissing =
        <<"The tab this call was addressed to is not open; nothing was returned. Use list_tabs to see what is open.">>,
    BrowserDriver = #{
        members => [<<"get_page_text">>],
        execute => fun(#{input := #{<<"tab_id">> := <<"absent">>}, tool_use := Observed}, _) ->
            MissingTab = Observed,
            {error, TabMissing}
        end,
        state => fun(_) -> {ok, #{tabs => []}} end
    },
    try
        {ok, Computer} = anthropic_beta_toolsets:computer(Driver, #{
            configs => #{
                <<"cursor_position">> => #{enabled => true}, <<"screenshot">> => #{enabled => false}
            },
            tool_configs => #{cache_control => null}
        }),
        {ok, Browser} = anthropic_beta_toolsets:browser(BrowserDriver, #{
            tool_configs => #{cache_control => null}
        }),
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)), api_key => "fixture"
        }),
        try
            Tools = #{computer => Computer, browser => Browser},
            ok = assert_borrowed_toolset_runner(Client, Tools, TabMissing),
            ok = assert_borrowed_toolset_runner(Client, Tools, TabMissing),
            ok = anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client),
            ok = anthropic_beta_toolset:close(Computer),
            ok = anthropic_beta_toolset:close(Browser)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Verify the borrowed toolsets survive a complete runner and remain fixed during its wire turns.".
-spec assert_borrowed_toolset_runner(
    anthropic_client:client(),
    #{computer := anthropic_beta_toolset:toolset(), browser := anthropic_beta_toolset:toolset()},
    binary()
) -> ok.
assert_borrowed_toolset_runner(Client, #{computer := Computer, browser := Browser}, TabMissing) ->
    {ok, Runner} = anthropic_client_beta_messages:tool_runner(Client, #{
        model => <<"fixture">>,
        max_tokens => 24,
        thread => false,
        tools => [Computer, Browser],
        messages => [#{role => <<"user">>, content => <<"position">>}]
    }),
    try
        {error, fixed_toolset} = anthropic_tool_runner:add_tools(Runner, [Browser]),
        {error, fixed_toolset} = anthropic_tool_runner:remove_tools(Runner, [<<"computer">>]),
        {ok, #{message := #{<<"id">> := <<"last">>}}} = anthropic_tool_runner:until_done(
            Runner
        ),
        #{
            <<"tools">> := [
                #{
                    <<"type">> := <<"computer_toolset_20260801">>,
                    <<"cache_control">> := null,
                    <<"configs">> := #{<<"screenshot">> := #{<<"enabled">> := false}}
                },
                #{<<"type">> := <<"browser_toolset_20260801">>, <<"cache_control">> := null}
            ]
        } = wire_request(),
        #{
            <<"messages">> := [
                _,
                _,
                #{
                    <<"content">> := [
                        #{
                            <<"type">> := <<"tool_result">>,
                            <<"tool_use_id">> := <<"shot">>,
                            <<"toolset_name">> := <<"computer">>,
                            <<"content">> := [
                                #{<<"type">> := <<"text">>, <<"text">> := <<"X=12,Y=34">>}
                            ]
                        },
                        #{
                            <<"type">> := <<"tool_result">>,
                            <<"tool_use_id">> := <<"missing-tab">>,
                            <<"toolset_name">> := <<"browser">>,
                            <<"is_error">> := true,
                            <<"content">> := [
                                #{<<"type">> := <<"text">>, <<"text">> := TabMissing}
                            ]
                        }
                    ]
                }
            ]
        } = wire_request(),
        ok
    after
        ok = anthropic_tool_runner:close(Runner)
    end.

-doc "Return one buffered Messages response with a tool call or terminal outcome.".
-spec messages_reply(anthropic_structured_output:message()) ->
    #{
        expect := #{method := binary()},
        response := #{status := 200, headers := #{binary() => binary()}, body := binary()}
    }.
messages_reply(Message) ->
    #{
        expect => #{method => <<"POST">>},
        response => #{
            status => 200,
            headers => #{<<"content-type">> => <<"application/json">>},
            body => iolist_to_binary(json:encode(Message))
        }
    }.

-doc "Decode the actual request captured by the loopback fixture.".
-spec wire_request() -> json:decode_value().
wire_request() ->
    receive
        {fixture_request, _, #{body := Body}} -> json:decode(Body)
    after 1000 -> error(missing_messages_request)
    end.

-doc "Close the local toolset during a driver call and confirm the callback exited before reporting success.".
-spec close_during_action(list()) -> ok.
close_during_action(_) ->
    Test = self(),
    Driver = #{
        members => [<<"screenshot">>],
        execute => fun(_, _) ->
            Test ! {active_driver, self()},
            receive
                release -> {ok, #{<<"data">> => <<"AA==">>, <<"media_type">> => <<"image/png">>}}
            end
        end
    },
    {ok, Toolset} = anthropic_beta_toolsets:computer(Driver, #{}),
    Context = #{ref => make_ref(), deadline => infinity},
    Call = #{id => <<"shot">>, name => <<"screenshot">>, input => #{}},
    {Caller, Monitor} = spawn_monitor(fun() ->
        Test ! {outcome, anthropic_beta_toolset:execute(Toolset, Call, Context)}
    end),
    try
        Callback =
            receive
                {active_driver, Pid} -> Pid
            after 3000 -> error(no_driver)
            end,
        Watch = monitor(process, Callback),
        {error, busy} = anthropic_beta_toolset:execute(Toolset, Call, Context),
        ok = anthropic_beta_toolset:close(Toolset),
        receive
            {'DOWN', Watch, process, Callback, killed} -> ok
        after 3000 -> error(driver_still_running)
        end,
        receive
            {outcome, {error, cancelled}} -> ok
        after 3000 -> error(no_cancellation)
        end,
        receive
            {'DOWN', Monitor, process, Caller, normal} -> ok
        after 3000 -> error(caller_still_running)
        end,
        {error, closed} = anthropic_beta_toolset:execute(Toolset, Call, Context),
        ok
    after
        _ = anthropic_beta_toolset:close(Toolset)
    end.

-doc "Check URL policy, confirmation, driver and state order, including the refusal path.".
-spec browser_policies(list()) -> ok.
browser_policies(_) ->
    Test = self(),
    Url = <<"https://fixture.invalid/">>,
    Tab = #{
        <<"tab_id">> => <<"main">>,
        <<"active">> => true,
        <<"title">> => <<"Fixture">>,
        <<"url">> => Url
    },
    Driver = #{
        members => [<<"navigate">>],
        execute => fun(#{input := Input}, _) ->
            Test ! {driver, Input},
            {ok, #{<<"url">> => Url, <<"title">> => <<"Fixture">>, <<"status">> => 200}}
        end,
        state => fun(_) ->
            Test ! state,
            {ok, #{tabs => [Tab]}}
        end
    },
    Confirm = fun(#{tab_id := Id, tab_url := Previous}) ->
        Test ! {confirm, Id, Previous},
        true
    end,
    Policy = fun(#{id := <<"turn">>, member := <<"navigate">>, tab_id := Named}, Address) ->
        Test ! {policy, Address, Named},
        case Address of
            Url -> ok;
            _ -> {error, <<"URL refused">>}
        end
    end,
    {ok, Toolset} = anthropic_beta_toolsets:browser(Driver, #{
        confirm => Confirm, url_policy => Policy
    }),
    try
        Context = #{ref => make_ref(), deadline => infinity},
        Call = #{id => <<"turn">>, name => <<"navigate">>, toolset_name => <<"browser">>},
        {ok, [
            #{
                type := text,
                text := <<"Navigated to https://fixture.invalid/ — Fixture (HTTP 200)"/utf8>>
            },
            #{type := browser_state, tabs := [Tab]}
        ]} = anthropic_beta_toolset:execute(Toolset, Call#{input => #{<<"url">> => Url}}, Context),
        receive
            {policy, Url, undefined} -> ok
        after 1000 -> error(no_policy)
        end,
        receive
            {confirm, undefined, undefined} -> ok
        after 1000 -> error(no_confirmation)
        end,
        receive
            {driver, #{<<"url">> := Url}} -> ok
        after 1000 -> error(no_driver_call)
        end,
        receive
            state -> ok
        after 1000 -> error(no_state)
        end,
        Refused = <<"https://refused.invalid">>,
        {error,
            {tool_error, [
                #{type := text, text := <<"URL refused">>}, #{type := browser_state, tabs := [Tab]}
            ]}} = anthropic_beta_toolset:execute(
            Toolset, Call#{input => #{<<"url">> => Refused}}, Context
        ),
        receive
            {policy, Refused, undefined} -> ok
        after 1000 -> error(no_refusal)
        end,
        receive
            state -> ok
        after 1000 -> error(no_state_after_refusal)
        end,
        assert_no_action(),
        {ok, Registry} = anthropic_tool:registry([Toolset]),
        {ok, #{
            toolset_name := <<"browser">>,
            is_error := true,
            content := [#{type := text, text := <<"URL refused">>}]
        }} = anthropic_tool:result(Registry, Call#{input => #{<<"url">> => Refused}}, Context),
        receive
            {policy, Refused, undefined} -> ok
        after 1000 -> error(no_runner_refusal)
        end,
        receive
            state -> ok
        after 1000 -> error(no_state_after_runner_refusal)
        end,
        assert_no_action(),
        {error,
            {tool_error, [
                #{
                    type := text,
                    text := <<"invalid input for browser member 'navigate': url: Field required">>
                },
                #{type := browser_state, tabs := [Tab]}
            ]}} = anthropic_beta_toolset:execute(Toolset, Call#{input => #{}}, Context),
        receive
            state -> ok
        after 1000 -> error(no_state_after_invalid_input)
        end,
        assert_no_action(),
        {ok, #{
            is_error := true,
            content := [
                #{
                    type := text,
                    text := <<"Error: unknown browser toolset member 'missing_member'">>
                }
            ]
        }} = anthropic_tool:result(
            Registry, Call#{name := <<"missing_member">>, input => #{}}, Context
        ),
        receive
            state -> ok
        after 1000 -> error(no_state_after_unknown_member)
        end,
        assert_no_action(),
        {ok, [_, #{type := browser_state, tabs := [Tab]}]} =
            anthropic_beta_toolset:execute(
                Toolset, Call#{input => #{<<"url">> => <<"back">>}}, Context
            ),
        receive
            {confirm, <<"main">>, Url} -> ok
        after 1000 -> error(missing_previous_tab_context)
        end,
        receive
            {driver, #{<<"url">> := <<"back">>}} -> ok
        after 1000 -> error(missing_history_driver_call)
        end,
        receive
            state -> ok
        after 1000 -> error(missing_history_state)
        end,
        receive
            {policy, <<"back">>, _} -> ct:fail(history_reached_url_policy)
        after 0 -> ok
        end,
        lists:foreach(
            fun({Named, PolicyId, Confirmed, Previous}) ->
                check_navigation_tab(
                    Toolset,
                    Call#{input => #{<<"url">> => Url, <<"tab_id">> => Named}},
                    Context,
                    #{policy => PolicyId, tab => Confirmed, url => Previous}
                )
            end,
            [
                {<<"main">>, <<"main">>, <<"main">>, Url},
                {<<>>, undefined, <<"main">>, Url},
                {<<"unreported">>, <<"unreported">>, <<"unreported">>, undefined}
            ]
        ),
        ok = anthropic_beta_toolset:close(Toolset),
        {error, closed} = anthropic_beta_toolset:execute(
            Toolset, Call#{input => #{<<"url">> => Url}}, Context
        ),
        ok
    after
        ok = anthropic_beta_toolset:close(Toolset)
    end.

-doc "Observe exact URL policy and confirmation identities before the named or active tab dispatch.".
-spec check_navigation_tab(
    anthropic_beta_toolset:toolset(),
    anthropic_tool:call(),
    anthropic_tool:context(),
    #{policy := binary() | undefined, tab := binary(), url := binary() | undefined}
) -> ok.
check_navigation_tab(
    Toolset,
    #{input := #{<<"url">> := Address} = Input} = Call,
    Context,
    #{policy := Policy, tab := Tab, url := Url}
) ->
    {ok, [#{type := text}, #{type := browser_state}]} = anthropic_beta_toolset:execute(
        Toolset, Call, Context
    ),
    receive
        {policy, Address, Policy} -> ok
    after 1000 -> ct:fail(missing_named_url_policy)
    end,
    receive
        {confirm, Tab, Url} -> ok
    after 1000 -> ct:fail(missing_tab_confirmation)
    end,
    receive
        {driver, Input} -> ok
    after 1000 -> ct:fail(missing_named_driver_call)
    end,
    receive
        state -> ok
    after 1000 -> ct:fail(missing_named_state)
    end.

-doc "Ensure a denied or invalid action has no confirmation or driver execution effect.".
-spec assert_no_action() -> ok.
assert_no_action() ->
    receive
        {confirm, _, _} -> error(unexpected_confirmation);
        {driver, Input} -> error({unexpected_driver_call, Input})
    after 0 -> ok
    end.

-doc "Route a screenshot by family while leaving a same-named plain function distinct.".
-spec computer_routing(list()) -> ok.
computer_routing(_) ->
    Test = self(),
    Driver = #{
        members => [<<"screenshot">>],
        execute => fun(#{member := <<"screenshot">>, input := Input}, _) ->
            Test ! {screenshot_arguments, Input},
            {ok, #{<<"data">> => <<"AA==">>, <<"media_type">> => <<"image/png">>}}
        end
    },
    {ok, Computer} = anthropic_beta_toolsets:computer(Driver, #{}),
    [#{type := <<"computer_toolset_20260801">>, configs := Config}] =
        anthropic_beta_toolset:tools(Computer),
    #{<<"left_click">> := #{enabled := false}} = Config,
    false = maps:is_key(<<"screenshot">>, Config),
    {ok, Plain} = anthropic_tool:new(
        #{name => <<"screenshot">>, input_schema => #{}},
        fun(_, _) -> {ok, <<"plain">>} end
    ),
    {ok, Registry} = anthropic_tool:registry([Plain, Computer]),
    Context = #{ref => make_ref(), deadline => infinity},
    Call = #{id => <<"shot">>, name => <<"screenshot">>, input => #{}},
    {ok, #{content := <<"plain">>}} = anthropic_tool:result(Registry, Call, Context),
    {ok, #{
        toolset_name := <<"computer">>,
        tool_use_id := <<"shot">>,
        content := [
            #{
                type := image,
                source := #{type := base64, data := <<"AA==">>, media_type := <<"image/png">>}
            }
        ]
    }} = anthropic_tool:result(Registry, Call#{toolset_name => <<"computer">>}, Context),
    receive
        {screenshot_arguments, Seen} when map_size(Seen) =:= 0 -> ok
    after 1000 -> ct:fail(missing_screenshot_arguments)
    end,
    Extra = #{<<"fixture_extra">> => null},
    {ok, #{toolset_name := <<"computer">>, content := [#{type := image}]}} =
        anthropic_tool:result(
            Registry, Call#{toolset_name => <<"computer">>, input := Extra}, Context
        ),
    receive
        {screenshot_arguments, Extra} -> ok
    after 1000 -> ct:fail(missing_explicit_null)
    end,
    {ok, #{
        toolset_name := <<"computer">>,
        is_error := true,
        content := [
            #{type := text, text := <<"Error: unknown computer toolset member 'unknown'">>}
        ]
    }} = anthropic_tool:result(
        Registry, Call#{toolset_name => <<"computer">>, name := <<"unknown">>}, Context
    ),
    receive
        {screenshot_arguments, _} -> ct:fail(unknown_screenshot_dispatched)
    after 0 -> ok
    end,
    ok = anthropic_beta_toolset:close(Computer),
    ok.
