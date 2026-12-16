%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_session_skills).

-moduledoc """
Install the skill versions of a managed session within an application-owned
work directory. Installations use confined native archive readers and a local
owner monitor. The SDK borrows the Client and does not execute skill files.
""".

-behaviour(gen_server).

-export([download/3, directories/1, close/1]).
-export([download_owned/4, close_owned/2]).
-export([init/1, handle_call/3, handle_cast/2, handle_info/2, terminate/2, format_status/1]).
-export_type([params/0, options/0, installation/0, finding/0]).

-include_lib("kernel/include/file.hrl").

-type observed() :: #{binary() => json:decode_value()}.
-type params() ::
    #{workdir := binary(), session := observed()} | #{workdir := binary(), session_id := binary()}.
-type options() :: #{
    timeout => anthropic_http:timeouts(),
    limits => anthropic_body:limits(),
    max_entries => 1..50000,
    max_unpacked_bytes => 1..134217728
}.
-type finding() :: #{skill_id := binary(), reason := term()}.
-type registration() :: fun((installation()) -> ok).
-opaque installation() :: #{pid := pid(), cleanup := atomics:atomics_ref()}.
-type skill() :: #{skill_id := binary(), version := binary()}.
-type download_context() :: #{
    client := anthropic_client:client(),
    guard := installation(),
    options := options(),
    request := anthropic_resource_request:batch_id_options()
}.
-type store() :: anthropic_file_store:store().
-type guard() :: #{
    owner := reference(),
    cleanup := atomics:atomics_ref(),
    root := binary(),
    staged := #{binary() => store()},
    installed := [{binary(), store()}]
}.
-type request() ::
    prepare | {commit, binary(), binary()} | {discard, binary()} | directories | close.
-type reply() :: {ok, store()} | {ok, binary()} | [binary()] | ok | {error, term()}.

-doc "Install the selected skill versions and return the managed handle and any failed skill entries.".
-spec download(anthropic_client:client(), params(), options()) ->
    {ok, installation(), [finding()]} | {error, term()}.
download(Client, Params, Options) ->
    download_owned(Client, Params, Options, fun(_) -> ok end).

-doc false.
-spec download_owned(anthropic_client:client(), params(), options(), registration()) ->
    {ok, installation(), [finding()]} | {error, term()}.
download_owned(Client, #{workdir := Workdir} = Params, Options, Register) when is_map(Options) ->
    case valid_options(Options) of
        true ->
            case anthropic_file_store:root(Workdir) of
                {ok, Root} -> start_download(Client, Params#{workdir := Root}, Options, Register);
                {error, Reason} -> {error, {workdir, Reason}}
            end;
        false ->
            {error, invalid_skill_options}
    end;
download_owned(_, _, _, _) ->
    {error, invalid_skill_options}.

-doc "Return the owned directories published by this installation in skill selection order.".
-spec directories(installation()) -> {ok, [binary()]} | {error, term()}.
directories(Guard) ->
    case call(Guard, directories) of
        Paths when is_list(Paths) -> {ok, Paths};
        {error, _} = Error -> Error
    end.

-doc "Remove owned skill directories and report unconfirmed cleanup after unexpected guard exit.".
-spec close(installation()) -> ok | {error, term()}.
close(Guard) ->
    close_owned(Guard, 5000).

-doc false.
-spec close_owned(installation(), non_neg_integer()) -> ok | {error, term()}.
close_owned(#{cleanup := Cleanup} = Guard, Timeout) ->
    case call(Guard, close, Timeout) of
        {error, closed} ->
            case atomics:get(Cleanup, 1) of
                1 -> ok;
                _ -> {error, cleanup_unconfirmed}
            end;
        Result ->
            Result
    end.

-doc "Validate local archive budgets and reuse existing Body limit validation.".
-spec valid_options(options()) -> boolean().
valid_options(Options) ->
    Entries = maps:get(max_entries, Options, 4096),
    Bytes = maps:get(max_unpacked_bytes, Options, 33554432),
    maps:keys(Options) -- [timeout, limits, max_entries, max_unpacked_bytes] =:= [] andalso
        is_integer(Entries) andalso Entries >= 1 andalso Entries =< 50000 andalso
        is_integer(Bytes) andalso Bytes >= 1 andalso Bytes =< 134217728 andalso
        anthropic_body:valid_limits(maps:get(limits, Options, #{})).

-doc "Resolve the supplied session snapshot before starting an installation guard.".
-spec start_download(anthropic_client:client(), params(), options(), registration()) ->
    {ok, installation(), [finding()]} | {error, term()}.
start_download(Client, #{workdir := Root} = Params, Options, Register) ->
    Request = maps:with([timeout], Options),
    case session(Client, Params, Request) of
        {ok, Snapshot} ->
            Cleanup = atomics:new(1, []),
            case gen_server:start(?MODULE, {self(), Root, Cleanup}, []) of
                {ok, Pid} ->
                    Guard = #{pid => Pid, cleanup => Cleanup},
                    Context = #{
                        client => Client, guard => Guard, options => Options, request => Request
                    },
                    try
                        ok = Register(Guard),
                        {ok, Guard, download_skills(skills(Snapshot), Context, [])}
                    catch
                        Class:Reason:Stack ->
                            _ = close(Guard),
                            erlang:raise(Class, Reason, Stack)
                    end;
                {error, _} ->
                    {error, closed}
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Use the supplied session, or retrieve the explicitly supplied ID exactly once.".
-spec session(anthropic_client:client(), params(), anthropic_resource_request:batch_id_options()) ->
    {ok, observed()} | {error, term()}.
session(_, #{session := #{<<"agent">> := Agent} = Snapshot}, _) when is_map(Agent) ->
    {ok, Snapshot};
session(_, #{session := _}, _) ->
    {error, invalid_session};
session(Client, #{session_id := Id}, Request) ->
    case anthropic_client_beta_sessions:retrieve(Client, #{session_id => Id}, Request) of
        {ok, #{<<"agent">> := Agent} = Snapshot} when is_map(Agent) -> {ok, Snapshot};
        {error, _} = Error -> Error;
        _ -> {error, invalid_session}
    end.

-doc "Collect agent and subagent skill selections, preserving the first requested version for each ID.".
-spec skills(observed()) -> [skill()].
skills(#{<<"agent">> := Agent}) when is_map(Agent) ->
    Members = members(maps:get(<<"multiagent">>, Agent, null)),
    Raw = lists:flatmap(fun skill_list/1, [Agent | Members]),
    {_, Selected} = lists:foldl(fun keep_skill/2, {#{}, []}, Raw),
    lists:reverse(Selected);
skills(_) ->
    [].

-doc "Read controlled lists of declared skill references from observed agent definitions.".
-spec skill_list(json:decode_value()) -> [json:decode_value()].
skill_list(#{<<"skills">> := List}) when is_list(List) -> List;
skill_list(_) -> [].

-doc "Select the coordinator members or enabled multiagent subagents and workflow agents.".
-spec members(json:decode_value()) -> [json:decode_value()].
members(#{<<"type">> := <<"coordinator">>, <<"agents">> := List}) when is_list(List) ->
    [Member || #{<<"type">> := <<"agent">>} = Member <- List];
members(#{<<"type">> := <<"multiagent_20261001">>} = Multi) ->
    lists:flatmap(
        fun(Key) ->
            case maps:get(Key, Multi, null) of
                #{<<"type">> := <<"enabled">>, <<"predefined_agents">> := List} when
                    is_list(List)
                ->
                    List;
                _ ->
                    []
            end
        end,
        [<<"subagents">>, <<"workflows">>]
    );
members(_) ->
    [].

-doc "Ignore malformed declarations and preserve the original order and first version.".
-spec keep_skill(json:decode_value(), {#{binary() => true}, [skill()]}) ->
    {#{binary() => true}, [skill()]}.
keep_skill(#{<<"skill_id">> := Id, <<"version">> := Version}, {Seen, Acc}) when
    is_binary(Id), is_binary(Version), not is_map_key(Id, Seen)
->
    {Seen#{Id => true}, [#{skill_id => Id, version => Version} | Acc]};
keep_skill(_, State) ->
    State.

-doc "Continue after a failed skill, retaining its actual error in the returned findings.".
-spec download_skills([skill()], download_context(), [finding()]) -> [finding()].
download_skills([], _, Acc) ->
    lists:reverse(Acc);
download_skills([#{skill_id := Id} = Skill | Rest], Context, Acc) ->
    case download_skill(Skill, Context) of
        ok ->
            download_skills(Rest, Context, Acc);
        {error, Reason} ->
            download_skills(Rest, Context, [#{skill_id => Id, reason => Reason} | Acc])
    end.

-doc "Resolve version aliases through retrieve and download only the concrete version returned by the service.".
-spec download_skill(skill(), download_context()) -> ok | {error, term()}.
download_skill(#{skill_id := Id} = Skill, #{client := Client, request := Request} = Context) ->
    case anthropic_client_beta_skills_versions:retrieve(Client, Skill, Request) of
        {ok, #{<<"id">> := Version, <<"name">> := Name}} when is_binary(Version), is_binary(Name) ->
            download_archive(
                #{skill_id => Id, version => Version}, destination_name(Name, Id), Context
            );
        {error, _} = Error ->
            Error;
        _ ->
            {error, invalid_skill_version}
    end.

-doc "Reduce the service's display name to a single component, with the skill ID as a fallback.".
-spec destination_name(binary(), binary()) -> binary().
destination_name(Name, Id) ->
    case filename:basename(string:trim(Name)) of
        <<>> -> Id;
        <<".">> -> Id;
        <<"..">> -> Id;
        Component -> Component
    end.

-doc "Read the bounded lazy body and validate the archive before making filesystem changes.".
-spec download_archive(skill(), binary(), download_context()) -> ok | {error, term()}.
download_archive(Skill, Name, #{
    client := Client, guard := Guard, request := Request, options := Options
}) ->
    Read = Request#{mode => lazy, limits => maps:get(limits, Options, #{})},
    case anthropic_client_beta_skills_versions:download(Client, Skill, Read) of
        {ok, Body} ->
            case archive_bytes(Body) of
                {ok, Bytes} ->
                    Budget = #{
                        max_entries => maps:get(max_entries, Options, 4096),
                        max_unpacked_bytes => maps:get(max_unpacked_bytes, Options, 33554432)
                    },
                    case anthropic_skill_archive:read(Bytes, Budget) of
                        {ok, Files} -> stage(Guard, Name, Files);
                        {error, _} = Error -> Error
                    end;
                {error, _} = Error ->
                    Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Close the owned response Body after buffering and preserve both the primary result and cleanup outcome.".
-spec archive_bytes(anthropic_body:body()) -> {ok, binary()} | {error, term()}.
archive_bytes(Body) ->
    Outcome = anthropic_body:buffer(Body),
    case {Outcome, anthropic_body:close(Body)} of
        {{ok, Response}, ok} -> {ok, anthropic_response:body(Response)};
        {{error, _} = Error, ok} -> Error;
        {Primary, {error, Cleanup}} -> {error, #{primary => Primary, cleanup => Cleanup}}
    end.

-doc "Write the validated content to a guarded random sibling and request I/O publication from its owner.".
-spec stage(installation(), binary(), anthropic_skill_archive:archive()) -> ok | {error, term()}.
stage(Guard, Name, Files) ->
    case call(Guard, prepare) of
        {ok, Store} ->
            #{path := Path} = anthropic_file_store:root_info(Store),
            Context = #{ref => make_ref(), deadline => infinity},
            case stage_files(Files, Store, Context) of
                ok ->
                    case call(Guard, {commit, Path, Name}) of
                        {ok, _} ->
                            ok;
                        {error, Primary} ->
                            {error, #{reason => Primary, cleanup => call(Guard, {discard, Path})}}
                    end;
                {error, Primary} ->
                    {error, #{reason => Primary, cleanup => call(Guard, {discard, Path})}}
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Create explicit directories and bounded files, restoring only the owner's executable bit.".
-spec stage_files(anthropic_skill_archive:archive(), store(), anthropic_tool:context()) ->
    ok | {error, term()}.
stage_files([], _, _) ->
    ok;
stage_files([#{path := Parts, kind := directory} | Rest], Store, Context) ->
    #{path := Root} = anthropic_file_store:root_info(Store),
    case anthropic_file_store:resolve(Root, Parts, #{parents => create}) of
        {ok, Path} ->
            case anthropic_file_store:directory(Path, create) of
                ok -> stage_files(Rest, Store, Context);
                {error, _} = Error -> Error
            end;
        {error, _} = Error ->
            Error
    end;
stage_files([#{path := Parts, bytes := Bytes, executable := Exec} | Rest], Store, Context) ->
    Name = iolist_to_binary(lists:join(<<"/">>, Parts)),
    case anthropic_file_store:put(Store, Name, Bytes, #{executable => Exec}, Context) of
        ok -> stage_files(Rest, Store, Context);
        {error, _} = Error -> Error
    end.

-doc "Wait for the filesystem guard without exposing an unbounded coordination call.".
-spec call(installation(), request()) -> reply().
call(Guard, Request) ->
    call(Guard, Request, 5000).

-doc "Allow a lease owner to close an installation within its remaining cleanup budget.".
-spec call(installation(), request(), non_neg_integer()) -> reply().
call(#{pid := Pid}, Request, Timeout) ->
    try
        gen_server:call(Pid, Request, Timeout)
    catch
        exit:{timeout, _} -> {error, cleanup_timeout};
        exit:{_, _} -> {error, closed}
    end.

-doc false.
-spec init({pid(), binary(), atomics:atomics_ref()}) -> {ok, guard()}.
init({Owner, Workdir, Cleanup}) ->
    {ok, #{
        owner => monitor(process, Owner),
        cleanup => Cleanup,
        root => filename:join(Workdir, <<"skills">>),
        staged => #{},
        installed => []
    }}.

-doc false.
-spec handle_call(request(), gen_server:from(), guard()) ->
    {reply, reply(), guard()} | {stop, normal, reply(), guard()}.
handle_call(prepare, _, State) ->
    prepare_stage(State);
handle_call({commit, Path, Name}, _, State) ->
    publish(Path, Name, State);
handle_call({discard, Path}, _, #{staged := Staged} = State) ->
    case maps:take(Path, Staged) of
        {Store, Remaining} ->
            Result = dispose(Store),
            {reply, Result,
                case Result of
                    ok -> State#{staged := Remaining};
                    _ -> State
                end};
        error ->
            {reply, ok, State}
    end;
handle_call(directories, _, #{installed := Installed} = State) ->
    {reply, [Path || {Path, _} <- lists:reverse(Installed)], State};
handle_call(close, _, State) ->
    case confirm_cleanup(State) of
        {ok, Clean} -> {stop, normal, ok, Clean};
        {error, _} = Error -> {reply, Error, State}
    end.

-doc "Allocate an owned stage only when the first valid skill is ready for local publication.".
-spec prepare_stage(guard()) -> {reply, reply(), guard()}.
prepare_stage(#{root := Root, staged := Staged} = State) ->
    case anthropic_file_store:directory(Root, create) of
        ok ->
            Name =
                <<".skill-", (binary:encode_hex(crypto:strong_rand_bytes(12), lowercase))/binary>>,
            Path = filename:join(Root, Name),
            case anthropic_file_store:open(Path, #{max_file_bytes => 134217728}) of
                {ok, Open} ->
                    case anthropic_file_store:create_root(Open) of
                        {ok, Store} ->
                            {reply, {ok, Store}, State#{staged := Staged#{Path => Store}}};
                        {error, _} = Error ->
                            {reply, Error, State}
                    end;
                {error, _} = Error ->
                    {reply, Error, State}
            end;
        {error, _} = Error ->
            {reply, Error, State}
    end.

-doc "Publish an owned stage under one safe leaf, backing up only a destination owned by this installation.".
-spec publish(binary(), binary(), guard()) -> {reply, reply(), guard()}.
publish(Path, Name, #{root := Root, staged := Staged, installed := Installed} = State) ->
    case {maps:find(Path, Staged), safe_destination(Root, Name)} of
        {{ok, Store}, {ok, Destination}} ->
            case file:read_link_info(Destination) of
                {error, enoent} ->
                    case file:rename(Path, Destination) of
                        ok ->
                            case anthropic_file_store:relocate(Store, Destination) of
                                {ok, Owned} ->
                                    {reply, {ok, Destination}, State#{
                                        staged := maps:remove(Path, Staged),
                                        installed := [{Destination, Owned} | Installed]
                                    }};
                                {error, _} = Error ->
                                    {reply, Error, State}
                            end;
                        {error, _} = Error ->
                            {reply, Error, State}
                    end;
                {ok, _} ->
                    case lists:keyfind(Destination, 1, Installed) of
                        {Destination, Previous} ->
                            replace_owned(Path, Destination, Previous, State);
                        false ->
                            {reply, {error, skill_destination_exists}, State}
                    end;
                {error, _} = Error ->
                    {reply, Error, State}
            end;
        _ ->
            {reply, {error, invalid_skill_destination}, State}
    end.

-doc "Validate the current destination identity before moving it to a private sibling.".
-spec replace_owned(binary(), binary(), store(), guard()) -> {reply, reply(), guard()}.
replace_owned(Path, Destination, Previous, #{root := Root} = State) ->
    Backup = filename:join(
        Root, <<".skill-backup-", (binary:encode_hex(crypto:strong_rand_bytes(16)))/binary>>
    ),
    case anthropic_file_store:relocate(Previous, Destination) of
        {ok, _} ->
            case file:rename(Destination, Backup) of
                ok -> install_replacement(Path, Destination, Backup, Previous, State);
                {error, _} = Error -> {reply, Error, State}
            end;
        {error, _} = Error ->
            {reply, Error, State}
    end.

-doc "Restore the prior directory when publication fails and retain any backup whose cleanup is unconfirmed.".
-spec install_replacement(binary(), binary(), binary(), store(), guard()) ->
    {reply, reply(), guard()}.
install_replacement(
    Path,
    Destination,
    Backup,
    Previous,
    #{staged := Staged, installed := Installed} = State
) ->
    Store = maps:get(Path, Staged),
    case file:rename(Path, Destination) of
        ok ->
            case anthropic_file_store:relocate(Store, Destination) of
                {ok, Replacement} ->
                    Kept = [
                        {Destination, Replacement} | lists:keydelete(Destination, 1, Installed)
                    ],
                    Remaining = maps:remove(Path, Staged),
                    Clean = release_backup(Previous, Backup, Remaining),
                    {reply, {ok, Destination}, State#{staged := Clean, installed := Kept}};
                {error, _} = Error ->
                    case file:rename(Destination, Path) of
                        ok ->
                            {reply, restore_backup(Backup, Destination, Error), State};
                        {error, Reason} ->
                            {reply, restore_error(Backup, Error, Reason), State}
                    end
            end;
        {error, _} = Error ->
            {reply, restore_backup(Backup, Destination, Error), State}
    end.

-doc "Put back the owned destination after a failed replacement, preserving the primary outcome.".
-spec restore_backup(binary(), binary(), {error, Reason}) ->
    {error,
        Reason
        | {skill_restore_failed, #{
            backup := binary(), primary := {error, Reason}, reason := file:posix()
        }}}.
restore_backup(Backup, Destination, Original) ->
    case file:read_link_info(Destination) of
        {error, enoent} ->
            case file:rename(Backup, Destination) of
                ok -> Original;
                {error, Reason} -> restore_error(Backup, Original, Reason)
            end;
        _ ->
            restore_error(Backup, Original, eexist)
    end.

-doc "Preserve the backup location and primary failure when rollback cannot safely finish.".
-spec restore_error(binary(), {error, Reason}, file:posix()) ->
    {error,
        {skill_restore_failed, #{
            backup := binary(), primary := {error, Reason}, reason := file:posix()
        }}}.
restore_error(Backup, Primary, Reason) ->
    {error, {skill_restore_failed, #{backup => Backup, primary => Primary, reason => Reason}}}.

-doc "Dispose only the backup whose filesystem identity still matches the old installation.".
-spec release_backup(store(), binary(), #{binary() => store()}) -> #{binary() => store()}.
release_backup(Previous, Backup, Staged) ->
    case anthropic_file_store:relocate(Previous, Backup) of
        {ok, Store} ->
            case dispose(Store) of
                ok -> Staged;
                {error, _} -> Staged#{Backup => Store}
            end;
        {error, _} ->
            Staged
    end.

-doc "Reject non-leaf names and prevent a display name from escaping the work directory.".
-spec safe_destination(binary(), binary()) ->
    {ok, binary()} | {error, anthropic_file_store:error_reason()}.
safe_destination(_, <<".skill-", _/binary>>) -> {error, invalid_path};
safe_destination(Root, Name) -> anthropic_file_store:resolve(Root, [Name], #{parents => existing}).

-doc false.
-spec handle_cast(term(), guard()) -> {noreply, guard()}.
handle_cast(_, State) -> {noreply, State}.

-doc false.
-spec handle_info(term(), guard()) -> {stop, normal, guard()} | {noreply, guard()}.
handle_info({'DOWN', Monitor, process, _, _}, #{owner := Monitor} = State) ->
    case confirm_cleanup(State) of
        {ok, Clean} -> {stop, normal, Clean};
        {error, _} -> {stop, normal, State}
    end;
handle_info(_, State) ->
    {noreply, State}.

-doc false.
-spec terminate(term(), guard()) -> ok.
terminate(_, State) ->
    _ = confirm_cleanup(State),
    ok.

-doc "Record success after all staged and installed directories have been released.".
-spec confirm_cleanup(guard()) -> {ok, guard()} | {error, term()}.
confirm_cleanup(#{cleanup := Flag} = State) ->
    case cleanup(State) of
        ok ->
            ok = atomics:put(Flag, 1, 1),
            {ok, State#{staged := #{}, installed := []}};
        {error, _} = Error ->
            Error
    end.

-doc false.
-spec format_status(gen_server:format_status()) -> gen_server:format_status().
format_status(Status) ->
    maps:without([message, reason, log], Status#{state => redacted}).

-doc "Release all owned stages and installed directories, retaining every observed filesystem error.".
-spec cleanup(guard()) -> ok | {error, {cleanup, [anthropic_file_store:error_reason(), ...]}}.
cleanup(#{staged := Staged, installed := Installed}) ->
    Stores = maps:values(Staged) ++ [Store || {_, Store} <- Installed],
    case [Reason || Store <- Stores, {error, Reason} <- [dispose(Store)]] of
        [] -> ok;
        Errors -> {error, {cleanup, Errors}}
    end.

-doc "Dispose an owned directory independently of the consumer's cancelled operation.".
-spec dispose(store()) -> ok | {error, anthropic_file_store:error_reason()}.
dispose(Store) ->
    anthropic_file_store:dispose(Store, #{ref => make_ref(), deadline => infinity}).
