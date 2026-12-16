%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_browser_file_policy).

-moduledoc """
Default-deny browser file policy for application-owned local directories.
Upload and download locations must be disjoint. Workspace paths are absolute,
and symbolic links and special files are refused.
""".

-export([new/1, settings/1, callbacks/1, check_upload_path/2]).
-export_type([options/0, policy/0, reason/0]).

-type options() :: #{
    upload_roots => [binary()],
    upload_document_ids => [binary()],
    download_dir => binary(),
    expose_download_paths => boolean()
}.
-type settings() :: #{
    upload_roots := [binary()],
    upload_document_ids := [binary()],
    download_dir := binary() | undefined,
    expose_download_paths := boolean()
}.
-opaque policy() :: #{settings := settings()}.
-type reason() ::
    invalid_file_policy
    | unsupported_platform
    | no_upload_roots
    | outside_upload_roots
    | invalid_upload_path.

-doc "Build a local policy from explicit existing protected directories, with no upload or disclosure by default.".
-spec new(options()) -> {ok, policy()} | {error, invalid_file_policy | unsupported_platform}.
new(Options) when is_map(Options) ->
    case os:type() of
        {unix, _} -> validated(Options);
        _ -> {error, unsupported_platform}
    end;
new(_) ->
    {error, invalid_file_policy}.

-doc "Report the policy's immutable settings for application diagnostics.".
-spec settings(policy()) -> settings().
settings(#{settings := Settings}) -> Settings.

-doc "Bind the local policy to the Browser driver hooks without transferring access to a storage resource.".
-spec callbacks(policy()) -> anthropic_beta_toolset:file_policy().
callbacks(Policy) ->
    #{
        paths => fun(_, Paths) -> resolve_uploads(Paths, Policy, []) end,
        document_ids => fun(_, Ids) -> resolve_documents(Ids, Policy) end,
        visible => fun(Path) -> visible(Path, Policy) end
    }.

-doc "Check an absolute upload path under a known upload root without probing paths outside configured roots.".
-spec check_upload_path(policy(), binary()) ->
    {ok, binary()} | {error, no_upload_roots | outside_upload_roots | invalid_upload_path}.
check_upload_path(#{settings := #{upload_roots := []}}, _) ->
    {error, no_upload_roots};
check_upload_path(#{settings := #{upload_roots := Roots}}, Path) ->
    case path_parts(Path) of
        {ok, Parts} -> find_upload(Roots, Parts);
        error -> {error, invalid_upload_path}
    end.

-doc "Validate option types, root shape and upload/download disjointness once at construction.".
-spec validated(options()) -> {ok, policy()} | {error, invalid_file_policy}.
validated(Options) ->
    Roots = maps:get(upload_roots, Options, []),
    Ids = maps:get(upload_document_ids, Options, []),
    Directory = maps:get(download_dir, Options, undefined),
    Expose = maps:get(expose_download_paths, Options, false),
    case
        maps:keys(Options) --
            [upload_roots, upload_document_ids, download_dir, expose_download_paths] =:= [] andalso
            is_list(Roots) andalso is_list(Ids) andalso is_boolean(Expose) andalso
            lists:all(fun valid_id/1, Ids)
    of
        true -> configure(Roots, Ids, Directory, Expose);
        false -> {error, invalid_file_policy}
    end.

-doc "Require nonempty UTF-8 document IDs before enabling the allowlist.".
-spec valid_id(binary()) -> boolean().
valid_id(Id) ->
    is_binary(Id) andalso Id =/= <<>> andalso anthropic_file_store:utf8(Id).

-doc "Anchor each supplied root and reject equal or nested upload and download paths.".
-spec configure([binary()], [binary()], binary() | undefined, boolean()) ->
    {ok, policy()} | {error, invalid_file_policy}.
configure(Roots, Ids, Directory, Expose) ->
    case {validate_roots(Roots, []), download_root(Directory)} of
        {{ok, Valid}, {ok, Download}} ->
            case disjoint(Download, Valid) of
                true ->
                    {ok, #{
                        settings => #{
                            upload_roots => Valid,
                            upload_document_ids => lists:usort(Ids),
                            download_dir => Download,
                            expose_download_paths => Expose
                        }
                    }};
                false ->
                    {error, invalid_file_policy}
            end;
        _ ->
            {error, invalid_file_policy}
    end.

-doc "Approve only application-supplied roots that already exist and have no symlink components.".
-spec validate_roots([binary()], [binary()]) -> {ok, [binary()]} | error.
validate_roots([], Acc) ->
    {ok, lists:reverse(Acc)};
validate_roots([Root | Rest], Acc) ->
    case trusted_root(Root) of
        {ok, Valid} -> validate_roots(Rest, [Valid | Acc]);
        error -> error
    end.

-doc "Leave download disclosure disabled when no directory is configured.".
-spec download_root(binary() | undefined) -> {ok, binary() | undefined} | error.
download_root(undefined) -> {ok, undefined};
download_root(Root) -> trusted_root(Root).

-doc "Require an absolute, existing and link-free directory at the configured root.".
-spec trusted_root(binary()) -> {ok, binary()} | error.
trusted_root(Root) ->
    case path_parts(Root) of
        {ok, _} ->
            case anthropic_file_store:root(Root) of
                {ok, _} = Success -> Success;
                {error, _} -> error
            end;
        error ->
            error
    end.

-doc "Compare whole path components after portable Unicode case folding to refuse overlapping directories.".
-spec disjoint(binary() | undefined, [binary()]) -> boolean().
disjoint(undefined, _) ->
    true;
disjoint(Download, Roots) ->
    D = folded_parts(Download),
    lists:all(
        fun(Root) ->
            R = folded_parts(Root),
            not lists:prefix(D, R) andalso not lists:prefix(R, D)
        end,
        Roots
    ).

-doc "Normalize a configured root for conservative overlap checks on different filesystems.".
-spec folded_parts(binary()) -> [binary()].
folded_parts(Path) ->
    filename:split(unicode:characters_to_nfc_binary(string:casefold(Path))).

-doc "Reject unbounded, relative, NUL-containing and parent-component paths before stat.".
-spec path_parts(binary()) -> {ok, [binary(), ...]} | error.
path_parts(Path) when is_binary(Path), byte_size(Path) > 0, byte_size(Path) =< 4096 ->
    case
        filename:pathtype(Path) =:= absolute andalso
            binary:match(Path, [<<0>>, <<"\\">>]) =:= nomatch andalso
            anthropic_file_store:utf8(Path)
    of
        true ->
            Parts = filename:split(Path),
            case lists:member(<<"..">>, Parts) of
                true -> error;
                false -> {ok, Parts}
            end;
        false ->
            error
    end;
path_parts(_) ->
    error.

-doc "Try only approved lexical prefixes and validate the target inside the chosen root.".
-spec find_upload([binary()], [binary()]) -> {ok, binary()} | {error, outside_upload_roots}.
find_upload([], _) ->
    {error, outside_upload_roots};
find_upload([Root | Rest], Parts) ->
    case under_root(Root, Parts) of
        {ok, _} = Success -> Success;
        error -> find_upload(Rest, Parts)
    end.

-doc "Check lexical containment before resolving any component of the candidate.".
-spec under_root(binary(), [binary()]) -> {ok, binary()} | error.
under_root(Root, Candidate) ->
    Prefix = filename:split(Root),
    case lists:prefix(Prefix, Candidate) of
        true ->
            Parts = lists:nthtail(length(Prefix), Candidate),
            case anthropic_file_store:root(Root) of
                {ok, Checked} ->
                    case anthropic_file_store:resolve(Checked, Parts, #{parents => existing}) of
                        {ok, _} = Success -> Success;
                        {error, _} -> error
                    end;
                {error, _} ->
                    error
            end;
        false ->
            error
    end.

-doc "Preserve upload order and return a refusal that does not disclose configured roots.".
-spec resolve_uploads([binary()], policy(), [binary()]) -> {ok, [binary()]} | {error, binary()}.
resolve_uploads([], _, Acc) ->
    {ok, lists:reverse(Acc)};
resolve_uploads([Path | Rest], Policy, Acc) ->
    case check_upload_path(Policy, Path) of
        {ok, Resolved} ->
            resolve_uploads(Rest, Policy, [Resolved | Acc]);
        {error, no_upload_roots} ->
            {error, <<"file_upload has no configured upload roots">>};
        {error, invalid_upload_path} ->
            {error, <<"file_upload path is invalid">>};
        {error, outside_upload_roots} ->
            {error, <<"file_upload path is outside the configured upload roots">>}
    end.

-doc "Approve all document IDs without revealing the list or distinguishing which ID was refused.".
-spec resolve_documents([binary()], policy()) -> {ok, [binary()]} | {error, binary()}.
resolve_documents(Ids, #{settings := #{upload_document_ids := Allowed}}) ->
    case lists:all(fun(Id) -> lists:member(Id, Allowed) end, Ids) of
        true -> {ok, Ids};
        false -> {error, <<"document not in the upload allowlist">>}
    end.

-doc "Expose a safe download path only with explicit opt-in and within the disjoint download directory.".
-spec visible(binary(), policy()) -> boolean().
visible(Path, #{settings := #{expose_download_paths := true, download_dir := Root}}) when
    is_binary(Root)
->
    case path_parts(Path) of
        {ok, Parts} ->
            case under_root(Root, Parts) of
                {ok, _} -> true;
                error -> false
            end;
        error ->
            false
    end;
visible(_, _) ->
    false.
