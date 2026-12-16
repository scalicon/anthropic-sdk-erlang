%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_beta_toolset).

-behaviour(gen_server).

-moduledoc """
Project beta browser and computer calls onto an explicitly supplied borrowed
driver. The driver owns its actual browser or desktop session. Validation and
authorization run before the driver receives a call.
""".

-export([new/3, tools/1, execute/3, close/1]).
-export([family/1, member_descriptor/2, execution_descriptor/2]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2, format_status/1]).
-export_type([
    driver/0,
    driver_result/0,
    options/0,
    toolset/0,
    reason/0,
    content/0,
    usage_error/0,
    file_policy/0
]).

-type family() :: browser | computer.
-type json_object() :: #{binary() => json:decode_value()}.
-type action() :: #{
    id := binary(),
    member := binary(),
    family := family(),
    input := json_object(),
    raw_input := json_object(),
    tool_use => json_object(),
    tab_id => binary() | undefined
}.
-type confirmation() :: #{
    id := binary(),
    member := binary(),
    family := family(),
    input := json_object(),
    raw_input := json_object(),
    tool_use => json_object(),
    tab_id => binary() | undefined,
    tab_url => binary() | undefined
}.
-type driver_result() :: null | binary() | json_object() | [json_object()].
-type driver_error() :: binary() | [anthropic_mcp:projected_content()].
-type driver() :: #{
    members := [binary()],
    execute := fun(
        (action(), anthropic_tool:context()) -> {ok, driver_result()} | {error, driver_error()}
    ),
    state => fun((anthropic_tool:context()) -> {ok, browser_state()} | {error, binary()})
}.
-type browser_state() :: #{tabs := [json_object()], state_changes => [json_object()]}.
-type browser_view() :: #{
    tabs := [json_object()],
    pending := [json_object()],
    navigation_refused := boolean(),
    dialogs := [json_object()]
}.
-type file_policy() :: #{
    paths => fun((action(), [binary()]) -> {ok, [binary()]} | {error, binary()}),
    document_ids => fun((action(), [binary()]) -> {ok, [binary()]} | {error, binary()}),
    visible => fun((binary()) -> boolean())
}.
-type config() :: #{enabled => boolean(), defer_loading => boolean()}.
-type tool_configs() :: #{cache_control => json_object() | null}.
-type options() :: #{
    configs => #{binary() => config()},
    tool_configs => tool_configs(),
    confirm => fun((confirmation()) -> boolean() | {error, binary()}),
    url_policy => fun((action(), binary()) -> ok | {error, binary()}),
    file_policy => file_policy()
}.
-type content() ::
    anthropic_mcp:projected_content()
    | #{type := browser_state, tabs := [json_object()], state_changes => [json_object()]}.
-type reason() ::
    invalid_toolset
    | wrong_family
    | closed
    | busy
    | cleanup_timeout
    | cancelled
    | deadline
    | callback_failed
    | usage_error().
-type usage_error() ::
    {toolset_usage, invalid_url_policy | invalid_browser_state | browser_state_failed | closed}.
-type preparation() :: {ok, action()} | {error, binary() | usage_error()}.
-type outcome() :: {ok, [content()]} | {error, reason() | {tool_error, [content()]}}.
-type rendered() :: {ok, [content()]} | {opened, binary()} | {error, driver_error()}.
-type callback_outcome() :: #{outcome := outcome(), browser => browser_view()}.
-type definition() :: #{
    type := binary(), configs := #{binary() => config()}, cache_control => json_object()
}.
-type toolset() :: #{
    toolset_family := family(),
    definition := definition(),
    driver := driver(),
    options := options(),
    enabled := [binary()],
    lifecycle := pid(),
    cleanup := atomics:atomics_ref()
}.
-type activity() :: #{
    owner := pid(),
    monitor := reference(),
    ref := reference(),
    callback := undefined | #{pid := pid(), monitor := reference()},
    owner_down := boolean(),
    leaving := undefined | #{from := gen_server:from(), browser := browser_view() | undefined}
}.
-type closing() :: #{waiters := [gen_server:from()], timer := reference()}.
-type lifecycle() :: #{
    owner := reference(),
    active := activity() | undefined,
    closing := closing() | undefined,
    cleanup := atomics:atomics_ref(),
    browser := browser_view()
}.
-type lifecycle_request() ::
    {enter, reference()}
    | {attach, reference()}
    | {leave, reference(), browser_view() | undefined}
    | close.
-type lifecycle_reply() :: ok | {ok, pending} | {error, reason()}.
-type action_reply() :: {ok, browser_view()} | lifecycle_reply().

-doc false.
-spec new(family(), driver(), options()) -> {ok, toolset()} | {error, reason()}.
new(Family, #{members := Members, execute := Execute} = Driver, Options) when
    is_list(Members), is_function(Execute, 2), is_map(Options)
->
    Names = member_names(Family),
    Configs = maps:get(configs, Options, #{}),
    case valid_definition(Family, Driver, Options, Names, Configs) of
        true ->
            Enabled = [
                Name
             || Name <- Names, lists:member(Name, Members), enabled(Name, Family, Configs)
            ],
            Wire = lists:foldl(
                fun(Name, Acc) ->
                    Existing = maps:get(Name, Acc, #{}),
                    Acc#{Name => Existing#{enabled => false}}
                end,
                Configs,
                Names -- Members
            ),
            Definition = maps:merge(
                maps:get(tool_configs, Options, #{}),
                #{type => discriminator(Family), configs => Wire}
            ),
            case
                lists:any(fun(Name) -> needs_confirmation(Family, Name) end, Enabled) andalso
                    not is_map_key(confirm, Options)
            of
                true ->
                    {error, invalid_toolset};
                false ->
                    Cleanup = atomics:new(1, []),
                    case gen_server:start(?MODULE, {self(), Cleanup}, []) of
                        {ok, Lifecycle} ->
                            {ok, #{
                                toolset_family => Family,
                                driver => Driver,
                                options => Options,
                                enabled => Enabled,
                                definition => Definition,
                                lifecycle => Lifecycle,
                                cleanup => Cleanup
                            }};
                        {error, _} ->
                            {error, closed}
                    end
            end;
        false ->
            {error, invalid_toolset}
    end;
new(_, _, _) ->
    {error, invalid_toolset}.

-doc "Return the wire toolset definition without invoking its driver.".
-spec tools(toolset()) -> [definition()].
tools(#{definition := Definition}) ->
    [Definition].

-doc false.
-spec family(toolset()) -> family().
family(#{toolset_family := Family}) ->
    Family.

-doc "Prevent new calls through this toolset. The borrowed driver remains owned by the application.".
-spec close(toolset()) -> lifecycle_reply().
close(#{lifecycle := Lifecycle, cleanup := Cleanup}) ->
    case lifecycle_call(Lifecycle, close, 6000) of
        {error, closed} ->
            case atomics:get(Cleanup, 1) of
                1 -> ok;
                _ -> {error, cleanup_timeout}
            end;
        Result ->
            Result
    end.

-doc "Run one validated toolset call with the supplied deadline and cancellation reference.".
-spec execute(toolset(), anthropic_tool:call(), anthropic_tool:context()) -> outcome().
execute(#{toolset_family := Family} = Toolset, #{toolset_name := Name} = Call, Context) ->
    case Name =:= atom_to_binary(Family) of
        true -> execute(Toolset, maps:remove(toolset_name, Call), Context);
        false -> {error, wrong_family}
    end;
execute(#{lifecycle := Lifecycle} = Toolset, Call, #{ref := Ref, deadline := Deadline} = Context) ->
    case lifecycle_call(Lifecycle, {enter, Ref}, 5000) of
        {ok, Browser} when is_map(Browser) ->
            Result = anthropic_callback:run(Ref, Deadline, fun() ->
                _ = put(anthropic_toolset_callback, Lifecycle),
                case lifecycle_call(Lifecycle, {attach, Ref}, 5000) of
                    ok -> dispatch(Toolset, Call, #{context => Context, browser => Browser});
                    {error, _} = Error -> #{outcome => Error}
                end
            end),
            complete_action(
                Result, lifecycle_call(Lifecycle, {leave, Ref, observed_browser(Result)}, 5000)
            );
        {error, _} = Error ->
            Error
    end.

-doc "Translate lifecycle process exit and bounded admission independently from a driver deadline.".
-spec lifecycle_call(pid(), lifecycle_request(), 5000 | 6000) -> action_reply().
lifecycle_call(Pid, close, Timeout) ->
    request_lifecycle(Pid, {close, get(anthropic_toolset_callback) =:= Pid}, Timeout);
lifecycle_call(Pid, Request, Timeout) ->
    request_lifecycle(Pid, Request, Timeout).

-doc "Await one local coordinator reply without exposing driver data in errors.".
-spec request_lifecycle(
    pid(),
    lifecycle_request() | {close, boolean()},
    5000 | 6000
) ->
    action_reply().
request_lifecycle(Pid, Request, Timeout) ->
    try
        gen_server:call(Pid, Request, Timeout)
    catch
        exit:{timeout, _} -> {error, cleanup_timeout};
        exit:{_, _} -> {error, closed}
    end.

-doc "Do not deliver an outcome when the toolset closed concurrently with the action.".
-spec complete_action(
    {ok, callback_outcome()} | {error, timeout | cancelled | callback_failed}, action_reply()
) -> outcome().
complete_action({ok, #{outcome := Outcome}}, ok) -> Outcome;
complete_action({ok, _}, _) -> {error, closed};
complete_action({error, timeout}, _) -> {error, deadline};
complete_action({error, _} = Error, _) -> Error.

-doc "Retain the updated browser view only after a finished and validated driver observation.".
-spec observed_browser({ok, callback_outcome()} | {error, timeout | cancelled | callback_failed}) ->
    browser_view() | undefined.
observed_browser({ok, #{browser := Browser}}) -> Browser;
observed_browser(_) -> undefined.

-doc false.
-spec init({pid(), atomics:atomics_ref()}) -> {ok, lifecycle()}.
init({Owner, Cleanup}) ->
    Browser = #{tabs => [], pending => [], navigation_refused => false, dialogs => []},
    {ok, #{
        owner => monitor(process, Owner),
        active => undefined,
        closing => undefined,
        cleanup => Cleanup,
        browser => Browser
    }}.

-doc false.
-spec handle_call(lifecycle_request() | {close, boolean()}, gen_server:from(), lifecycle()) ->
    {reply, action_reply(), lifecycle()}
    | {noreply, lifecycle()}
    | {stop, normal, lifecycle_reply(), lifecycle()}.
handle_call(
    {enter, Ref},
    {Owner, _},
    #{active := undefined, closing := undefined, browser := Browser} = State
) ->
    Activity = #{
        owner => Owner,
        monitor => monitor(process, Owner),
        ref => Ref,
        callback => undefined,
        owner_down => false,
        leaving => undefined
    },
    {reply, {ok, Browser}, State#{active := Activity}};
handle_call({enter, _}, _, #{closing := undefined} = State) ->
    {reply, {error, busy}, State};
handle_call({enter, _}, _, State) ->
    {reply, {error, closed}, State};
handle_call(
    {attach, Ref},
    {Callback, _},
    #{
        active := #{ref := Ref, owner_down := false, callback := undefined} = Active,
        closing := undefined
    } = State
) ->
    {reply, ok, State#{
        active := Active#{callback := #{pid => Callback, monitor => monitor(process, Callback)}}
    }};
handle_call({attach, _}, _, State) ->
    {reply, {error, closed}, State};
handle_call(
    {leave, Ref, Browser},
    {Owner, _} = From,
    #{active := #{ref := Ref, owner := Owner} = Active} = State
) ->
    settle_action(State#{active := Active#{leaving := #{from => From, browser => Browser}}});
handle_call({leave, _, _}, _, State) ->
    {reply, {error, closed}, State};
handle_call({close, _}, _, #{active := undefined, cleanup := Cleanup} = State) ->
    ok = atomics:put(Cleanup, 1, 1),
    {stop, normal, ok, State};
handle_call({close, Reentrant}, From, #{closing := undefined} = State) ->
    case Reentrant of
        true ->
            {reply, {ok, pending}, begin_close([], State)};
        false ->
            cancel_action(State),
            {noreply, begin_close([From], State)}
    end;
handle_call({close, true}, _, State) ->
    {reply, {ok, pending}, State};
handle_call({close, false}, From, #{closing := #{waiters := Waiters} = Closing} = State) ->
    {noreply, State#{closing := Closing#{waiters := [From | Waiters]}}}.

-doc false.
-spec handle_cast(term(), lifecycle()) -> {noreply, lifecycle()}.
handle_cast(_, State) ->
    {noreply, State}.

-doc false.
-spec handle_info(term(), lifecycle()) -> {noreply, lifecycle()} | {stop, normal, lifecycle()}.
handle_info(
    {'DOWN', Ref, process, _, _}, #{owner := Ref, active := undefined, cleanup := Cleanup} = State
) ->
    ok = atomics:put(Cleanup, 1, 1),
    {stop, normal, State};
handle_info({'DOWN', Ref, process, _, _}, #{owner := Ref, closing := undefined} = State) ->
    cancel_action(State),
    {noreply, begin_close([], State)};
handle_info(
    {'DOWN', Monitor, process, _, _},
    #{active := #{callback := #{monitor := Monitor}} = Active} = State
) ->
    settle_action(State#{active := Active#{callback := undefined}});
handle_info(
    {'DOWN', Monitor, process, _, _}, #{active := #{monitor := Monitor} = Active} = State
) ->
    kill_action(maps:get(callback, Active)),
    settle_action(State#{active := Active#{owner_down := true}});
handle_info(
    {timeout, Timer, close}, #{closing := #{timer := Timer} = Closing, active := Active} = State
) ->
    cancel_action(State),
    kill_action(maps:get(callback, Active)),
    finish_close(Closing, {error, cleanup_timeout}),
    {stop, normal, State};
handle_info(_, State) ->
    {noreply, State}.

-doc "Release admission only after an attached callback exits and the invocation completes or loses its owner.".
-spec settle_action(lifecycle()) -> {noreply, lifecycle()} | {stop, normal, lifecycle()}.
settle_action(#{active := #{callback := undefined, owner_down := true}} = State) ->
    finish_action(State, undefined, undefined);
settle_action(
    #{active := #{callback := undefined, leaving := #{from := From, browser := Browser}}} = State
) ->
    finish_action(State, From, Browser);
settle_action(State) ->
    {noreply, State}.

-doc "Return action and close replies only after the monitored callback termination barrier.".
-spec finish_action(lifecycle(), gen_server:from() | undefined, browser_view() | undefined) ->
    {noreply, lifecycle()} | {stop, normal, lifecycle()}.
finish_action(
    #{active := #{monitor := Monitor}, closing := Closing, cleanup := Cleanup} = State,
    From,
    Browser
) ->
    _ = demonitor(Monitor, [flush]),
    Next = State#{active := undefined},
    case Closing of
        undefined ->
            reply_action(From, ok),
            {noreply,
                case Browser of
                    undefined -> Next;
                    _ -> Next#{browser := Browser}
                end};
        _ ->
            reply_action(From, {error, closed}),
            ok = atomics:put(Cleanup, 1, 1),
            finish_close(Closing, ok),
            {stop, normal, Next}
    end.

-doc "Reply only when the invocation is still waiting for the termination acknowledgment.".
-spec reply_action(gen_server:from() | undefined, ok | {error, closed}) -> ok.
reply_action(undefined, _) -> ok;
reply_action(From, Outcome) -> gen_server:reply(From, Outcome).

-doc "Request termination of an attached callback while its independent monitor remains active.".
-spec kill_action(undefined | #{pid := pid(), monitor := reference()}) -> ok.
kill_action(undefined) ->
    ok;
kill_action(#{pid := Pid}) ->
    _ = exit(Pid, kill),
    ok.

-doc false.
-spec format_status(gen_server:format_status()) -> gen_server:format_status().
format_status(Status) ->
    maps:without([message, log, reason], Status#{state => redacted}).

-doc "Request cancellation from the caller that owns the monitored action.".
-spec cancel_action(lifecycle()) -> ok.
cancel_action(#{active := #{owner := Owner, ref := Ref}}) ->
    Owner ! {anthropic_cancel, Ref},
    ok.

-doc "Stop admission and bound the wait for confirmed resource release.".
-spec begin_close([gen_server:from()], lifecycle()) -> lifecycle().
begin_close(Waiters, State) ->
    State#{closing := #{waiters => Waiters, timer => erlang:start_timer(5000, self(), close)}}.

-doc "Resolve the close waiter once, with the actual cleanup outcome.".
-spec finish_close(closing(), lifecycle_reply()) -> ok.
finish_close(#{waiters := Waiters, timer := Timer}, Result) ->
    _ = erlang:cancel_timer(Timer),
    lists:foreach(fun(From) -> gen_server:reply(From, Result) end, Waiters).

-doc "Read the canonical member names from the same schema used for beta resource validation.".
-spec member_names(family()) -> [binary()].
member_names(Family) ->
    Id =
        case Family of
            browser -> <<"BetaBrowserMemberName">>;
            computer -> <<"BetaComputerMemberName">>
        end,
    {ok, #{shape := #{type := {literal, Names}}}} = anthropic_schema:descriptor(Id),
    Names.

-doc "Use the provider wire discriminator for this toolset family.".
-spec discriminator(family()) -> <<_:192>> | <<_:200>>.
discriminator(browser) -> <<"browser_toolset_20260801">>;
discriminator(computer) -> <<"computer_toolset_20260801">>.

-doc "Check driver members, capability configuration and callback arities before use.".
-spec valid_definition(family(), driver(), options(), [binary()], #{binary() => config()}) ->
    boolean().
valid_definition(Family, #{members := Members} = Driver, Options, Names, Configs) ->
    length(Members) =:= length(lists:usort(Members)) andalso Members -- Names =:= [] andalso
        maps:keys(Driver) -- [members, execute, state] =:= [] andalso
        maps:keys(Options) -- [configs, tool_configs, confirm, url_policy, file_policy] =:= [] andalso
        (Family =:= computer orelse is_function(maps:get(state, Driver, undefined), 1)) andalso
        is_map(Configs) andalso maps:keys(Configs) -- Names =:= [] andalso
        lists:all(fun valid_config/1, maps:values(Configs)) andalso
        valid_tool_configs(maps:get(tool_configs, Options, #{})) andalso
        optional_callback(confirm, 1, Options) andalso optional_callback(url_policy, 2, Options) andalso
        valid_file_policy(maps:get(file_policy, Options, #{})).

-doc "Only enabled overrides are interpreted by the runtime registry.".
-spec valid_config(config()) -> boolean().
valid_config(Config) when is_map(Config) ->
    maps:keys(Config) -- [enabled, defer_loading] =:= [] andalso
        lists:all(fun is_boolean/1, maps:values(Config));
valid_config(_) ->
    false.

-doc "Preserve an explicit cache null and validate a cache object with the shared beta descriptor.".
-spec valid_tool_configs(tool_configs()) -> boolean().
valid_tool_configs(#{cache_control := null} = Options) when map_size(Options) =:= 1 ->
    true;
valid_tool_configs(#{cache_control := Cache} = Options) when map_size(Options) =:= 1 ->
    case
        anthropic_serialization:serialize(<<"BetaCacheControlEphemeralParam">>, Cache, #{
            location => body
        })
    of
        {ok, _} -> true;
        {error, _} -> false
    end;
valid_tool_configs(Options) ->
    Options =:= #{}.

-doc "Validate a file policy without invoking it or reading application files.".
-spec valid_file_policy(file_policy()) -> boolean().
valid_file_policy(Policy) when is_map(Policy) ->
    maps:keys(Policy) -- [paths, document_ids, visible] =:= [] andalso
        optional_callback(paths, 2, Policy) andalso optional_callback(document_ids, 2, Policy) andalso
        optional_callback(visible, 1, Policy);
valid_file_policy(_) ->
    false.

-doc "Accept an omitted callback or a function of the required arity.".
-spec optional_callback(atom(), non_neg_integer(), #{atom() => term()}) -> boolean().
optional_callback(Key, Arity, Options) ->
    case maps:find(Key, Options) of
        {ok, Callback} -> is_function(Callback, Arity);
        error -> true
    end.

-doc "Keep beta browser's default-disabled members disabled unless explicitly enabled.".
-spec enabled(binary(), family(), #{binary() => config()}) -> boolean().
enabled(Name, Family, Configs) ->
    Default =
        Family =:= computer orelse
            not lists:member(
                Name,
                [<<"file_upload">>, <<"read_console">>, <<"read_network">>, <<"javascript_exec">>]
            ),
    maps:get(enabled, maps:get(Name, Configs, #{}), Default).

-doc "Identify members that require an explicit confirmation callback.".
-spec needs_confirmation(family(), binary()) -> boolean().
needs_confirmation(browser, Name) ->
    lists:member(Name, [<<"javascript_exec">>, <<"file_upload">>]);
needs_confirmation(computer, Name) ->
    lists:member(Name, [<<"type">>, <<"key">>, <<"hold_key">>]).

-doc "Validate and run a member, then obtain browser state even when the action was refused.".
-spec dispatch(
    toolset(), anthropic_tool:call(), #{
        context := anthropic_tool:context(), browser := browser_view()
    }
) -> callback_outcome().
dispatch(
    #{toolset_family := Family, driver := Driver, options := Options} = Toolset,
    #{name := Member} = Call,
    #{context := Context, browser := #{tabs := Tabs} = Browser}
) ->
    Finish = #{context => Context, options => Options, browser => Browser, member => Member},
    case prepare_call(Toolset, Call, Tabs) of
        {ok, #{member := Name, input := Input} = Action} ->
            Result = driver_action(Family, Name, Input, Action, #{
                driver => Driver, context => Context
            }),
            finish(Family, Result, Driver, Finish);
        {error, {toolset_usage, _}} = Error ->
            #{outcome => Error};
        {error, _} = Error ->
            finish(Family, Error, Driver, Finish)
    end.

-doc "Isolate ordinary driver exceptions while still collecting browser state after a failed action.".
-spec driver_action(
    family(),
    binary(),
    json_object(),
    action(),
    #{driver := driver(), context := anthropic_tool:context()}
) -> rendered().
driver_action(Family, Name, Input, Action, #{driver := #{execute := Execute}, context := Context}) ->
    try Execute(Action, Context) of
        {ok, Value} -> render(Family, Name, Input, Value);
        {error, Blocks} when is_list(Blocks) -> {error, Blocks};
        {error, Text} -> {error, bounded(Text)};
        _ -> {error, <<"Invalid toolset result">>}
    catch
        _:_ -> {error, <<"Toolset driver failed">>}
    end.

-doc "Select one concrete input schema and apply URL, upload and confirmation policies in order.".
-spec prepare_call(toolset(), anthropic_tool:call(), [json_object()]) -> preparation().
prepare_call(
    #{toolset_family := Family, enabled := Enabled, options := Options} = Toolset,
    #{id := Id, name := Name, input := Input} = Call,
    Tabs
) ->
    case lists:member(Name, Enabled) of
        false ->
            {error, member_refusal(Name, Family, Toolset)};
        true ->
            case
                anthropic_serialization:serialize(execution_descriptor(Family, Name), Input, #{
                    location => body
                })
            of
                {ok, Projected} when is_map(Projected) ->
                    Action = #{
                        id => Id,
                        family => Family,
                        member => Name,
                        input => Projected,
                        raw_input => Input
                    },
                    apply_policies(maps:merge(Action, maps:with([tool_use], Call)), Options, Tabs);
                {error, {model_error, #{path := Path, reason := Reason}}} ->
                    {error, input_error(Family, Name, Path, Reason)};
                _ ->
                    {error, <<"Invalid toolset input">>}
            end
    end.

-doc "Show the invalid field and safe validator reason without echoing the rejected value.".
-spec input_error(family(), binary(), anthropic_schema:value_path(), anthropic_model:reason()) ->
    <<_:64, _:_*8>>.
input_error(Family, Name, Path, Reason) ->
    Location =
        case Path of
            [] ->
                <<>>;
            _ ->
                iolist_to_binary([lists:join(<<".">>, [path_part(Part) || Part <- Path]), <<": ">>])
        end,
    Problem =
        case Reason of
            missing -> <<"Field required">>;
            null_not_allowed -> <<"null is not allowed">>;
            invalid_type -> <<"invalid type or value">>;
            _ -> atom_to_binary(Reason)
        end,
    Kind = atom_to_binary(Family),
    <<"invalid input for ", Kind/binary, " member '", Name/binary, "': ", Location/binary,
        Problem/binary>>.

-doc "Render one element of a validation location with control characters removed.".
-spec path_part(binary() | non_neg_integer()) -> binary().
path_part(Part) when is_binary(Part) ->
    truncate(bounded(Part), 200);
path_part(Part) when is_integer(Part) ->
    integer_to_binary(Part).

-doc "Distinguish an unknown name, disabled configuration and missing application driver capability.".
-spec member_refusal(binary(), family(), toolset()) -> binary().
member_refusal(Name, Family, #{driver := #{members := Served}, options := Options}) ->
    Label = atom_to_binary(Family),
    case lists:member(Name, member_names(Family)) of
        false ->
            Safe = quoted_member(Name),
            <<"Error: unknown ", Label/binary, " toolset member '", Safe/binary, "'">>;
        true ->
            case
                lists:member(Name, Served) orelse maps:is_key(Name, maps:get(configs, Options, #{}))
            of
                true ->
                    <<"The '", Name/binary,
                        "' action is not permitted by this application's permissions and cannot be used in this session.">>;
                false ->
                    <<"The ", Label/binary, " toolset member '", Name/binary,
                        "' is not available in this environment.">>
            end
    end.

-doc "Fold apostrophes and spacing in a model-supplied member name before quoting it in a refusal.".
-spec quoted_member(binary()) -> binary().
quoted_member(Name) ->
    Line = truncate(bounded(Name), 200),
    string:trim(re:replace(Line, <<"[' ]+">>, <<" ">>, [global, {return, binary}])).

-doc "Select the local driver input projection for a concrete member.".
-spec execution_descriptor(family(), binary()) -> <<_:64, _:_*8>>.
execution_descriptor(Family, Name) ->
    <<"LocalToolset:", (member_descriptor(Family, Name))/binary>>.

-doc false.
-spec member_descriptor(family(), binary()) -> binary().
member_descriptor(Family, Name) ->
    Prefix =
        case Family of
            browser -> <<"BetaBrowser">>;
            computer -> <<"BetaComputer">>
        end,
    Words = [
        <<(C - 32), Rest/binary>>
     || <<C, Rest/binary>> <- binary:split(Name, <<"_">>, [global])
    ],
    iolist_to_binary([Prefix, Words, <<"Input">>]).

-doc "Apply pre-execution policies in provider order and fail closed on callback errors.".
-spec apply_policies(action(), options(), [json_object()]) -> preparation().
apply_policies(Action, Options, Tabs) ->
    try url_policy(Action, Options) of
        {ok, Addressed} ->
            case file_policy(Addressed, Options) of
                {ok, Resolved} -> confirm(Resolved, Options, Tabs);
                {error, _} = Error -> Error
            end;
        {error, _} = Error ->
            Error
    catch
        _:_ -> {error, <<"Toolset policy refused the action">>}
    end.

-doc "Canonicalize browser history commands and consult the URL policy for actual addresses.".
-spec url_policy(action(), options()) -> preparation().
url_policy(
    #{family := browser, member := <<"navigate">>, input := #{<<"url">> := Url} = Input} = Action,
    Options
) ->
    Word = string:lowercase(string:trim(Url)),
    case lists:member(Word, [<<"back">>, <<"forward">>, <<"reload">>]) of
        true -> {ok, Action#{input := Input#{<<"url">> := Word}}};
        false -> check_url(Action, Url, Options)
    end;
url_policy(Action, _) ->
    {ok, Action}.

-doc "Accept a URL only when the installed policy explicitly allows it.".
-spec check_url(action(), binary(), options()) -> preparation().
check_url(Action, Url, #{url_policy := Policy}) ->
    try Policy(policy_context(Action), Url) of
        ok -> {ok, Action};
        {error, Text} when is_binary(Text) -> {error, bounded(Text)};
        _ -> {error, {toolset_usage, invalid_url_policy}}
    catch
        _:_ -> {error, <<"refused by the URL policy">>}
    end;
check_url(Action, _, _) ->
    {ok, Action}.

-doc "Expose the tab named by a validated input, treating an empty name as the default tab.".
-spec policy_context(action()) -> action().
policy_context(#{input := Input} = Action) ->
    Tab =
        case maps:get(<<"tab_id">>, Input, undefined) of
            Id when is_binary(Id), Id =/= <<>> -> Id;
            _ -> undefined
        end,
    Action#{tab_id => Tab}.

-doc "Require the application to resolve any named local upload paths or document IDs.".
-spec file_policy(action(), options()) -> {ok, action()} | {error, binary()}.
file_policy(#{family := browser, member := <<"file_upload">>} = Action, Options) ->
    upload_result(
        lists:foldl(
            fun resolve_upload/2,
            {ok, Action, maps:get(file_policy, Options, #{})},
            [{<<"paths">>, paths}, {<<"document_ids">>, document_ids}]
        )
    );
file_policy(Action, _) ->
    {ok, Action}.

-doc "Propagate only vetted entries to the browser driver.".
-spec resolve_upload(
    {binary(), paths | document_ids}, {ok, action(), file_policy()} | {error, binary()}
) ->
    {ok, action(), file_policy()} | {error, binary()}.
resolve_upload(_, {error, _} = Error) ->
    Error;
resolve_upload({Key, Callback}, {ok, #{input := Input} = Action, Policy} = Current) ->
    case maps:get(Key, Input, []) of
        [] ->
            Current;
        null ->
            Current;
        Values ->
            case maps:find(Callback, Policy) of
                {ok, Resolve} ->
                    case Resolve(policy_context(Action), Values) of
                        {ok, Items} when is_list(Items) ->
                            case lists:all(fun is_binary/1, Items) of
                                true -> {ok, Action#{input := Input#{Key := Items}}, Policy};
                                false -> {error, <<"Invalid file policy result">>}
                            end;
                        {error, Text} ->
                            {error, bounded(Text)};
                        _ ->
                            {error, <<"Invalid file policy result">>}
                    end;
                error ->
                    {error, missing_upload_policy(Callback)}
            end
    end.

-doc "Distinguish missing local upload roots from a missing document allowlist.".
-spec missing_upload_policy(paths | document_ids) -> <<_:336>> | <<_:384>>.
missing_upload_policy(paths) ->
    <<"file_upload has no configured upload roots">>;
missing_upload_policy(document_ids) ->
    <<"file_upload has no configured document allowlist">>.

-doc "Return the approved input without policy callback state.".
-spec upload_result({ok, action(), file_policy()} | {error, binary()}) ->
    {ok, action()} | {error, binary()}.
upload_result({ok, Action, _}) -> {ok, Action};
upload_result({error, _} = Error) -> Error.

-doc "Request application confirmation where configured.".
-spec confirm(action(), options(), [json_object()]) -> {ok, action()} | {error, binary()}.
confirm(#{member := Name} = Action, #{confirm := Confirm}, Tabs) ->
    try Confirm(confirmation(Action, Tabs)) of
        true ->
            {ok, Action};
        {error, Text} when is_binary(Text) ->
            {error, bounded(Text)};
        _ ->
            {error,
                <<"The user did not grant permission to run '", Name/binary,
                    "'. Do not retry it unless the user asks you to.">>}
    catch
        _:_ ->
            {error,
                <<"Permission to run '", Name/binary,
                    "' could not be obtained (the confirmation prompt failed). Do not retry it unless the user asks you to.">>}
    end;
confirm(Action, _, _) ->
    {ok, Action}.

-doc "Enrich Browser confirmation with the last reported target tab without reading the driver.".
-spec confirmation(action(), [json_object()]) -> confirmation().
confirmation(#{family := browser} = Action, Tabs) ->
    #{tab_id := Explicit} = policy_context(Action),
    case lists:search(fun(Tab) -> target_tab(Explicit, Tab) end, Tabs) of
        {value, #{<<"tab_id">> := Id, <<"url">> := Url}} ->
            Action#{tab_id => Id, tab_url => Url};
        _ ->
            Action#{tab_id => Explicit, tab_url => undefined}
    end;
confirmation(Action, _) ->
    Action.

-doc "Identify a named tab, or the active tab when the action omits its target.".
-spec target_tab(binary() | undefined, json_object()) -> boolean().
target_tab(undefined, #{<<"active">> := true}) -> true;
target_tab(Id, #{<<"tab_id">> := Id}) when is_binary(Id) -> true;
target_tab(_, _) -> false.

-doc "Render driver observations as Anthropic text or image content.".
-spec render(family(), binary(), json_object(), driver_result()) ->
    rendered().
render(_, Name, _, #{<<"data">> := Data} = Image) when
    Name =:= <<"screenshot">>; Name =:= <<"zoom">>
->
    Mime = maps:get(<<"media_type">>, Image, <<"image/png">>),
    case anthropic_mcp:mcp_content(#{type => image, data => Data, mime_type => Mime}) of
        {ok, Block} -> {ok, [Block]};
        {error, _} -> {error, <<"Invalid screenshot result">>}
    end;
render(computer, <<"cursor_position">>, _, #{<<"x">> := X, <<"y">> := Y}) when
    is_integer(X), is_integer(Y)
->
    {ok, [text(iolist_to_binary(io_lib:format("X=~B,Y=~B", [X, Y])))]};
render(computer, <<"left_mouse_down">>, Input, Value) ->
    render_value(<<"Left mouse button pressed.">>, Input, Value);
render(computer, <<"left_mouse_up">>, Input, Value) ->
    render_value(<<"Left mouse button released.">>, Input, Value);
render(browser, <<"navigate">>, _, #{<<"url">> := Url} = Result) ->
    Title =
        case maps:get(<<"title">>, Result, null) of
            null -> <<>>;
            Value -> <<" — "/utf8, (bounded(Value))/binary>>
        end,
    Status =
        case maps:get(<<"status">>, Result, null) of
            Code when is_integer(Code) -> <<" (HTTP ", (integer_to_binary(Code))/binary, ")">>;
            _ -> <<>>
        end,
    Line = <<"Navigated to ", (display_url(Url))/binary, Title/binary, Status/binary>>,
    {ok, [#{type => text, text => Line}]};
render(browser, <<"new_tab">>, _, #{<<"tab_id">> := Id}) when is_binary(Id) ->
    {opened, Id};
render(browser, Name, _, _) when
    Name =:= <<"new_tab">>;
    Name =:= <<"switch_tab">>;
    Name =:= <<"list_tabs">>;
    Name =:= <<"close_tab">>
->
    {ok, []};
render(_, Name, Input, Value) ->
    render_value(result_kind(Name), Input, Value).

-doc "Keep text-producing members distinct from actions that use a confirmation line.".
-spec result_kind(<<_:24, _:_*8>>) -> text | typed_result | <<_:48, _:_*8>>.
result_kind(<<"read_page">>) -> text;
result_kind(<<"find">>) -> text;
result_kind(<<"get_page_text">>) -> text;
result_kind(<<"read_console">>) -> text;
result_kind(<<"read_network">>) -> text;
result_kind(<<"javascript_exec">>) -> text;
result_kind(<<"screenshot">>) -> typed_result;
result_kind(<<"zoom">>) -> typed_result;
result_kind(<<"navigate">>) -> typed_result;
result_kind(<<"cursor_position">>) -> typed_result;
result_kind(<<"left_click">>) -> <<"Clicked.">>;
result_kind(<<"right_click">>) -> <<"Right-clicked.">>;
result_kind(<<"middle_click">>) -> <<"Middle-clicked.">>;
result_kind(<<"double_click">>) -> <<"Double-clicked.">>;
result_kind(<<"triple_click">>) -> <<"Triple-clicked.">>;
result_kind(<<"hover">>) -> <<"Hovered.">>;
result_kind(<<"left_click_drag">>) -> <<"Dragged.">>;
result_kind(<<"left_mouse_down">>) -> <<"Mouse button pressed.">>;
result_kind(<<"left_mouse_up">>) -> <<"Mouse button released.">>;
result_kind(<<"mouse_move">>) -> <<"Moved the mouse.">>;
result_kind(<<"type">>) -> <<"Typed.">>;
result_kind(<<"key">>) -> <<"Pressed {text}.">>;
result_kind(<<"hold_key">>) -> <<"Held {text} for {duration}s.">>;
result_kind(<<"scroll">>) -> <<"Scrolled {scroll_direction}.">>;
result_kind(<<"scroll_to">>) -> <<"Scrolled to {ref}.">>;
result_kind(<<"form_input">>) -> <<"Set the value of {ref}.">>;
result_kind(<<"wait">>) -> <<"Waited {duration}s.">>;
result_kind(<<"file_upload">>) -> <<"Uploaded.">>.

-doc "Render one text result or an action acknowledgment with an optional driver line.".
-spec render_value(text | typed_result | binary(), json_object(), driver_result()) ->
    {ok, [content()]} | {error, binary()}.
render_value(text, _, <<>>) ->
    {ok, [text(<<"(empty)">>)]};
render_value(text, _, Value) when is_binary(Value) ->
    case unicode:characters_to_binary(Value) of
        Value -> {ok, [#{type => text, text => Value}]};
        _ -> {error, <<"Invalid UTF-8 driver text">>}
    end;
render_value(Label, Input, Value) when is_binary(Label), (Value =:= null orelse is_binary(Value)) ->
    Confirmed = confirmation_text(Label, Input),
    Extra =
        case Value of
            Binary when is_binary(Binary), Binary =/= <<>> -> [text(Binary)];
            _ -> []
        end,
    {ok, [text(Confirmed) | Extra]};
render_value(_, _, _) ->
    {error, <<"Invalid toolset result">>}.

-doc "Substitute a fixed acknowledgment template once, so application input is never read as a placeholder.".
-spec confirmation_text(binary(), json_object()) -> binary().
confirmation_text(Label, Input) ->
    case
        re:run(Label, <<"\\{(text|duration|scroll_direction|ref)\\}">>, [{capture, [0, 1], index}])
    of
        {match, [{Offset, Size}, {KeyOffset, KeySize}]} ->
            Tail = Offset + Size,
            Key = binary:part(Label, KeyOffset, KeySize),
            Field = confirmation_field(Key, Input),
            Rest = binary:part(Label, Tail, byte_size(Label) - Tail),
            <<
                (binary:part(Label, 0, Offset))/binary,
                Field/binary,
                (confirmation_text(Rest, Input))/binary
            >>;
        nomatch ->
            Label
    end.

-doc "Read reference placeholders from the nested browser target and other values from the top level.".
-spec confirmation_field(<<_:24, _:_*8>>, json_object()) -> binary().
confirmation_field(<<"ref">>, #{<<"target">> := #{<<"ref">> := Ref}}) -> field_text(Ref);
confirmation_field(<<"ref">>, _) -> <<>>;
confirmation_field(Key, Input) -> field_text(maps:get(Key, Input, null)).

-doc "Format the scalar input fields used in fixed action confirmations.".
-spec field_text(json:decode_value()) -> binary().
field_text(Value) when is_binary(Value) -> bounded(Value);
field_text(Value) when is_float(Value), trunc(Value) == Value -> integer_to_binary(trunc(Value));
field_text(Value) when is_number(Value) -> iolist_to_binary(json:encode(Value));
field_text(_) -> <<>>.

-doc "Render driver output and update browser observations after successful or refused calls.".
-spec finish(
    family(), rendered(), driver(), #{
        context := anthropic_tool:context(),
        options := options(),
        browser := browser_view(),
        member := binary()
    }
) -> callback_outcome().
finish(computer, Result, _, _) ->
    #{outcome => result_blocks(Result, [])};
finish(browser, Result, #{state := State}, #{
    context := Context, options := Options, browser := Before, member := Member
}) ->
    try State(Context) of
        {ok, #{tabs := Tabs} = Report} when is_list(Tabs) ->
            Policy = maps:get(file_policy, Options, #{}),
            Changes = maps:get(state_changes, Report, []),
            case
                is_list(Changes) andalso lists:all(fun is_map/1, Tabs) andalso
                    lists:all(fun is_map/1, Changes)
            of
                true ->
                    response_state(Result, Member, Report, #{before => Before, policy => Policy});
                false ->
                    #{outcome => invalid_browser_state()}
            end;
        {error, _} ->
            #{outcome => {error, {toolset_usage, browser_state_failed}}};
        _ ->
            #{outcome => invalid_browser_state()}
    catch
        _:_ -> #{outcome => {error, {toolset_usage, browser_state_failed}}}
    end.

-doc "Validate a complete tab inventory and separate private driver notices from wire changes.".
-spec response_state(rendered(), binary(), browser_state(), #{
    before := browser_view(), policy := file_policy()
}) ->
    callback_outcome().
response_state(Result, Member, #{tabs := Tabs} = Report, #{before := Before, policy := Policy}) ->
    CleanTabs = [sanitize_fields(Tab, [<<"url">>, <<"title">>]) || Tab <- Tabs],
    case valid_tabs(CleanTabs) of
        true ->
            Changes = maps:get(state_changes, Report, []),
            Current = lists:foldl(fun report_change/2, Before#{tabs := CleanTabs}, Changes),
            Merged = coalesce(maps:get(pending, Current), CleanTabs),
            render_report(Result, Member, Current#{pending := Merged}, Policy);
        false ->
            #{outcome => invalid_browser_state()}
    end.

-doc "Remember a driver notice separately from the state changes accepted by the API.".
-spec report_change(json_object(), browser_view()) -> browser_view().
report_change(#{<<"type">> := <<"navigation_refused">>}, View) ->
    View#{navigation_refused := true};
report_change(#{<<"type">> := <<"dialog_dismissed">>} = Dialog, #{dialogs := Dialogs} = View) ->
    View#{dialogs := [Dialog | Dialogs]};
report_change(Change, #{pending := Changes} = View) ->
    View#{pending := [Change | Changes]}.

-doc "Retain the first opening of a live tab and the last state of each download in their original order.".
-spec coalesce([json_object()], [json_object()]) -> [json_object()].
coalesce(Newest, Tabs) ->
    Live = maps:from_keys([Id || #{<<"tab_id">> := Id} <- Tabs], true),
    Indexed = lists:zip(lists:seq(1, length(Newest)), lists:reverse(Newest)),
    Latest = lists:foldl(
        fun
            ({Position, #{<<"download_id">> := Id}}, Acc) -> Acc#{Id => Position};
            (_, Acc) -> Acc
        end,
        #{},
        Indexed
    ),
    {_, Reverse} = lists:foldl(
        fun coalesce_change/2, {#{live => Live, seen => #{}, latest => Latest}, []}, Indexed
    ),
    lists:reverse(Reverse).

-doc "Drop stale tab and download entries without reordering unrelated changes.".
-spec coalesce_change(
    {pos_integer(), json_object()},
    {
        #{
            live := #{binary() => true},
            seen := #{binary() => true},
            latest := #{binary() => pos_integer()}
        },
        [json_object()]
    }
) ->
    {
        #{
            live := #{binary() => true},
            seen := #{binary() => true},
            latest := #{binary() => pos_integer()}
        },
        [json_object()]
    }.
coalesce_change(
    {_, #{<<"type">> := <<"tab_opened">>, <<"tab_id">> := Id} = Change},
    {#{live := Live, seen := Seen} = Current, Kept} = State
) ->
    case maps:is_key(Id, Live) andalso not maps:is_key(Id, Seen) of
        true -> {Current#{seen := Seen#{Id => true}}, [Change | Kept]};
        false -> State
    end;
coalesce_change(
    {Position, #{<<"download_id">> := Id} = Change}, {#{latest := Latest} = Current, Kept} = State
) ->
    case maps:get(Id, Latest) of
        Position -> {Current, [Change | Kept]};
        _ -> State
    end;
coalesce_change({_, Change}, {Current, Kept}) ->
    {Current, [Change | Kept]}.

-doc "Publish state-only results without text and carry unreported notices and changes to the next eligible result.".
-spec render_report(rendered(), binary(), browser_view(), file_policy()) -> callback_outcome().
render_report(Result, Member, #{tabs := Tabs, pending := Pending} = View, Policy) ->
    {Value, Changes, Held} = opened_tab(Result, Tabs, Pending),
    Wire = [sanitize_change(Change, Policy) || Change <- Changes],
    Block =
        case Wire of
            [] -> #{type => browser_state, tabs => Tabs};
            _ -> #{type => browser_state, tabs => Tabs, state_changes => Wire}
        end,
    case
        anthropic_serialization:serialize(
            <<"BetaBrowserStateBlockParam">>, Block#{type := <<"browser_state">>}, #{
                location => body
            }
        )
    of
        {ok, _} ->
            Next =
                case Value of
                    {ok, _} -> View#{pending := lists:reverse(Held)};
                    {error, _} -> View#{pending := lists:reverse(Pending)}
                end,
            render_notices(Value, Member, Next, Block);
        {error, _} ->
            #{outcome => invalid_browser_state()}
    end.

-doc "Expose validated state to local callers and retain changes withheld from an error result on the wire.".
-spec render_notices(
    {ok, [content()]} | {error, driver_error()},
    binary(),
    browser_view(),
    #{type := browser_state, tabs := [json_object()], state_changes => [json_object()]}
) -> callback_outcome().
render_notices({ok, _} = Value, Member, View, Block) when
    Member =:= <<"new_tab">>;
    Member =:= <<"list_tabs">>;
    Member =:= <<"switch_tab">>;
    Member =:= <<"close_tab">>
->
    #{outcome => result_blocks(Value, [Block]), browser => View};
render_notices(Value, _, View, Block) ->
    Notices = notices(View),
    Next = View#{navigation_refused := false, dialogs := []},
    #{outcome => result_blocks(Value, Notices ++ [Block]), browser => Next}.

-doc "Render one navigation refusal followed by bounded driver dialog descriptions.".
-spec notices(browser_view()) -> [content()].
notices(#{navigation_refused := Refused, dialogs := Reverse}) ->
    Navigation =
        case Refused of
            true -> [text(<<"A navigation was refused.">>)];
            false -> []
        end,
    Dialogs = lists:reverse(Reverse),
    Lines = [dialog_line(Dialog) || Dialog <- lists:sublist(Dialogs, 3)],
    Remaining = length(Dialogs) - length(Lines),
    case Remaining of
        0 ->
            Navigation ++ Lines;
        _ ->
            Navigation ++ Lines ++
                [text(<<(integer_to_binary(Remaining))/binary, " more dialogs were dismissed.">>)]
    end.

-doc "Describe a dialog as one bounded line, escaping its message as quoted JSON text.".
-spec dialog_line(json_object()) -> content().
dialog_line(Dialog) ->
    Kind = truncate(bounded(maps:get(<<"kind">>, Dialog, <<"dialog">>)), 20),
    Message = bounded(maps:get(<<"message">>, Dialog, <<>>)),
    Quoted =
        case Message of
            <<>> ->
                <<>>;
            _ ->
                Short = truncate(Message, 200),
                Value =
                    case Short =:= Message of
                        true -> Short;
                        false -> <<Short/binary, "…"/utf8>>
                    end,
                <<" ", (iolist_to_binary(json:encode(Value)))/binary>>
        end,
    Article =
        case string:lowercase(Kind) of
            <<First, _/binary>> when
                First =:= $a; First =:= $e; First =:= $i; First =:= $o; First =:= $u
            ->
                <<"An ">>;
            _ ->
                <<"A ">>
        end,
    Noun =
        case Kind of
            <<>> -> <<"dialog">>;
            <<"dialog">> -> Kind;
            _ -> <<Kind/binary, " dialog">>
        end,
    text(<<Article/binary, Noun/binary, Quoted/binary, " was dismissed.">>).

-doc "Retain a prefix by Unicode code point rather than bytes.".
-spec truncate(binary(), 20 | 200 | 4096) -> binary().
truncate(Value, Limit) ->
    unicode:characters_to_binary(lists:sublist(unicode:characters_to_list(Value), Limit)).

-doc "Confirm the new tab is exclusively active and defer changes for any other opened tab.".
-spec opened_tab(rendered(), [json_object()], [json_object()]) ->
    {{ok, [content()]} | {error, binary()}, [json_object()], [json_object()]}.
opened_tab({opened, Id}, Tabs, Changes) ->
    Active = [TabId || #{<<"tab_id">> := TabId, <<"active">> := true} <- Tabs],
    case Active of
        [Id] ->
            {Kept, Held} = lists:partition(
                fun
                    (#{<<"type">> := <<"tab_opened">>, <<"tab_id">> := Other}) -> Other =:= Id;
                    (_) -> true
                end,
                Changes
            ),
            Open = #{<<"type">> => <<"tab_opened">>, <<"tab_id">> => Id},
            Wire =
                case lists:member(Open, Kept) of
                    true -> Kept;
                    false -> Kept ++ [Open]
                end,
            {{ok, []}, Wire, Held};
        _ ->
            {
                {error,
                    <<"new_tab opened a tab, but the browser does not report it as the only active tab. Call list_tabs to see the tabs.">>},
                Changes,
                []
            }
    end;
opened_tab(Result, _, Changes) ->
    {Result, Changes, []}.

-doc "Report a driver observation that cannot be projected into the browser state schema.".
-spec invalid_browser_state() -> {error, {toolset_usage, invalid_browser_state}}.
invalid_browser_state() ->
    {error, {toolset_usage, invalid_browser_state}}.

-doc "Require unique tab identifiers and exactly one active tab when the inventory is nonempty.".
-spec valid_tabs([json_object()]) -> boolean().
valid_tabs([]) ->
    true;
valid_tabs(Tabs) ->
    Ids = [Id || #{<<"tab_id">> := Id} <- Tabs],
    Active = [Tab || #{<<"active">> := true} = Tab <- Tabs],
    length(Ids) =:= length(Tabs) andalso length(Ids) =:= length(lists:usort(Ids)) andalso
        length(Active) =:= 1.

-doc "Bound browser display text and disclose a download path only after policy approval.".
-spec sanitize_change(json_object(), file_policy()) -> json_object().
sanitize_change(Change, Policy) ->
    Clean = sanitize_fields(maps:remove(<<"path">>, Change), [<<"url">>, <<"error">>]),
    case {Change, Policy} of
        {#{<<"type">> := <<"download_completed">>, <<"path">> := Path}, #{visible := Visible}} when
            is_binary(Path)
        ->
            case visible_path(Visible, Path) andalso Path =:= bounded(Path) of
                true -> Clean#{<<"path">> => Path};
                false -> Clean
            end;
        _ ->
            Clean
    end.

-doc "Keep the path hidden if the application policy raises or returns an invalid answer.".
-spec visible_path(fun((binary()) -> boolean()), binary()) -> boolean().
visible_path(Visible, Path) ->
    try
        Visible(Path) =:= true
    catch
        _:_ -> false
    end.

-doc "Filter display fields without changing other state attributes.".
-spec sanitize_fields(json_object(), [binary()]) -> json_object().
sanitize_fields(Value, Names) ->
    maps:map(
        fun(Name, Field) ->
            case {is_binary(Field) andalso lists:member(Name, Names), Name} of
                {true, <<"url">>} -> display_url(Field);
                {true, _} -> bounded(Field);
                {false, _} -> Field
            end
        end,
        Value
    ).

-doc "Keep the state observation ordered after the driver result or error blocks.".
-spec result_blocks({ok, [content()]} | {error, driver_error()}, [content()]) -> outcome().
result_blocks({ok, Blocks}, State) ->
    {ok, Blocks ++ State};
result_blocks({error, Blocks}, State) when is_list(Blocks) ->
    {error, {tool_error, Blocks ++ State}};
result_blocks({error, Text}, State) ->
    {error, {tool_error, [text(Text) | State]}}.

-doc "Normalize local driver text to bounded valid UTF-8.".
-spec text(binary()) -> anthropic_mcp:projected_content().
text(Value) -> #{type => text, text => bounded(Value)}.

-doc "Bound diagnostics by Unicode code points and fold control characters to spaces.".
-spec bounded(binary()) -> binary().
bounded(Value) ->
    truncate(one_line(Value), 4096).

-doc "Mark a shortened URL so a visible partial address does not look like the original.".
-spec display_url(binary()) -> binary().
display_url(Url) ->
    Line = one_line(Url),
    Chars = unicode:characters_to_list(Line),
    case length(Chars) > 4096 of
        true -> unicode:characters_to_binary([16#2026 | lists:sublist(Chars, 4095)]);
        false -> Line
    end.

-doc "Fold controls and directional markers, and identify malformed driver text.".
-spec one_line(binary()) -> binary().
one_line(Value) when is_binary(Value) ->
    case unicode:characters_to_binary(Value) of
        Value ->
            Unsafe =
                <<"[\\x{0}-\\x{1f}\\x{7f}-\\x{9f}\\x{61c}\\x{200e}\\x{200f}\\x{2028}-\\x{202e}\\x{2066}-\\x{2069}]+">>,
            Folded = re:replace(Value, Unsafe, <<" ">>, [unicode, global, {return, binary}]),
            string:trim(Folded);
        _ ->
            <<"Invalid UTF-8 driver text">>
    end;
one_line(_) ->
    <<"Invalid driver text">>.
