%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_session_view).

-moduledoc "Side-effect-free view of the calls a managed session is still accepting.".

-export([
    new/0,
    rebuild/2,
    apply_event/2,
    ready/1,
    handled/2,
    ended/1,
    idle_since/1,
    record_activity/1,
    accepted/2,
    accepts_stopped_result/2,
    result_event/2
]).
-export_type([view/0, call_event/0, choice/0, event_params/0]).

-type event() :: anthropic_stream:event().
-type call_event() :: #{
    id := binary(),
    name := binary(),
    input := #{binary() => json:decode_value()},
    kind := builtin | custom,
    thread := binary() | undefined,
    evaluated := binary() | undefined,
    event := event()
}.
-type decision() :: allow | deny | undefined.
-type tracked() :: #{
    call => call_event(), confirmation := decision(), waiting := boolean(), stopped := boolean()
}.
-type choice() :: #{call := call_event(), confirmation := decision()}.
-type event_params() :: #{
    type := binary(),
    tool_use_id => binary(),
    custom_tool_use_id => binary(),
    is_error := boolean(),
    content := [#{atom() | binary() => json:encode_value()}]
}.
-type view() :: #{
    calls := #{binary() => tracked()},
    order := [binary()],
    seen := #{binary() => integer()},
    handled := #{binary() => true},
    terminated := #{binary() => true},
    idle_since := integer() | undefined,
    ended := boolean()
}.

-doc "Create an empty session event view without allocating external resources.".
-spec new() ->
    #{
        calls := #{},
        order := [],
        seen := #{},
        handled := #{},
        terminated := #{},
        idle_since := undefined,
        ended := false
    }.
new() ->
    #{
        calls => #{},
        order => [],
        seen => #{},
        handled => #{},
        terminated => #{},
        idle_since => undefined,
        ended => false
    }.

-doc "Apply only new complete events. Fragments and replayed event IDs cannot re-run a tool.".
-spec apply_event(event(), view()) -> view().
apply_event(Event, View) ->
    apply_event_at(Event, View, erlang:monotonic_time(millisecond)).

-doc "Rebuild from authoritative history, preserving prior observation times and locally handled call IDs.".
-spec rebuild([event()], view()) -> view().
rebuild(Events, #{seen := Before, handled := Handled}) ->
    lists:foldl(
        fun(Event, Current) ->
            Timestamp = maps:get(
                maps:get(<<"id">>, Event, undefined), Before, erlang:monotonic_time(millisecond)
            ),
            apply_event_at(Event, Current, Timestamp)
        end,
        (new())#{handled := Handled},
        Events
    ).

-doc "Apply each complete event at most once per view, using its original observation time during replay.".
-spec apply_event_at(event(), view(), integer()) -> view().
apply_event_at(#{<<"type">> := Type}, View, _) when
    Type =:= <<"event_start">>; Type =:= <<"event_delta">>
->
    View;
apply_event_at(#{<<"id">> := Id}, #{seen := Seen} = View, _) when is_map_key(Id, Seen) ->
    View;
apply_event_at(#{<<"id">> := Id} = Event, #{seen := Seen} = View, Timestamp) when is_binary(Id) ->
    event(Event, View#{seen := Seen#{Id => Timestamp}});
apply_event_at(_, View, _) ->
    View.

-doc "Return eligible allowed and denied calls in server event order.".
-spec ready(view()) -> [choice()].
ready(#{calls := Calls, order := Order, handled := Handled, terminated := Dead, ended := false}) ->
    lists:filtermap(
        fun(Id) ->
            case {maps:is_key(Id, Handled), maps:get(Id, Calls, undefined)} of
                {false, #{call := #{thread := Thread} = Call} = Tracked} when
                    not is_map_key(Thread, Dead)
                ->
                    eligible(Call, Tracked);
                _ ->
                    false
            end
        end,
        Order
    );
ready(_) ->
    [].

-doc "Record an observed call that has already been yielded or scheduled.".
-spec handled(binary(), view()) -> view().
handled(Id, #{handled := Handled} = View) ->
    View#{handled := Handled#{Id => true}}.

-doc "Check whether the session has reached a terminal status.".
-spec ended(view()) -> boolean().
ended(#{ended := Ended}) -> Ended.

-doc "Return the first time of the latest idle period, omitting requires_action.".
-spec idle_since(view()) -> integer() | undefined.
idle_since(#{idle_since := Since}) -> Since.

-doc "Invalidate a historical idle observation when newer status reports active work.".
-spec record_activity(view()) -> view().
record_activity(View) ->
    View#{idle_since := undefined}.

-doc "Confirm that a result can still be accepted for the original call.".
-spec accepted(binary(), view()) -> boolean().
accepted(Id, #{calls := Calls, ended := false, terminated := Dead}) ->
    case maps:get(Id, Calls, undefined) of
        #{waiting := true, stopped := false, call := #{thread := Thread}} ->
            not maps:is_key(Thread, Dead);
        _ ->
            false
    end;
accepted(_, _) ->
    false.

-doc "Allow reporting a stopped tool to an idle subagent that has not terminated or resolved the call.".
-spec accepts_stopped_result(binary(), view()) -> boolean().
accepts_stopped_result(Id, #{calls := Calls, ended := false, terminated := Dead}) ->
    case maps:get(Id, Calls, undefined) of
        #{stopped := true, call := #{thread := Thread}} when is_binary(Thread) ->
            not maps:is_key(Thread, Dead);
        _ ->
            false
    end;
accepts_stopped_result(_, _) ->
    false.

-doc "Apply the first permission confirmation and preserve event order and call identity.".
-spec event(event(), view()) -> view().
event(
    #{<<"type">> := Type, <<"id">> := Id, <<"name">> := Name, <<"input">> := Input} = Event, View
) when
    (Type =:= <<"agent.tool_use">> orelse Type =:= <<"agent.custom_tool_use">>),
    is_binary(Id),
    is_binary(Name),
    is_map(Input)
->
    Thread = optional_binary(maps:get(<<"session_thread_id">>, Event, null)),
    Permission = optional_binary(maps:get(<<"evaluated_permission">>, Event, null)),
    Kind =
        case Type of
            <<"agent.tool_use">> -> builtin;
            _ -> custom
        end,
    Call = #{
        id => Id,
        name => Name,
        input => Input,
        kind => Kind,
        thread => Thread,
        evaluated => Permission,
        event => Event
    },
    #{order := Order, calls := Calls} = View,
    Old = maps:get(Id, Calls, tracked()),
    Waiting = maps:get(waiting, Old) orelse Thread =/= undefined orelse Permission =/= undefined,
    View#{order := Order ++ [Id], calls := Calls#{Id => Old#{call => Call, waiting := Waiting}}};
event(
    #{
        <<"type">> := <<"user.tool_confirmation">>,
        <<"tool_use_id">> := Id,
        <<"result">> := Decision
    },
    View
) when
    is_binary(Id)
->
    update_call(
        Id,
        fun
            (#{confirmation := undefined} = Call) ->
                Call#{
                    confirmation :=
                        case Decision of
                            <<"allow">> -> allow;
                            _ -> deny
                        end
                };
            (Call) ->
                Call
        end,
        View
    );
event(#{<<"type">> := Type, <<"tool_use_id">> := Id}, View) when
    Type =:= <<"agent.tool_result">>; Type =:= <<"user.tool_result">>
->
    resolved(Id, View);
event(#{<<"type">> := <<"user.custom_tool_result">>, <<"custom_tool_use_id">> := Id}, View) ->
    resolved(Id, View);
event(#{<<"type">> := Type}, View) when
    Type =:= <<"session.status_terminated">>;
    Type =:= <<"session.deleted">>;
    Type =:= <<"session.archived">>
->
    View#{ended := true};
event(
    #{
        <<"type">> := <<"session.status_idle">>,
        <<"stop_reason">> := #{
            <<"type">> := <<"requires_action">>,
            <<"event_ids">> := Ids
        }
    },
    View
) when is_list(Ids) ->
    listed(Ids, View#{idle_since := undefined});
event(
    #{<<"id">> := Id, <<"type">> := <<"session.status_idle">>, <<"stop_reason">> := Reason},
    #{calls := Calls, seen := Seen} = View
) ->
    Waiting =
        case Reason of
            #{<<"type">> := <<"retries_exhausted">>} -> Calls;
            _ -> maps:map(fun(_, Call) -> Call#{waiting := false} end, Calls)
        end,
    View#{idle_since := maps:get(Id, Seen), calls := Waiting};
event(#{<<"type">> := Type, <<"session_thread_id">> := Thread} = Event, View) when
    Type =:= <<"session.thread_status_idle">>;
    Type =:= <<"session.thread_status_terminated">>;
    Type =:= <<"session.thread_status_running">>;
    Type =:= <<"session.thread_status_rescheduled">>
->
    thread_event(Type, Thread, Event, View);
event(#{<<"type">> := <<"session.status_", _/binary>>}, View) ->
    View#{idle_since := undefined};
event(_, View) ->
    View.

-doc "Mark calls listed by a later idle as current and eligible for dispatch.".
-spec listed([json:decode_value()], view()) -> view().
listed(Ids, View) ->
    lists:foldl(
        fun
            (Id, Acc) when is_binary(Id) ->
                update_call(Id, fun(Call) -> Call#{waiting := true, stopped := false} end, Acc);
            (_, Acc) ->
                Acc
        end,
        View,
        Ids
    ).

-doc "Update one call while allowing its confirmation or idle listing to arrive first.".
-spec update_call(binary(), fun((tracked()) -> tracked()), view()) -> view().
update_call(Id, Update, #{calls := Calls, seen := Seen} = View) ->
    case {maps:find(Id, Calls), maps:is_key(Id, Seen)} of
        {{ok, Old}, _} -> View#{calls := Calls#{Id := Update(Old)}};
        {error, false} -> View#{calls := Calls#{Id => Update(tracked())}};
        _ -> View
    end.

-doc "Return the initial state for an event ID before the call itself arrives.".
-spec tracked() -> #{confirmation := undefined, waiting := false, stopped := false}.
tracked() ->
    #{confirmation => undefined, waiting => false, stopped => false}.

-doc "Retain a denied call for a single observation and remove other calls with published results.".
-spec resolved(json:decode_value(), view()) -> view().
resolved(Id, #{calls := Calls, order := Order} = View) ->
    case maps:get(Id, Calls, undefined) of
        #{confirmation := deny} -> View;
        #{call := #{evaluated := <<"deny">>}} -> View;
        _ -> View#{calls := maps:remove(Id, Calls), order := lists:delete(Id, Order)}
    end.

-doc "Revoke calls after thread idle or termination, except when retries were exhausted.".
-spec thread_event(binary(), json:decode_value(), event(), view()) -> view().
thread_event(Type, Thread, Event, #{calls := Calls, terminated := Dead} = View) ->
    Stopped =
        case {Type, Event} of
            {<<"session.thread_status_idle">>, #{
                <<"stop_reason">> := #{<<"type">> := <<"retries_exhausted">>}
            }} ->
                false;
            _ ->
                Type =:= <<"session.thread_status_idle">> orelse
                    Type =:= <<"session.thread_status_terminated">>
        end,
    Updated =
        case Stopped of
            true ->
                maps:map(
                    fun
                        (_, #{call := #{thread := Ref}} = Call) when Ref =:= Thread ->
                            Call#{stopped := true};
                        (_, Call) ->
                            Call
                    end,
                    Calls
                );
            false ->
                Calls
        end,
    Terminated =
        case Type of
            <<"session.thread_status_terminated">> -> Dead#{Thread => true};
            _ -> maps:remove(Thread, Dead)
        end,
    Next = View#{calls := Updated, terminated := Terminated},
    case Event of
        #{<<"stop_reason">> := #{<<"type">> := <<"requires_action">>, <<"event_ids">> := Ids}} when
            is_list(Ids)
        ->
            listed(Ids, Next);
        _ ->
            Next
    end.

-doc "Distinguish server denial, first confirmation and the wait for permission.".
-spec eligible(call_event(), tracked()) -> {true, choice()} | false.
eligible(#{evaluated := <<"deny">>} = Call, _) ->
    {true, #{call => Call, confirmation => deny}};
eligible(Call, #{confirmation := deny}) ->
    {true, #{call => Call, confirmation => deny}};
eligible(#{evaluated := Evaluated} = Call, #{
    waiting := true, stopped := false, confirmation := Decision
}) when
    Decision =:= allow; Evaluated =:= <<"allow">>; Evaluated =:= undefined
->
    {true, #{call => Call, confirmation => Decision}};
eligible(_, _) ->
    false.

-doc "Normalize absent or malformed optional event strings without changing the original event.".
-spec optional_binary(term()) -> binary() | undefined.
optional_binary(Value) when is_binary(Value) -> Value;
optional_binary(_) -> undefined.

-doc "Create the Sessions result event matching the original built-in or custom tool-use ID.".
-spec result_event(call_event(), anthropic_tool:block()) -> event_params().
result_event(#{kind := Kind, id := Id}, #{content := Content} = Block) ->
    Result = #{is_error => maps:get(is_error, Block, false), content => session_content(Content)},
    case Kind of
        builtin -> Result#{type => <<"user.tool_result">>, tool_use_id => Id};
        custom -> Result#{type => <<"user.custom_tool_result">>, custom_tool_use_id => Id}
    end.

-doc "Convert supported content to Sessions blocks and represent empty output as text.".
-spec session_content(binary() | [anthropic_beta_toolset:content()]) ->
    [#{atom() | binary() => json:encode_value()}].
session_content(<<>>) ->
    [#{type => <<"text">>, text => <<"(no output)">>}];
session_content(Text) when is_binary(Text) -> [#{type => <<"text">>, text => Text}];
session_content(Blocks) ->
    lists:map(
        fun
            (#{type := text, text := <<>>}) ->
                #{type => <<"text">>, text => <<"(no output)">>};
            (#{type := text, text := Text}) ->
                #{type => <<"text">>, text => Text};
            (#{type := browser_state} = Block) ->
                Block#{type := <<"browser_state">>};
            (#{type := Kind, source := #{type := SourceType} = Source}) ->
                #{
                    type => atom_to_binary(Kind),
                    source => Source#{type := atom_to_binary(SourceType)}
                }
        end,
        Blocks
    ).
