%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_session_memory).

-moduledoc "Materialize attached managed Session memories in application-owned workspace roots.".

-behaviour(gen_server).

-export([mount/4, roots/1, reconcile/3, close/2]).
-export([write/4, restore_missing/2]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2, terminate/2, format_status/1]).
-export_type([mount/0, root_info/0, options/0, mount_error/0]).

-define(MARKER, <<".anthropic-memory-store">>).
-define(DELETE_WINDOW, 30000).
-define(SYNC_BUDGET_MS, 30000).

-opaque mount() :: #{pid := pid(), cleanup := atomics:atomics_ref()}.
-type snapshot() :: #{binary() => json:decode_value()}.
-type options() :: #{
    max_file_bytes => 1..4294967295,
    timeout => anthropic_http:timeouts(),
    sync_deletions => delete_mode()
}.
-type store_plan() :: #{id := binary(), path := binary(), read_only := boolean()}.
-type root_info() :: #{path := binary(), read_only := boolean()}.
-type digest() :: binary().
-type memory_ref() :: #{id := binary(), sha := digest()}.
-type memory() :: #{id := binary(), sha := digest(), content => binary()}.
-type catalog() :: #{binary() => memory()}.
-type baseline() :: #{binary() => digest()}.
-type missing() :: #{sha := digest(), since := integer()}.
-type record_state() :: #{
    baseline := baseline(),
    ids := #{binary() => binary()},
    missing := #{binary() => missing()},
    restore := #{binary() => true}
}.
-type prepared() :: #{
    plan := store_plan(), store := anthropic_file_store:store(), tracked := record_state()
}.
-type state() :: #{
    owner := reference(),
    cleanup := atomics:atomics_ref(),
    mounted := [prepared()],
    active := undefined | #{pid := pid(), monitor := reference()},
    sent := #{{binary(), binary()} => [digest(), ...]},
    options := options()
}.
-type reason() ::
    invalid_session
    | unsafe_mount
    | overlapping_mounts
    | existing_mount
    | invalid_memory
    | closed
    | cleanup_timeout
    | cleanup_unconfirmed.
-type mount_error() ::
    reason()
    | {mount_failed, #{reason := term(), cleanup := ok | {error, term()}}}.
-type register() :: fun((mount()) -> ok).
-type request() ::
    {reserve, store_plan()}
    | {recover, binary()}
    | {record, binary(), record_state()}
    | {sent, binary(), binary(), digest()}
    | {pending, binary(), binary()}
    | {unconfirmed_paths, binary()}
    | {settle, binary(), catalog()}
    | {clear, binary(), binary()}
    | acquire
    | release
    | roots
    | close.
-type reply() ::
    {store, anthropic_file_store:store()}
    | {roots, [root_info()]}
    | {mounted, [prepared()], options()}
    | {settled, baseline()}
    | boolean()
    | [binary()]
    | ok
    | {error, term()}.
-type sync_mode() :: regular | final | flush.
-type delete_mode() :: enabled | log_only | disabled.
-type sync_context() :: #{
    client := anthropic_client:client(),
    store := anthropic_file_store:store(),
    mount := mount(),
    id := binary(),
    read_only := boolean(),
    mode := sync_mode(),
    request := anthropic_resource_request:batch_id_options(),
    fs := anthropic_tool:context(),
    deletions := delete_mode(),
    delete_slots => non_neg_integer()
}.
-type sync_request() :: #{
    client := anthropic_client:client(),
    mount := mount(),
    mode := sync_mode(),
    options := options(),
    deadline := integer()
}.
-type record_view() :: #{
    local := digest() | undefined,
    remote := memory() | undefined,
    baseline := digest() | undefined,
    missing := missing() | undefined,
    restore := boolean()
}.
-type update() ::
    {keep, digest() | memory_ref()} | {missing, missing()} | forget | deleted | logged | unchanged.
-type saved() :: {ok, {keep, memory_ref()}} | {error, term()}.
-type delete_error() :: changed_locally | untrusted_mount | {delete_attempt_failed, term()}.
-type write_request() :: #{path := binary(), bytes := binary(), replacing := binary() | undefined}.
-type managed_failure() ::
    invalid_path
    | read_only_workspace
    | untrusted_mount
    | changed_locally
    | memory_conflict
    | memory_not_confirmed
    | memory_saved_locally_unconfirmed
    | cancelled
    | timeout.

-doc "Mount the Session's attached stores, registering ownership before making any filesystem change.".
-spec mount(
    anthropic_client:client(), #{workdir := binary(), session := snapshot()}, options(), register()
) ->
    {ok, mount()} | {error, mount_error()}.
mount(Client, #{workdir := Workdir, session := Session}, Options, Register) ->
    case mount_plans(Workdir, Session) of
        {ok, Plans} ->
            begin_mount(Client, Plans, Options, Register);
        {error, _} = Error ->
            Error
    end.

-doc "List the roots allocated by the mount, with each root's service access mode.".
-spec roots(mount()) -> {ok, [root_info()]} | {error, term()}.
roots(Handle) ->
    case call(Handle, roots, 5000) of
        {roots, Roots} -> {ok, Roots};
        {error, _} = Error -> Error
    end.

-doc "Reconcile attached UTF-8 records by stable digests, keeping incomplete flushes from deleting remote data.".
-spec reconcile(anthropic_client:client(), mount(), sync_mode()) -> ok | {error, term()}.
reconcile(Client, Handle, Mode) ->
    Deadline = erlang:monotonic_time(millisecond) + ?SYNC_BUDGET_MS,
    Context = #{ref => make_ref(), deadline => Deadline},
    with_mount(Handle, Context, fun(Mounts, Options) ->
        reconcile_mounts(Mounts, #{
            client => Client,
            mount => Handle,
            mode => Mode,
            options => Options,
            deadline => Deadline
        })
    end).

-doc "Serialize network and filesystem mutations within one attachment and bound both admission and execution.".
-spec with_mount(
    mount(), anthropic_tool:context(), fun(([prepared()], options()) -> Result)
) -> Result | {error, term()}.
with_mount(Handle, #{ref := Ref, deadline := Deadline} = Context, Run) ->
    case
        anthropic_callback:run(Ref, Deadline, fun() ->
            case acquire_mount(Handle, Context) of
                {mounted, Mounts, Options} ->
                    try
                        Run(Mounts, Options)
                    after
                        _ = call(Handle, release, 5000)
                    end;
                {error, _} = Error ->
                    Error
            end
        end)
    of
        {ok, Result} -> Result;
        {error, _} = Error -> Error
    end.

-doc "Wait for any current mount transaction without extending the operation deadline.".
-spec acquire_mount(mount(), anthropic_tool:context()) ->
    {mounted, [prepared()], options()} | {error, term()}.
acquire_mount(Handle, #{ref := Ref, deadline := Deadline} = Context) ->
    case anthropic_callback:check(Ref, Deadline) of
        ok ->
            case call(Handle, acquire, 5000) of
                {mounted, _, _} = Mounted -> Mounted;
                {error, busy} -> receive
                    after 5 -> acquire_mount(Handle, Context)
                    end;
                {error, _} = Error -> Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc false.
-spec restore_missing(mount(), anthropic_tool:context()) -> ok.
restore_missing(Handle, #{deadline := Budget} = Invocation) ->
    Context = Invocation#{
        deadline := min(Budget, erlang:monotonic_time(millisecond) + ?SYNC_BUDGET_MS)
    },
    _ = with_mount(Handle, Context, fun(Mounts, _) ->
        lists:foreach(
            fun(Attachment) -> mark_for_restoration(Attachment, Handle, Context) end, Mounts
        )
    end),
    ok.

-doc "Treat an absent previously managed file as an interrupted move rather than an intentional deletion.".
-spec mark_for_restoration(prepared(), mount(), anthropic_tool:context()) -> ok.
mark_for_restoration(
    #{
        plan := #{id := Id},
        store := Store,
        tracked := #{baseline := Base, restore := Before} = Record
    },
    Mount,
    Context
) ->
    case
        {
            anthropic_file_store:paths(Store, #{under => <<"/">>, kind => regular}, Context),
            call(Mount, {unconfirmed_paths, Id}, 5000)
        }
    of
        {{ok, Local}, Pending} when is_list(Pending) ->
            Missing = lists:usort(maps:keys(Base) ++ Pending) -- Local,
            Updated = maps:merge(Before, maps:from_keys(Missing, true)),
            _ = call(Mount, {record, Id, Record#{restore := Updated}}, 5000),
            ok;
        _ ->
            ok
    end.

-doc false.
-spec write(anthropic_client:client(), mount(), write_request(), anthropic_tool:context()) ->
    ok | unmanaged | {error, managed_failure()}.
write(Client, Handle, #{path := Path} = Request, #{deadline := Budget} = Invocation) ->
    Deadline = min(Budget, erlang:monotonic_time(millisecond) + ?SYNC_BUDGET_MS),
    Context = Invocation#{deadline := Deadline},
    case
        with_mount(Handle, Context, fun(Mounts, Options) ->
            case attached(Path, Mounts) of
                unmanaged ->
                    unmanaged;
                {ok, _, #{plan := #{read_only := true}}} ->
                    {error, read_only_workspace};
                {ok, Relative, Attachment} ->
                    Scope = #{
                        client => Client,
                        mount => Handle,
                        mode => flush,
                        options => Options,
                        deadline => Deadline
                    },
                    write_attachment(Request#{path := Relative}, Attachment, Scope)
            end
        end)
    of
        {error, cleanup_timeout} -> {error, memory_not_confirmed};
        {error, closed} -> {error, memory_not_confirmed};
        {error, callback_failed} -> {error, memory_not_confirmed};
        Outcome -> Outcome
    end.

-doc "Select the owning mount by path components. A directory root is never a writable record.".
-spec attached(binary(), [prepared()]) -> unmanaged | {ok, binary(), prepared()}.
attached(_, []) ->
    unmanaged;
attached(Path, [#{plan := #{path := Root}} = Item | Rest]) ->
    Base = filename:split(Root),
    Parts = filename:split(Path),
    case lists:prefix(Base, Parts) of
        true ->
            {ok, iolist_to_binary(lists:join(<<"/">>, lists:nthtail(length(Base), Parts))), Item};
        false ->
            attached(Path, Rest)
    end.

-doc "Check the marker and the edit snapshot before contacting the managed Memory Store.".
-spec write_attachment(write_request(), prepared(), sync_request()) ->
    ok | {error, managed_failure()}.
write_attachment(#{path := Path}, _, _) when Path =:= <<>>; Path =:= ?MARKER ->
    {error, invalid_path};
write_attachment(
    #{path := Path, replacing := Replacing} = Request,
    #{plan := #{id := Id}, store := Store, tracked := Tracked},
    #{client := Client, mount := Mount, options := Options, deadline := Deadline}
) ->
    Fs = #{ref => make_ref(), deadline => Deadline},
    Marker = <<"version 1\n", Id/binary>>,
    case {binary:match(Path, <<"\\">>), anthropic_file_store:get(Store, ?MARKER)} of
        {nomatch, {ok, Marker}} ->
            Storage = #{
                client => Client,
                id => Id,
                store => Store,
                mount => Mount,
                read_only => false,
                mode => flush,
                deletions => disabled,
                request => maps:with([timeout], Options),
                fs => Fs
            },
            case same_local(Store, Path, Replacing, Fs) of
                true -> save_attachment(Request, Tracked, Storage);
                false -> {error, changed_locally}
            end;
        {nomatch, _} ->
            {error, untrusted_mount};
        _ ->
            {error, invalid_path}
    end.

-doc "Preserve the exact original edit bytes as the native local precondition.".
-spec same_local(
    anthropic_file_store:store(), binary(), binary() | undefined, anthropic_tool:context()
) ->
    boolean().
same_local(_, _, undefined, _) ->
    true;
same_local(Store, Path, Original, Fs) ->
    Sha = binary:encode_hex(crypto:hash(sha256, Original), lowercase),
    anthropic_file_store:hash_file(Store, Path, Fs) =:= {ok, Sha}.

-doc "Confirm the known remote baseline and retain unsettled writes across ambiguous failures.".
-spec save_attachment(write_request(), record_state(), sync_context()) ->
    ok | {error, managed_failure()}.
save_attachment(
    #{path := Path} = Input, Tracked, #{id := Id, mount := Mount} = Context
) ->
    case call(Mount, {pending, Id, Path}, 5000) of
        false ->
            save_known(Input, Tracked, known_record(Path, Tracked), Context);
        true ->
            case settled_catalog(Context, Tracked) of
                {ok, Catalog, Updated} ->
                    Remote = maps:get(Path, Catalog, undefined),
                    case
                        Remote =:= undefined orelse
                            maps:get(sha, Remote) =:=
                                maps:get(Path, maps:get(baseline, Updated), undefined)
                    of
                        true -> save_known(Input, Updated, Remote, Context);
                        false -> {error, memory_conflict}
                    end;
                {error, _} ->
                    {error, memory_not_confirmed}
            end;
        {error, _} ->
            {error, memory_not_confirmed}
    end.

-doc "Reuse the last verified service ID and digest for the ordinary optimistic write.".
-spec known_record(binary(), record_state()) -> memory_ref() | undefined.
known_record(Path, #{baseline := Base, ids := Ids}) ->
    case {maps:find(Path, Base), maps:find(Path, Ids)} of
        {{ok, Sha}, {ok, Id}} -> #{id => Id, sha => Sha};
        _ -> undefined
    end.

-doc "Retry a disappeared record as a create and reconcile ambiguous or conflicting writes before reporting them.".
-spec save_known(write_request(), record_state(), memory() | undefined, sync_context()) ->
    ok | {error, managed_failure()}.
save_known(#{path := Path, bytes := Bytes} = Input, Tracked, Remote, Context) ->
    Result =
        case send_record(Path, Bytes, Remote, Context) of
            {error, {http_error, #{status := 404}}} when Remote =/= undefined ->
                send_record(Path, Bytes, undefined, Context);
            Outcome ->
                Outcome
        end,
    case Result of
        {error, {http_error, #{status := 409}}} -> recover_write_conflict(Input, Tracked, Context);
        _ -> publish_attachment(Input, Tracked, Result, Context)
    end.

-doc "Compare the exact sent digest before reporting conflict and refresh local records if the service has other bytes.".
-spec recover_write_conflict(write_request(), record_state(), sync_context()) ->
    ok | {error, managed_failure()}.
recover_write_conflict(
    #{path := Path, bytes := Bytes} = Input,
    Tracked,
    #{id := Id, mount := Mount} = Context
) ->
    Sha = binary:encode_hex(crypto:hash(sha256, Bytes), lowercase),
    case settled_catalog(Context, Tracked) of
        {ok, #{Path := #{sha := Sha} = Matched}, Updated} ->
            publish_attachment(
                Input, Updated, {ok, {keep, maps:with([id, sha], Matched)}}, Context
            );
        {ok, _, Updated} ->
            {Reconciled, _} = reconcile_store(Context#{mode := regular}, Updated),
            _ = call(Mount, {record, Id, Reconciled}, 5000),
            {error, memory_conflict};
        {error, _} ->
            {error, memory_conflict}
    end.

-doc "Publish local bytes only after remote acceptance and distinguish a lost local publish from an uncertain upload.".
-spec publish_attachment(
    write_request(), record_state(), saved(), sync_context()
) ->
    ok | {error, managed_failure()}.
publish_attachment(
    #{path := Path, bytes := Bytes, replacing := Replacing},
    Tracked,
    {ok, {keep, Known}},
    #{fs := Fs, store := Store, id := Id, mount := Mount}
) ->
    case
        same_local(Store, Path, Replacing, Fs) andalso
            anthropic_file_store:put(Store, Path, Bytes, Fs) =:= ok
    of
        true ->
            Updated = record_change(Path, {keep, Known}, Tracked),
            case call(Mount, {record, Id, Updated}, 5000) of
                ok ->
                    _ = call(Mount, {clear, Id, Path}, 5000),
                    ok;
                {error, _} ->
                    {error, memory_saved_locally_unconfirmed}
            end;
        false ->
            {error, memory_saved_locally_unconfirmed}
    end;
publish_attachment(_, _, {error, _}, _) ->
    {error, memory_not_confirmed}.

-doc "Confirm removal of owned directories within the supplied cleanup budget.".
-spec close(mount(), non_neg_integer()) -> ok | {error, term()}.
close(#{cleanup := Cleanup} = Handle, Timeout) ->
    case call(Handle, close, Timeout) of
        {error, closed} ->
            case atomics:get(Cleanup, 1) of
                1 -> ok;
                _ -> {error, cleanup_unconfirmed}
            end;
        Result ->
            Result
    end.

-doc "Confine explicit mounts to the workspace and reject overlapping destinations before creating anything.".
-spec mount_plans(binary(), snapshot()) -> {ok, [store_plan()]} | {error, reason()}.
mount_plans(Workdir, Session) ->
    case {anthropic_file_store:root(Workdir), maps:get(<<"resources">>, Session, [])} of
        {{ok, Root}, Resources} when is_list(Resources) -> plans(Resources, Root, []);
        {{error, _}, _} -> {error, unsafe_mount};
        _ -> {error, invalid_session}
    end.

-doc "Build an ordered plan for memory-store resources only.".
-spec plans([json:decode_value()], binary(), [store_plan()]) ->
    {ok, [store_plan()]} | {error, reason()}.
plans([], _, Acc) ->
    {ok, lists:reverse(Acc)};
plans([#{<<"type">> := <<"memory_store">>} = Resource | Rest], Root, Acc) ->
    case plan(Resource, Root) of
        {ok, #{path := Path} = Mount} ->
            case lists:any(fun(#{path := Existing}) -> overlap(Existing, Path) end, Acc) of
                true -> {error, overlapping_mounts};
                false -> plans(Rest, Root, [Mount | Acc])
            end;
        {error, _} = Error ->
            Error
    end;
plans([_ | Rest], Root, Acc) ->
    plans(Rest, Root, Acc).

-doc "Keep a valid absolute service mount path or put an unnamed mount under workdir/memory.".
-spec plan(snapshot(), binary()) -> {ok, store_plan()} | {error, reason()}.
plan(#{<<"memory_store_id">> := Id} = Resource, Root) when is_binary(Id), Id =/= <<>> ->
    Mounted = maps:get(<<"mount_path">>, Resource, null),
    Access = maps:get(<<"access">>, Resource, null),
    Candidate = mount_path(Mounted, maps:get(<<"name">>, Resource, null), Id, Root),
    case Candidate of
        {ok, Path} when Access =:= null; Access =:= <<"read_only">>; Access =:= <<"read_write">> ->
            {ok, #{id => Id, path => Path, read_only => Access =:= <<"read_only">>}};
        _ ->
            {error, unsafe_mount}
    end;
plan(_, _) ->
    {error, invalid_session}.

-doc "Resolve the fallback as one safe leaf and refuse paths outside the configured workspace.".
-spec mount_path(json:decode_value(), json:decode_value(), binary(), binary()) ->
    {ok, binary()} | {error, unsafe_mount}.
mount_path(Path, _, _, Root) when is_binary(Path), Path =/= <<>> ->
    Components = filename:split(Path),
    Base = filename:split(Root),
    case
        length(Components) > length(Base) andalso lists:prefix(Base, Components) andalso
            lists:all(fun component/1, lists:nthtail(length(Base), Components))
    of
        true -> {ok, Path};
        false -> {error, unsafe_mount}
    end;
mount_path(Absent, Name, Id, Root) when Absent =:= null; Absent =:= <<>> ->
    Leaf =
        case Name of
            B when is_binary(B), B =/= <<>> -> B;
            _ -> Id
        end,
    case component(Leaf) of
        true -> {ok, filename:join([Root, <<"memory">>, Leaf])};
        false -> {error, unsafe_mount}
    end;
mount_path(_, _, _, _) ->
    {error, unsafe_mount}.

-doc "Accept one confined UTF-8 mount component.".
-spec component(binary()) -> boolean().
component(Name) ->
    Name =/= <<>> andalso Name =/= <<".">> andalso Name =/= <<"..">> andalso
        binary:match(Name, [<<"/">>, <<0>>]) =:= nomatch andalso anthropic_file_store:utf8(Name).

-doc "Compare directory ancestry by components rather than by string prefix.".
-spec overlap(binary(), binary()) -> boolean().
overlap(A, B) ->
    Left = filename:split(A),
    Right = filename:split(B),
    lists:prefix(Left, Right) orelse lists:prefix(Right, Left).

-doc "Start an independent filesystem owner before pulling remote memory data.".
-spec begin_mount(anthropic_client:client(), [store_plan()], options(), register()) ->
    {ok, mount()} | {error, mount_error()}.
begin_mount(Client, Plans, Options, Register) ->
    Cleanup = atomics:new(1, []),
    case gen_server:start(?MODULE, {self(), Cleanup, Options}, []) of
        {ok, Pid} ->
            Handle = #{pid => Pid, cleanup => Cleanup},
            ok = Register(Handle),
            case pull_mounts(Client, Plans, Handle, Options) of
                ok ->
                    {ok, Handle};
                {error, Reason} ->
                    {error, {mount_failed, #{reason => Reason, cleanup => close(Handle, 5000)}}}
            end;
        {error, _} ->
            {error, closed}
    end.

-doc "Reserve each exclusive root and incrementally pull full-view pages into it.".
-spec pull_mounts(anthropic_client:client(), [store_plan()], mount(), options()) ->
    ok | {error, term()}.
pull_mounts(_, [], _, _) ->
    ok;
pull_mounts(Client, [#{id := Id} = Plan | Rest], Handle, Options) ->
    case call(Handle, {reserve, Plan}, 5000) of
        {store, Store} ->
            Context = #{ref => make_ref(), deadline => infinity},
            case anthropic_file_store:put(Store, ?MARKER, <<"version 1\n", Id/binary>>, Context) of
                ok ->
                    case pull_store(Client, Id, Store, Options) of
                        {ok, Records} ->
                            case
                                call(
                                    Handle,
                                    {record, Id, Records},
                                    5000
                                )
                            of
                                ok -> pull_mounts(Client, Rest, Handle, Options);
                                {error, _} = Error -> Error
                            end;
                        {error, _} = Error ->
                            Error
                    end;
                {error, _} = Error ->
                    Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Create an empty catalogue without recording anything as a confirmed remote write.".
-spec empty_records() -> #{baseline := #{}, ids := #{}, missing := #{}, restore := #{}}.
empty_records() ->
    #{baseline => #{}, ids => #{}, missing => #{}, restore => #{}}.

-doc "Use the resource's Page binding to load full-view records with bounded traversal.".
-spec pull_store(anthropic_client:client(), binary(), anthropic_file_store:store(), options()) ->
    {ok, record_state()} | {error, term()}.
pull_store(Client, Id, Store, Options) ->
    Request = (maps:with([timeout], Options))#{mode => page},
    Fs = #{ref => make_ref(), deadline => infinity},
    case
        anthropic_client_beta_memory_stores_memories:list(
            Client, #{memory_store_id => Id, view => <<"full">>, limit => 20}, Request
        )
    of
        {ok, Page} ->
            Fold = #{
                'fun' => fun(Each, Baseline) ->
                    case catalog_items(anthropic_page:items(Each), #{}) of
                        {ok, Catalog} ->
                            case install_catalog(Catalog, Baseline, Store, Fs) of
                                {ok, Updated} -> {cont, Updated};
                                {error, _} = Error -> {halt, Error}
                            end;
                        {error, _} = Error ->
                            {halt, Error}
                    end
                end,
                acc => empty_records()
            },
            case anthropic_page:fold_pages(Page, Fold, #{max_items => 2000}) of
                {ok, {error, _} = Error} -> Error;
                {ok, Baseline} -> {ok, Baseline};
                {error, _} = Error -> Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Publish one page and retain record identity and digests after releasing its content.".
-spec install_catalog(
    catalog(), record_state(), anthropic_file_store:store(), anthropic_tool:context()
) ->
    {ok, record_state()} | {error, term()}.
install_catalog(Catalog, Previous, Store, Fs) ->
    maps:fold(
        fun
            (
                Path,
                #{id := Id, sha := Sha, content := Content},
                {ok, #{baseline := Baseline} = Tracked}
            ) when
                not is_map_key(Path, Baseline)
            ->
                case binary:encode_hex(crypto:hash(sha256, Content), lowercase) =:= Sha of
                    true ->
                        case anthropic_file_store:put(Store, Path, Content, Fs) of
                            ok ->
                                {ok, record_change(Path, {keep, #{id => Id, sha => Sha}}, Tracked)};
                            {error, _} = Error ->
                                Error
                        end;
                    false ->
                        {error, invalid_memory}
                end;
            (_, _, {ok, _}) ->
                {error, invalid_memory};
            (_, _, {error, _} = Error) ->
                Error
        end,
        {ok, Previous},
        Catalog
    ).

-doc "Request pages of concrete memory records while ignoring folder rollups.".
-spec remote_catalog(
    anthropic_client:client(), binary(), anthropic_resource_request:batch_id_options()
) ->
    {ok, catalog()} | {error, term()}.
remote_catalog(Client, Id, Request) ->
    case
        anthropic_client_beta_memory_stores_memories:list(
            Client, #{memory_store_id => Id, view => <<"basic">>, limit => 100}, Request#{
                mode => page
            }
        )
    of
        {ok, Page} ->
            Fold = #{
                'fun' => fun(Each, Acc) ->
                    case catalog_items(anthropic_page:items(Each), Acc) of
                        {ok, Updated} -> {cont, Updated};
                        {error, _} = Error -> {halt, Error}
                    end
                end,
                acc => #{}
            },
            case anthropic_page:fold_pages(Page, Fold, #{max_items => 2000}) of
                {ok, {error, _} = Error} -> Error;
                {ok, Catalog} -> {ok, Catalog};
                {error, _} = Error -> Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Keep only actual memories. Ignore remote entries reserved for the local trust marker.".
-spec catalog_items([json:decode_value()], catalog()) -> {ok, catalog()} | {error, invalid_memory}.
catalog_items([], Catalog) ->
    {ok, Catalog};
catalog_items(
    [
        #{
            <<"type">> := <<"memory">>,
            <<"path">> := Path,
            <<"id">> := Id,
            <<"content_sha256">> := Sha
        } = Item
        | Rest
    ],
    Catalog
) when is_binary(Path), is_binary(Id), is_binary(Sha) ->
    Relative = string:trim(Path, leading, "/"),
    case string:casefold(Relative) of
        ?MARKER ->
            catalog_items(Rest, Catalog);
        _ ->
            case maps:find(<<"content">>, Item) of
                {ok, null} ->
                    add_catalog(Relative, #{id => Id, sha => Sha, content => <<>>}, Rest, Catalog);
                {ok, Text} when is_binary(Text) ->
                    add_catalog(Relative, #{id => Id, sha => Sha, content => Text}, Rest, Catalog);
                error ->
                    add_catalog(Relative, #{id => Id, sha => Sha}, Rest, Catalog);
                _ ->
                    {error, invalid_memory}
            end
    end;
catalog_items([#{<<"type">> := <<"memory_prefix">>} | Rest], Catalog) ->
    catalog_items(Rest, Catalog);
catalog_items(_, _) ->
    {error, invalid_memory}.

-doc "Screen the relative path before using the server-provided name as an on-disk destination.".
-spec add_catalog(binary(), memory(), [json:decode_value()], catalog()) ->
    {ok, catalog()} | {error, invalid_memory}.
add_catalog(Relative, Value, Rest, Catalog) ->
    case
        lists:all(fun component/1, binary:split(Relative, <<"/">>, [global])) andalso
            not is_map_key(Relative, Catalog)
    of
        true -> catalog_items(Rest, Catalog#{Relative => Value});
        false -> {error, invalid_memory}
    end.

-doc "Apply a reconciliation pass to each attached store and preserve its verified baseline.".
-spec reconcile_mounts([prepared()], sync_request()) -> ok | {error, term()}.
reconcile_mounts([], _) ->
    ok;
reconcile_mounts(
    [#{plan := Plan, store := Store, tracked := Previous} | Rest],
    #{
        client := Client, mount := Handle, mode := Mode, options := Options, deadline := Deadline
    } = Sync
) ->
    #{id := Id, read_only := ReadOnly} = Plan,
    Context = #{
        client => Client,
        id => Id,
        store => Store,
        mount => Handle,
        read_only => ReadOnly,
        mode => Mode,
        deletions => maps:get(sync_deletions, Options, enabled),
        request => maps:with([timeout], Options),
        fs => #{ref => make_ref(), deadline => Deadline}
    },
    {Updated, Outcome} = reconcile_store(Context, Previous),
    Record = call(
        Handle, {record, Id, Updated}, max(0, Deadline - erlang:monotonic_time(millisecond))
    ),
    case {Record, Outcome, reconcile_mounts(Rest, Sync)} of
        {ok, ok, Result} -> Result;
        {ok, {error, _} = Error, _} -> Error;
        {{error, _} = Error, _, _} -> Error
    end.

-doc "Trust the directory only while its local marker names this store, except when restoring an empty mount.".
-spec reconcile_store(sync_context(), record_state()) -> {record_state(), ok | {error, term()}}.
reconcile_store(
    #{store := Store, fs := Fs, id := Id, mode := Mode} = Context,
    #{baseline := Base} = Tracked
) ->
    case anthropic_file_store:hashtree(Store, <<"/">>, Fs) of
        {ok, Digests} ->
            Local = maps:remove(?MARKER, Digests),
            Marker = <<"version 1\n", Id/binary>>,
            case anthropic_file_store:get(Store, ?MARKER) of
                {ok, Marker} when map_size(Local) =:= 0, map_size(Base) > 1, Mode =/= flush ->
                    restore_contents(Context);
                {ok, Marker} ->
                    compare_catalog(Context, Local, Tracked);
                {ok, undefined} when map_size(Local) =:= 0, Mode =:= flush ->
                    {Tracked, ok};
                {ok, undefined} when map_size(Local) =:= 0 ->
                    recover_marker(Context, Marker, Tracked);
                _ ->
                    {Tracked, {error, untrusted_mount}}
            end;
        {error, _} = Error ->
            {Tracked, Error}
    end.

-doc "Restore an empty mount from remote state without using local absence as delete evidence.".
-spec recover_marker(sync_context(), binary(), record_state()) ->
    {record_state(), ok | {error, term()}}.
recover_marker(#{store := Store, fs := Fs, id := Id, mount := Mount} = Context, Marker, Tracked) ->
    case anthropic_file_store:put(Store, ?MARKER, Marker, Fs) of
        ok ->
            restore_contents(Context);
        {error, enoent} ->
            case call(Mount, {recover, Id}, 5000) of
                {store, Restored} ->
                    case anthropic_file_store:put(Restored, ?MARKER, Marker, Fs) of
                        ok -> restore_contents(Context#{store := Restored});
                        {error, _} = Error -> {Tracked, Error}
                    end;
                {error, _} = Error ->
                    {Tracked, Error}
            end;
        {error, _} = Error ->
            {Tracked, Error}
    end.

-doc "Restore from complete pages and discard stale local-delete baselines if a pull fails.".
-spec restore_contents(sync_context()) -> {record_state(), ok | {error, term()}}.
restore_contents(#{client := Client, id := Id, store := Store, request := Request}) ->
    case pull_store(Client, Id, Store, maps:with([timeout], Request)) of
        {ok, Records} -> {Records, ok};
        {error, _} = Error -> {empty_records(), Error}
    end.

-doc "Compare hash-only pages against local and recorded digests before reading changed remote content.".
-spec compare_catalog(sync_context(), baseline(), record_state()) ->
    {record_state(), ok | {error, term()}}.
compare_catalog(Context, Local, Tracked) ->
    case settled_catalog(Context, Tracked) of
        {ok, Remote, Updated} -> compare_records(Context, Local, Remote, Updated);
        {error, _} = Error -> {Tracked, Error}
    end.

-doc "Match observed IDs and any previously sent digests to the local baseline.".
-spec settled_catalog(sync_context(), record_state()) ->
    {ok, catalog(), record_state()} | {error, term()}.
settled_catalog(
    #{client := Client, id := Id, request := Request, mount := Mount},
    #{baseline := Base} = Tracked
) ->
    case remote_catalog(Client, Id, Request) of
        {ok, Remote} ->
            case call(Mount, {settle, Id, Remote}, 5000) of
                {settled, Accepted} ->
                    Ids = maps:map(fun(_, #{id := Value}) -> Value end, Remote),
                    {ok, Remote, Tracked#{baseline := maps:merge(Base, Accepted), ids := Ids}};
                {error, _} = Error ->
                    Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Reconcile one store's records, allowing independent changes after a failed record.".
-spec compare_records(sync_context(), baseline(), catalog(), record_state()) ->
    {record_state(), ok | {error, term()}}.
compare_records(
    Context, Local, Remote, #{baseline := Base, missing := Missing, restore := Restore} = Tracked
) ->
    Paths = lists:usort(maps:keys(Local) ++ maps:keys(Remote) ++ maps:keys(Base)),
    Slots = max(8, min(50, map_size(Base) div 4)),
    {Updated, Result, _} = lists:foldl(
        fun(Path, {Acc, Outcome, Available}) ->
            Record = #{
                local => maps:get(Path, Local, undefined),
                remote => maps:get(Path, Remote, undefined),
                baseline => maps:get(Path, Base, undefined),
                missing => maps:get(Path, Missing, undefined),
                restore => maps:is_key(Path, Restore)
            },
            case reconcile_record(Path, Record, Context#{delete_slots => Available}) of
                {ok, Change} ->
                    Used =
                        case Change of
                            deleted -> 1;
                            logged -> 1;
                            _ -> 0
                        end,
                    {record_change(Path, Change, Acc), Outcome, Available - Used};
                {error, {delete_attempt_failed, Reason}} ->
                    {Acc, first_error(Outcome, {error, Reason}), Available - 1};
                {error, _} = Error ->
                    {Acc, first_error(Outcome, Error), Available}
            end
        end,
        {Tracked, ok, Slots},
        Paths
    ),
    {Updated, Result}.

-doc "Keep the first synchronization error while allowing independent records to proceed.".
-spec first_error(ok | {error, term()}, {error, term()}) -> {error, term()}.
first_error(ok, Error) -> Error;
first_error({error, _} = Error, _) -> Error.

-doc "Apply a successful record change without confusing a locally absent file with a confirmed delete.".
-spec record_change(binary(), update(), record_state()) -> record_state().
record_change(Path, {keep, #{id := Id, sha := Sha}}, #{ids := Ids} = State) ->
    record_change(Path, {keep, Sha}, State#{ids := Ids#{Path => Id}});
record_change(
    Path, {keep, Sha}, #{baseline := Base, missing := Missing, restore := Restore} = State
) ->
    State#{
        baseline := Base#{Path => Sha},
        missing := maps:remove(Path, Missing),
        restore := maps:remove(Path, Restore)
    };
record_change(Path, {missing, Entry}, #{missing := Missing} = State) ->
    State#{missing := Missing#{Path => Entry}};
record_change(_, logged, State) ->
    State;
record_change(_, unchanged, State) ->
    State;
record_change(Path, deleted, State) ->
    record_change(Path, forget, State);
record_change(
    Path, forget, #{baseline := Base, ids := Ids, missing := Missing, restore := Restore} = State
) ->
    State#{
        baseline := maps:remove(Path, Base),
        ids := maps:remove(Path, Ids),
        missing := maps:remove(Path, Missing),
        restore := maps:remove(Path, Restore)
    }.

-doc "Let new remote content win conflicting edits and require corroboration before remote deletion.".
-spec reconcile_record(binary(), record_view(), sync_context()) -> {ok, update()} | {error, term()}.
reconcile_record(_, #{local := undefined, remote := undefined}, _) ->
    {ok, forget};
reconcile_record(
    Path, #{local := undefined, remote := #{} = Remote, restore := true}, #{mode := Mode} = Context
) when
    Mode =/= flush
->
    pull_record(Path, Remote, Context);
reconcile_record(_, #{local := Sha, remote := undefined, baseline := Sha}, #{mode := flush}) ->
    {ok, unchanged};
reconcile_record(
    Path, #{local := Sha, remote := undefined, baseline := Sha}, #{mode := Mode} = Context
) when
    Mode =/= flush
->
    remove_local(Path, Sha, Context);
reconcile_record(_, #{remote := undefined}, #{read_only := true}) ->
    {ok, forget};
reconcile_record(Path, #{local := Sha, remote := undefined}, Context) ->
    upload_record(Path, Sha, undefined, Context);
reconcile_record(_, #{local := Sha, remote := #{sha := Sha}}, _) ->
    {ok, {keep, Sha}};
reconcile_record(
    Path,
    #{
        local := undefined,
        remote := #{sha := Sha} = Remote,
        baseline := Sha,
        missing := Missing
    },
    #{read_only := false, mode := Mode} = Context
) when Mode =/= flush ->
    corroborate_deletion(Path, Remote, Missing, Context);
reconcile_record(_, #{local := undefined, remote := #{}}, #{mode := flush}) ->
    {ok, unchanged};
reconcile_record(
    Path,
    #{local := Sha, remote := #{sha := Base} = Remote, baseline := Base},
    #{read_only := false} = Context
) when
    is_binary(Sha)
->
    upload_record(Path, Sha, Remote, Context);
reconcile_record(_, #{remote := #{}}, #{mode := flush}) ->
    {ok, unchanged};
reconcile_record(Path, #{remote := Remote}, Context) ->
    pull_record(Path, Remote, Context).

-doc "Record the first absence and require the pinned time window, marker and per-pass cap.".
-spec corroborate_deletion(binary(), memory(), missing() | undefined, sync_context()) ->
    {ok, update()} | {error, term()}.
corroborate_deletion(_, #{sha := Sha}, _, #{deletions := disabled}) ->
    {ok, {keep, Sha}};
corroborate_deletion(
    Path,
    #{sha := Sha} = Remote,
    Previous,
    #{mode := Mode, delete_slots := Slots} = Context
) ->
    Now = erlang:monotonic_time(millisecond),
    Missing =
        case Previous of
            #{sha := Sha} -> Previous;
            _ -> #{sha => Sha, since => Now}
        end,
    case
        Slots > 0 andalso (Mode =:= final orelse Now - maps:get(since, Missing) >= ?DELETE_WINDOW)
    of
        true -> delete_remote(Path, Remote, Context);
        false -> {ok, {missing, Missing}}
    end.

-doc "Remove a local file only if it still matches the last known shared version.".
-spec remove_local(binary(), digest(), sync_context()) -> {ok, forget} | {error, term()}.
remove_local(Path, Sha, #{store := Store, fs := Fs}) ->
    case anthropic_file_store:hash_file(Store, Path, Fs) of
        {ok, Sha} ->
            case anthropic_file_store:remove(Store, Path, Fs) of
                ok -> {ok, forget};
                {error, _} = Error -> Error
            end;
        {ok, _} ->
            {error, changed_locally};
        {error, _} = Error ->
            Error
    end.

-doc "Read files again before submitting writes and use the observed remote digest as the update precondition.".
-spec upload_record(binary(), digest(), memory() | undefined, sync_context()) ->
    saved().
upload_record(Path, Sha, Remote, #{store := Store} = Context) ->
    case anthropic_file_store:get(Store, Path) of
        {ok, Text} when is_binary(Text) ->
            case binary:encode_hex(crypto:hash(sha256, Text), lowercase) of
                Sha -> send_record(Path, Text, Remote, Context);
                _ -> {error, changed_locally}
            end;
        {ok, undefined} ->
            {error, changed_locally};
        {error, _} = Error ->
            Error
    end.

-doc "Create new content or update a known record without overwriting a newer remote version.".
-spec send_record(binary(), binary(), memory() | undefined, sync_context()) ->
    saved().
send_record(Path, Text, Remote, #{id := Id, mount := Mount} = Context) ->
    Digest = binary:encode_hex(crypto:hash(sha256, Text), lowercase),
    case call(Mount, {sent, Id, Path, Digest}, 5000) of
        ok -> deliver_record(Path, Text, Remote, Context);
        {error, _} = Error -> Error
    end.

-doc "Keep unconfirmed write intent until an exact matching digest reappears in a later listing.".
-spec deliver_record(binary(), binary(), memory() | undefined, sync_context()) ->
    saved().
deliver_record(Path, Text, Remote, #{client := Client, id := Id, mount := Mount, request := Request}) ->
    Result =
        case Remote of
            undefined ->
                anthropic_client_beta_memory_stores_memories:create(
                    Client,
                    #{memory_store_id => Id, path => <<"/", Path/binary>>, content => Text},
                    Request
                );
            #{id := MemoryId, sha := Sha} ->
                anthropic_client_beta_memory_stores_memories:update(
                    Client,
                    #{
                        memory_store_id => Id,
                        memory_id => MemoryId,
                        content => Text,
                        precondition => #{type => <<"content_sha256">>, content_sha256 => Sha}
                    },
                    Request
                )
        end,
    case Result of
        {ok, #{<<"id">> := SavedId, <<"content_sha256">> := Committed}} when
            is_binary(SavedId), is_binary(Committed)
        ->
            {ok, {keep, #{id => SavedId, sha => Committed}}};
        {error, {http_error, #{status := Status}}} = Error when Status =:= 400; Status =:= 413 ->
            _ = call(Mount, {clear, Id, Path}, 5000),
            Error;
        {error, _} = Error ->
            Error;
        _ ->
            {error, invalid_memory}
    end.

-doc "Recheck that the file is still absent and delete only the exact remote digest that was corroborated.".
-spec delete_remote(binary(), memory(), sync_context()) ->
    {ok, deleted | logged} | {error, delete_error()}.
delete_remote(
    Path,
    #{id := MemoryId, sha := Sha},
    #{client := Client, id := Id, request := Request, store := Store, fs := Fs, deletions := Mode}
) ->
    Marker = <<"version 1\n", Id/binary>>,
    case
        {
            anthropic_file_store:get(Store, ?MARKER),
            anthropic_file_store:hash_file(Store, Path, Fs),
            Mode
        }
    of
        {{ok, Marker}, {ok, undefined}, log_only} ->
            logger:info("Managed memory synchronization would delete a missing record"),
            {ok, logged};
        {{ok, Marker}, {ok, undefined}, enabled} ->
            case
                anthropic_client_beta_memory_stores_memories:delete(
                    Client,
                    #{memory_store_id => Id, memory_id => MemoryId, expected_content_sha256 => Sha},
                    Request
                )
            of
                {ok, _} -> {ok, deleted};
                {error, {http_error, #{status := 404}}} -> {ok, deleted};
                {error, Reason} -> {error, {delete_attempt_failed, Reason}}
            end;
        {{ok, Marker}, {ok, _}, _} ->
            {error, changed_locally};
        _ ->
            {error, untrusted_mount}
    end.

-doc "Fetch a changed record and verify its path and digest before publishing it locally.".
-spec pull_record(binary(), memory(), sync_context()) -> {ok, {keep, digest()}} | {error, term()}.
pull_record(Path, #{id := MemoryId, sha := Sha}, #{
    client := Client, id := Id, request := Request, store := Store, fs := Fs
}) ->
    case
        anthropic_client_beta_memory_stores_memories:retrieve(
            Client, #{memory_store_id => Id, memory_id => MemoryId, view => <<"full">>}, Request
        )
    of
        {ok, #{<<"path">> := Observed, <<"content_sha256">> := Sha, <<"content">> := Content}} when
            is_binary(Observed), is_binary(Content)
        ->
            case
                string:trim(Observed, leading, "/") =:= Path andalso
                    binary:encode_hex(crypto:hash(sha256, Content), lowercase) =:= Sha
            of
                true ->
                    case anthropic_file_store:put(Store, Path, Content, Fs) of
                        ok -> {ok, {keep, Sha}};
                        {error, _} = Error -> Error
                    end;
                false ->
                    {error, invalid_memory}
            end;
        {error, _} = Error ->
            Error;
        _ ->
            {error, invalid_memory}
    end.

-doc "Request filesystem ownership changes with a bounded wait.".
-spec call(mount(), request(), non_neg_integer()) -> reply().
call(#{pid := Pid}, Request, Timeout) ->
    try
        gen_server:call(Pid, Request, Timeout)
    catch
        exit:{timeout, _} -> {error, cleanup_timeout};
        exit:{_, _} -> {error, closed}
    end.

-doc false.
-spec init({pid(), atomics:atomics_ref(), options()}) -> {ok, state()}.
init({Owner, Cleanup, Options}) ->
    {ok, #{
        owner => monitor(process, Owner),
        cleanup => Cleanup,
        options => Options,
        mounted => [],
        active => undefined,
        sent => #{}
    }}.

-doc false.
-spec handle_call(request(), gen_server:from(), state()) ->
    {reply, reply(), state()} | {stop, normal, ok, state()}.
handle_call({reserve, Plan}, _, #{mounted := Mounted, options := Options} = State) ->
    case reserve(Plan, Options) of
        {ok, Store} ->
            New = #{plan => Plan, store => Store, tracked => empty_records()},
            {reply, {store, Store}, State#{mounted := [New | Mounted]}};
        {error, _} = Error ->
            {reply, Error, State}
    end;
handle_call({recover, Id}, _, #{mounted := Mounted, options := Options} = State) ->
    case recover_mount(Id, Mounted, Options, []) of
        {ok, Store, Updated} -> {reply, {store, Store}, State#{mounted := Updated}};
        {error, _} = Error -> {reply, Error, State}
    end;
handle_call(roots, _, #{mounted := Mounted} = State) ->
    Roots = [
        #{path => Path, read_only => ReadOnly}
     || #{plan := #{path := Path, read_only := ReadOnly}} <- lists:reverse(Mounted)
    ],
    {reply, {roots, Roots}, State};
handle_call(
    acquire, {Actor, _}, #{active := undefined, mounted := Mounted, options := Options} = State
) ->
    Active = #{pid => Actor, monitor => monitor(process, Actor)},
    {reply, {mounted, lists:reverse(Mounted), Options}, State#{active := Active}};
handle_call(acquire, _, State) ->
    {reply, {error, busy}, State};
handle_call(release, {Actor, _}, #{active := #{pid := Actor, monitor := Monitor}} = State) ->
    _ = demonitor(Monitor, [flush]),
    {reply, ok, State#{active := undefined}};
handle_call(release, _, State) ->
    {reply, {error, invalid_mount_owner}, State};
handle_call({sent, Id, Path, Digest}, _, #{sent := Sent} = State) ->
    Key = {Id, Path},
    Previous = maps:get(Key, Sent, []),
    {reply, ok, State#{sent := Sent#{Key => lists:usort([Digest | Previous])}}};
handle_call({pending, Id, Path}, _, #{sent := Sent} = State) ->
    {reply, maps:is_key({Id, Path}, Sent), State};
handle_call({unconfirmed_paths, Id}, _, #{sent := Sent} = State) ->
    Paths = [Path || {StoreId, Path} <- maps:keys(Sent), StoreId =:= Id],
    {reply, Paths, State};
handle_call({clear, Id, Path}, _, #{sent := Sent} = State) ->
    {reply, ok, State#{sent := maps:remove({Id, Path}, Sent)}};
handle_call({settle, Id, Catalog}, _, #{sent := Sent} = State) ->
    {Settled, Pending} = settle(Id, Catalog, Sent),
    {reply, {settled, Settled}, State#{sent := Pending}};
handle_call({record, Id, Tracked}, _, #{mounted := Mounted} = State) ->
    Updated = lists:map(
        fun
            (#{plan := #{id := Name}} = Item) when Name =:= Id -> Item#{tracked := Tracked};
            (Item) -> Item
        end,
        Mounted
    ),
    {reply, ok, State#{mounted := Updated}};
handle_call(close, _, State) ->
    case dispose(State) of
        {ok, Clean} -> {stop, normal, ok, Clean};
        {error, _} = Error -> {reply, Error, State}
    end.

-doc "Replace the recorded filesystem identity only after safely recreating an absent mount.".
-spec recover_mount(binary(), [prepared()], options(), [prepared()]) ->
    {ok, anthropic_file_store:store(), [prepared()]} | {error, term()}.
recover_mount(Id, [#{plan := #{id := Id} = Plan} = Current | Rest], Options, Earlier) ->
    case reserve(Plan, Options) of
        {ok, Store} -> {ok, Store, lists:reverse(Earlier, [Current#{store := Store} | Rest])};
        {error, _} = Error -> Error
    end;
recover_mount(Id, [Other | Rest], Options, Earlier) ->
    recover_mount(Id, Rest, Options, [Other | Earlier]);
recover_mount(_, [], _, _) ->
    {error, closed}.

-doc "Adopt digests belonging to this mount's unsettled writes before classifying remote edits.".
-spec settle(binary(), catalog(), #{{binary(), binary()} => [digest(), ...]}) ->
    {baseline(), #{{binary(), binary()} => [digest(), ...]}}.
settle(Id, Catalog, Pending) ->
    maps:fold(
        fun(Path, #{sha := Sha}, {Adopted, Left}) ->
            Key = {Id, Path},
            case lists:member(Sha, maps:get(Key, Left, [])) of
                true -> {Adopted#{Path => Sha}, maps:remove(Key, Left)};
                false -> {Adopted, Left}
            end
        end,
        {#{}, Pending},
        Catalog
    ).

-doc "Create a fresh root or refuse to borrow files that may belong to an older session.".
-spec reserve(store_plan(), options()) -> {ok, anthropic_file_store:store()} | {error, term()}.
reserve(#{path := Path}, Options) ->
    StoreOptions = (maps:with([max_file_bytes], Options))#{utf8_only => true},
    case anthropic_file_store:open(Path, StoreOptions) of
        {ok, Open} ->
            case anthropic_file_store:root_info(Open) of
                #{ownership := uncreated} ->
                    case anthropic_file_store:create_root(Open) of
                        {ok, Store} ->
                            case anthropic_file_store:root_info(Store) of
                                #{ownership := borrowed} -> {error, existing_mount};
                                _ -> {ok, Store}
                            end;
                        {error, _} = Error ->
                            Error
                    end;
                _ ->
                    {error, existing_mount}
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Dispose created roots in reverse order, without claiming cleanup when a root was replaced.".
-spec dispose(state()) -> {ok, state()} | {error, cleanup_unconfirmed}.
dispose(State) ->
    Deadline = erlang:monotonic_time(millisecond) + 5000,
    case stop_transaction(maps:get(active, State), Deadline) of
        ok -> dispose_roots(State#{active := undefined}, Deadline);
        {error, _} = Error -> Error
    end.

-doc "Wait for the transaction process to exit before reclaiming its attached directories.".
-spec stop_transaction(undefined | #{pid := pid(), monitor := reference()}, integer()) ->
    ok | {error, cleanup_unconfirmed}.
stop_transaction(undefined, _) ->
    ok;
stop_transaction(#{pid := Pid, monitor := Monitor}, Deadline) ->
    _ = exit(Pid, kill),
    receive
        {'DOWN', Monitor, process, Pid, _} -> ok
    after max(0, Deadline - erlang:monotonic_time(millisecond)) ->
        {error, cleanup_unconfirmed}
    end.

-doc "Remove confirmed inactive directories under the remaining cleanup deadline.".
-spec dispose_roots(state(), integer()) -> {ok, state()} | {error, cleanup_unconfirmed}.
dispose_roots(#{mounted := Mounted, cleanup := Cleanup} = State, Deadline) ->
    Context = #{ref => make_ref(), deadline => Deadline},
    Errors = [
        Reason
     || Attachment <- Mounted,
        {error, Reason} <- [dispose_attachment(Attachment, Context)]
    ],
    case Errors of
        [] ->
            ok = atomics:put(Cleanup, 1, 1),
            {ok, State#{mounted := []}};
        _ ->
            {error, cleanup_unconfirmed}
    end.

-doc "Preserve a replaced or untrusted mount that still contains application data.".
-spec dispose_attachment(prepared(), anthropic_tool:context()) -> ok | {error, term()}.
dispose_attachment(#{plan := #{id := Id, path := Root}, store := Store}, Context) ->
    Marker = <<"version 1\n", Id/binary>>,
    case anthropic_file_store:get(Store, ?MARKER) of
        {ok, Marker} ->
            anthropic_file_store:dispose(Store, Context);
        _ ->
            case anthropic_file_store:root(Root) of
                {ok, Root} ->
                    case file:list_dir_all(Root) of
                        {ok, []} ->
                            anthropic_file_store:dispose(Store, Context);
                        {ok, [".anthropic-memory-store"]} ->
                            anthropic_file_store:dispose(Store, Context);
                        {error, enoent} ->
                            ok;
                        _ ->
                            {error, untrusted_mount}
                    end;
                {error, enoent} ->
                    ok;
                {error, _} = Error ->
                    Error
            end
    end.

-doc false.
-spec handle_cast(term(), state()) -> {noreply, state()}.
handle_cast(_, State) ->
    {noreply, State}.

-doc false.
-spec handle_info(term(), state()) -> {noreply, state()} | {stop, normal, state()}.
handle_info({'DOWN', Monitor, process, _, _}, #{owner := Monitor} = State) ->
    {stop, normal, State};
handle_info({'DOWN', Monitor, process, _, _}, #{active := #{monitor := Monitor}} = State) ->
    {noreply, State#{active := undefined}};
handle_info(_, State) ->
    {noreply, State}.

-doc false.
-spec terminate(term(), state()) -> ok.
terminate(_, State) ->
    _ = dispose(State),
    ok.

-doc false.
-spec format_status(gen_server:format_status()) -> gen_server:format_status().
format_status(Status) ->
    maps:without([message, log, reason], Status#{state => redacted}).
