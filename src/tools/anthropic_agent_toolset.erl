%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_agent_toolset).

-moduledoc """
Construct local file tools with an explicit application-owned workspace.
The workspace must be trusted and without concurrent untrusted writers.
Tool construction does not open a shell or contact the API.
""".

-export([new/2, tools/1, setup_skills/2, close/1]).
-export([new/3]).
-export_type([workspace/0, options/0, params/0, writer/0, skill_setup/0]).

-type params() :: #{
    root := binary(),
    workdir => binary(),
    read_only_roots => [binary()],
    allowed_roots => [binary()]
}.
-type byte_limit() :: 1..4294967295.
-type options() :: #{
    max_file_bytes => byte_limit(),
    max_image_base64_bytes => byte_limit(),
    max_pdf_bytes => byte_limit()
}.
-opaque workspace() :: #{
    tools := [anthropic_tool:tool()],
    workdir := binary(),
    skills => anthropic_session_skills:installation()
}.
-type session_snapshot() :: #{binary() => json:decode_value()}.
-type skill_setup() :: #{
    client => anthropic_client:client(),
    session => session_snapshot(),
    session_id => binary(),
    options => anthropic_session_skills:options()
}.
-type limits() :: #{
    read_limit := pos_integer(),
    write_limit := pos_integer(),
    image_limit := pos_integer(),
    pdf_limit := pos_integer(),
    raw_limit := pos_integer() | infinity
}.
-type write_details() :: #{path := binary(), bytes := binary(), replacing := binary() | undefined}.
-type writer() :: fun((write_details(), context()) -> ok | unmanaged | {error, atom()}).
-type settings() :: #{
    root := binary(),
    workdir := binary(),
    read_only_roots := [binary()],
    allowed_roots := [binary()],
    read_limit := pos_integer(),
    write_limit := pos_integer(),
    image_limit := pos_integer(),
    pdf_limit := pos_integer(),
    raw_limit := pos_integer() | infinity,
    writer => writer()
}.
-type publication() :: #{
    workspace := settings(), context := context(), replacing := binary() | undefined
}.
-type media() :: #{kind := image | document, mime := <<_:64, _:_*8>>}.
-type workspace_path() :: #{root := binary(), workdir := binary(), allowed_roots => [binary()]}.
-type descriptor_id() :: <<_:64, _:_*8>>.
-type context() :: anthropic_tool:context().
-type outcome() :: anthropic_tool:execution().
-type text_error() :: {error, {tool_error, binary()}}.
-type member() :: read | write | edit | glob | grep.
-type read_target() :: #{path := binary(), name := binary()}.
-type input() ::
    #{file_path := binary(), view_range := [integer()] | null}
    | #{file_path := binary(), content := binary()}
    | #{file_path := binary(), pattern := binary()}
    | #{
        file_path := binary(),
        old_string := binary(),
        new_string := binary(),
        replace_all := boolean()
    }.

-doc "Create file tools for a trusted root with an optional working directory within it and finite byte limits.".
-spec new(params(), options()) -> {ok, workspace()} | {error, invalid_workspace}.
new(Params, Options) ->
    new(Params, Options, undefined).

-doc false.
-spec new(params(), options(), writer() | undefined) ->
    {ok, workspace()} | {error, invalid_workspace}.
new(#{root := _} = Params, Options, Writer) when
    is_map(Options), (is_function(Writer, 2) orelse Writer =:= undefined)
->
    Limits = #{
        read_limit => maps:get(max_file_bytes, Options, 110000),
        write_limit => maps:get(max_file_bytes, Options, 262144),
        image_limit => maps:get(max_image_base64_bytes, Options, 5242880),
        pdf_limit => maps:get(max_pdf_bytes, Options, 20971520)
    },
    case
        maps:keys(Params) -- [root, workdir, read_only_roots, allowed_roots] =:= [] andalso
            maps:keys(Options) -- [max_file_bytes, max_image_base64_bytes, max_pdf_bytes] =:= [] andalso
            lists:all(
                fun(Limit) -> is_integer(Limit) andalso Limit > 0 andalso Limit =< 16#ffffffff end,
                maps:values(Limits)
            )
    of
        true ->
            open_workspace(
                Params#{workdir => maps:get(workdir, Params, <<".">>)},
                Limits#{
                    raw_limit => maps:get(max_file_bytes, Options, infinity)
                },
                Writer
            );
        false ->
            {error, invalid_workspace}
    end;
new(_, _, _) ->
    {error, invalid_workspace}.

-doc "Return the runnable definitions for insertion in a Messages or Session runner.".
-spec tools(workspace()) -> [anthropic_tool:tool()].
tools(#{tools := Tools}) -> Tools.

-doc "Install Session Skills for the calling process. Missing Client or Session data is a no-op.".
-spec setup_skills(workspace(), skill_setup()) ->
    {ok, workspace(), [anthropic_session_skills:finding()]} | {error, term()}.
setup_skills(Workspace, Setup) when is_map(Setup) ->
    case maps:keys(Setup) -- [client, session, session_id, options] of
        [] -> prepare_skills(Workspace, Setup);
        _ -> {error, invalid_skill_options}
    end;
setup_skills(_, _) ->
    {error, invalid_skill_options}.

-doc "Use the installation guard once per returned workspace view, with no implicit Session lookup.".
-spec prepare_skills(workspace(), skill_setup()) ->
    {ok, workspace(), [anthropic_session_skills:finding()]} | {error, term()}.
prepare_skills(#{skills := _} = Workspace, _) ->
    {ok, Workspace, []};
prepare_skills(#{workdir := Workdir} = Workspace, #{client := Client} = Setup) ->
    case skill_source(Setup) of
        undefined ->
            {ok, Workspace, []};
        Source ->
            case
                anthropic_session_skills:download(
                    Client, Source#{workdir => Workdir}, maps:get(options, Setup, #{})
                )
            of
                {ok, Installation, Findings} -> {ok, Workspace#{skills => Installation}, Findings};
                {error, _} = Error -> Error
            end
    end;
prepare_skills(Workspace, _) ->
    {ok, Workspace, []}.

-doc "Prefer an already fetched Session and use the ID only when there is no snapshot.".
-spec skill_source(skill_setup()) ->
    #{session := session_snapshot()} | #{session_id := binary()} | undefined.
skill_source(#{session := Observed}) ->
    #{session => Observed};
skill_source(#{session_id := SessionId}) ->
    #{session_id => SessionId};
skill_source(_) ->
    undefined.

-doc "Confirm removal of Skill directories owned by this view while keeping the caller's workspace and Client.".
-spec close(workspace()) -> ok | {error, term()}.
close(#{skills := Installation}) ->
    anthropic_session_skills:close(Installation);
close(#{tools := _}) ->
    ok.

-doc "Resolve and validate the workspace before publishing any callable definition.".
-spec open_workspace(params(), limits(), writer() | undefined) ->
    {ok, workspace()} | {error, invalid_workspace}.
open_workspace(#{root := Root, workdir := Cwd} = Params, Limits, Writer) ->
    case anthropic_file_store:root(Root) of
        {ok, Checked} ->
            case resolve(#{root => Checked, workdir => Checked}, Cwd, existing) of
                {ok, Workdir} ->
                    ReadOnly = maps:get(read_only_roots, Params, []),
                    Allowed = maps:get(allowed_roots, Params, []),
                    case
                        {
                            anthropic_file_store:directory(Workdir, existing),
                            validate_read_only(Checked, ReadOnly) andalso
                                valid_allowed_roots(Allowed)
                        }
                    of
                        {ok, true} ->
                            Workspace = Limits#{
                                root => Checked,
                                workdir => Workdir,
                                read_only_roots => ReadOnly,
                                allowed_roots => Allowed
                            },
                            Settings =
                                case Writer of
                                    undefined -> Workspace;
                                    _ -> Workspace#{writer => Writer}
                                end,
                            {ok, #{
                                workdir => Workdir,
                                tools => [
                                    tool(Name, Settings)
                                 || Name <- [read, write, edit, glob, grep]
                                ]
                            }};
                        _ ->
                            {error, invalid_workspace}
                    end;
                {error, _} ->
                    {error, invalid_workspace}
            end;
        {error, _} ->
            {error, invalid_workspace}
    end.

-doc "Require read-only policy roots to be existing real directories under the workspace.".
-spec validate_read_only(binary(), term()) -> boolean().
validate_read_only(Root, Paths) when is_list(Paths) ->
    lists:all(
        fun
            (Path) when is_binary(Path) ->
                lists:prefix(filename:split(Root), filename:split(Path)) andalso
                    anthropic_file_store:root(Path) =:= {ok, Path};
            (_) ->
                false
        end,
        Paths
    );
validate_read_only(_, _) ->
    false.

-doc "Accept only explicit absolute existing directories as additional trusted roots.".
-spec valid_allowed_roots(term()) -> boolean().
valid_allowed_roots(Paths) when is_list(Paths) ->
    lists:all(
        fun
            (Path) when is_binary(Path) -> anthropic_file_store:root(Path) =:= {ok, Path};
            (_) -> false
        end,
        Paths
    );
valid_allowed_roots(_) ->
    false.

-doc "Expose the existing named input descriptor and use the common tool dispatcher for invocation.".
-spec tool(member(), settings()) -> anthropic_tool:tool().
tool(Name, Settings) ->
    Descriptor = descriptor(Name),
    {ok, Tool} = anthropic_tool:new(
        #{
            name => atom_to_binary(Name),
            input_descriptor => Descriptor,
            input_schema => wire_schema(Name)
        },
        fun(#{input := Input}, Context) ->
            invoke(Name, request_params(Name, Input), Settings, Context)
        end
    ),
    Tool.

-doc "Convert the validated JSON fields into the workspace operation's typed map.".
-spec request_params(member(), #{binary() => json:decode_value()}) -> input().
request_params(read, #{<<"file_path">> := Name} = Input) ->
    #{file_path => Name, view_range => maps:get(<<"view_range">>, Input, null)};
request_params(write, #{<<"file_path">> := Name, <<"content">> := Content}) ->
    #{file_path => Name, content => Content};
request_params(
    edit, #{<<"file_path">> := Name, <<"old_string">> := Old, <<"new_string">> := New} = Input
) ->
    #{
        file_path => Name,
        old_string => Old,
        new_string => New,
        replace_all => maps:get(<<"replace_all">>, Input, false) =:= true
    };
request_params(Search, #{<<"pattern">> := Pattern} = Input) when Search =:= glob; Search =:= grep ->
    Path =
        case maps:get(<<"path">>, Input, null) of
            Value when is_binary(Value), Value =/= <<>> -> Value;
            _ -> <<".">>
        end,
    #{file_path => Path, pattern => Pattern}.

-doc "Select the pinned managed agent file input name without converting dynamic data to atoms.".
-spec descriptor(member()) -> descriptor_id().
descriptor(read) -> <<"BetaManagedAgentsAgentToolset20260401ReadInput">>;
descriptor(write) -> <<"BetaManagedAgentsAgentToolset20260401WriteInput">>;
descriptor(edit) -> <<"BetaManagedAgentsAgentToolset20260401EditInput">>;
descriptor(glob) -> <<"BetaManagedAgentsAgentToolset20260401GlobInput">>;
descriptor(grep) -> <<"BetaManagedAgentsAgentToolset20260401GrepInput">>.

-doc "Declare the matching functional input on the wire, retaining optional null values.".
-spec wire_schema(member()) -> #{binary() => json:decode_value()}.
wire_schema(Name) ->
    String = #{<<"type">> => <<"string">>},
    Path = #{<<"file_path">> => String},
    {Properties, Required} =
        case Name of
            read ->
                Range = #{
                    <<"type">> => [<<"array">>, <<"null">>],
                    <<"items">> => #{<<"type">> => <<"integer">>}
                },
                {Path#{<<"view_range">> => Range}, [<<"file_path">>]};
            write ->
                {Path#{<<"content">> => String}, [<<"file_path">>, <<"content">>]};
            edit ->
                {
                    Path#{
                        <<"new_string">> => String,
                        <<"old_string">> => String,
                        <<"replace_all">> => #{<<"type">> => [<<"boolean">>, <<"null">>]}
                    },
                    [<<"file_path">>, <<"old_string">>, <<"new_string">>]
                };
            Search when Search =:= glob; Search =:= grep ->
                {
                    #{
                        <<"pattern">> => String,
                        <<"path">> => #{<<"type">> => [<<"string">>, <<"null">>]}
                    },
                    [<<"pattern">>]
                }
        end,
    #{
        <<"type">> => <<"object">>,
        <<"properties">> => Properties,
        <<"required">> => Required,
        <<"additionalProperties">> => false
    }.

-doc "Resolve the input within the workspace policy before opening or creating a file.".
-spec invoke(member(), input(), settings(), context()) -> outcome().
invoke(Name, #{file_path := Path} = Input, Settings, Context) ->
    case check(Context) of
        ok ->
            case resolve_target(Settings, Path) of
                {ok, #{root := Root, path := Target, relative := Parts}} ->
                    case workspace_mode(Name, Input#{file_path := Target}, Settings) of
                        {ok, Mode} ->
                            case anthropic_file_store:resolve(Root, Parts, #{parents => Mode}) of
                                {ok, Checked} -> perform(Name, Checked, Input, Settings, Context);
                                {error, Reason} -> tool_error(Name, Reason)
                            end;
                        {error, Reason} ->
                            tool_error(Name, Reason)
                    end;
                {error, Reason} ->
                    tool_error(Name, Reason)
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Enforce read-only mounts before resolving write paths that could create directories.".
-spec workspace_mode(member(), input(), settings()) ->
    {ok, existing | create | inspect} | {error, file_limit | invalid_utf8 | read_only_workspace}.
workspace_mode(
    Name, #{file_path := Path} = Input, #{workdir := Workdir, read_only_roots := Roots} = Settings
) when
    Name =:= write; Name =:= edit
->
    case anthropic_file_store:utf8(Path) of
        false ->
            {error, invalid_utf8};
        true ->
            Target = folded_path(filename:absname(Path, Workdir)),
            case lists:any(fun(Root) -> lists:prefix(folded_path(Root), Target) end, Roots) of
                true ->
                    {error, read_only_workspace};
                false ->
                    case path_mode(Name, Input, Settings) of
                        {ok, create} when is_map_key(writer, Settings) -> {ok, inspect};
                        Result -> Result
                    end
            end
    end;
workspace_mode(Name, Input, Settings) ->
    path_mode(Name, Input, Settings).

-doc "Compare path components conservatively on case- or normalization-insensitive filesystems.".
-spec folded_path(binary()) -> [binary()].
folded_path(Path) ->
    [unicode:characters_to_nfc_binary(string:casefold(Part)) || Part <- filename:split(Path)].

-doc "Reject an oversized or malformed write before creating any missing workspace directory.".
-spec path_mode(member(), input(), settings()) ->
    {ok, existing | create} | {error, file_limit | invalid_utf8}.
path_mode(write, #{content := Bytes}, #{write_limit := Limit}) when byte_size(Bytes) =< Limit ->
    case anthropic_file_store:utf8(Bytes) of
        true -> {ok, create};
        false -> {error, invalid_utf8}
    end;
path_mode(write, _, _) ->
    {error, file_limit};
path_mode(_, _, _) ->
    {ok, existing}.

-doc "Resolve relative paths from the workdir and absolute paths within the trusted root.".
-spec resolve(workspace_path(), binary(), existing | create | inspect) ->
    {ok, binary()} | {error, anthropic_file_store:error_reason()}.
resolve(#{workdir := Workdir}, <<".">>, existing) ->
    {ok, Workdir};
resolve(#{root := Root, workdir := Workdir}, Path, Mode) when is_binary(Path), Path =/= <<>> ->
    case filename:pathtype(Path) of
        relative ->
            anthropic_file_store:resolve(Workdir, binary:split(Path, <<"/">>, [global]), #{
                parents => Mode
            });
        absolute ->
            Base = filename:split(Root),
            Components = filename:split(Path),
            case lists:prefix(Base, Components) of
                true ->
                    anthropic_file_store:resolve(
                        Root, lists:nthtail(length(Base), Components), #{parents => Mode}
                    );
                false ->
                    {error, invalid_path}
            end;
        _ ->
            {error, invalid_path}
    end;
resolve(_, _, _) ->
    {error, invalid_path}.

-doc "Resolve links and check the canonical target against the explicitly trusted roots before I/O effects.".
-spec resolve_target(settings(), binary()) ->
    {ok, #{root := binary(), path := binary(), relative := [binary()]}}
    | {error, anthropic_file_store:error_reason() | invalid_utf8}.
resolve_target(#{root := Root, workdir := Workdir} = Workspace, Path) ->
    case anthropic_file_store:utf8(Path) of
        false ->
            {error, invalid_utf8};
        true ->
            Parts = filename:split(filename:absname(Path, Workdir)),
            case follow_workspace_links(collapse_path(Parts), 40) of
                {ok, Target} ->
                    Base =
                        case filename:pathtype(Path) of
                            relative -> Workdir;
                            _ -> Root
                        end,
                    target_root([Base | maps:get(allowed_roots, Workspace, [])], Target);
                {error, _} = Error ->
                    Error
            end
    end.

-doc "Collapse dot and parent components without removing the volume root.".
-spec collapse_path([binary(), ...]) -> [binary(), ...].
collapse_path([Volume | Rest]) ->
    lists:reverse(
        lists:foldl(
            fun
                (<<".">>, Acc) -> Acc;
                (<<"..">>, [_Item, _Parent | _] = Acc) -> tl(Acc);
                (<<"..">>, Acc) -> Acc;
                (Part, Acc) -> [Part | Acc]
            end,
            [Volume],
            Rest
        )
    ).

-doc "Follow at most forty symbolic links without opening file contents or creating paths.".
-spec follow_workspace_links([binary(), ...], 0..40) ->
    {ok, [binary(), ...]} | {error, file:posix() | invalid_path}.
follow_workspace_links([Volume | Rest], Budget) ->
    follow_components(Rest, [Volume], Budget).

-doc "Resolve each link relative to its containing directory, including a dangling leaf.".
-spec follow_components([binary()], [binary(), ...], 0..40) ->
    {ok, [binary(), ...]} | {error, file:posix() | invalid_path}.
follow_components([], Prefix, _) ->
    {ok, lists:reverse(Prefix)};
follow_components([Part | Rest], Prefix, Budget) ->
    Current = [Part | Prefix],
    case file:read_link(filename:join(lists:reverse(Current))) of
        {ok, Link} when Budget > 0 ->
            Parent = filename:join(lists:reverse(Prefix)),
            Absolute = filename:split(filename:absname(Link, Parent)),
            follow_workspace_links(collapse_path(Absolute ++ Rest), Budget - 1);
        {ok, _} ->
            {error, invalid_path};
        {error, einval} ->
            follow_components(Rest, Current, Budget);
        {error, enoent} ->
            {ok, lists:reverse(Current, Rest)};
        {error, _} = Error ->
            Error
    end.

-doc "Return the validated root and its relative components for the shared FileStore resolver.".
-spec target_root([binary()], [binary(), ...]) ->
    {ok, #{root := binary(), path := binary(), relative := [binary()]}} | {error, invalid_path}.
target_root([], _) ->
    {error, invalid_path};
target_root([Root | Rest], Target) ->
    Components = filename:split(Root),
    case lists:prefix(Components, Target) of
        true ->
            {ok, #{
                root => Root,
                path => filename:join(Target),
                relative => lists:nthtail(length(Components), Target)
            }};
        false ->
            target_root(Rest, Target)
    end.

-doc "Run the selected file operation and publish complete bytes through the existing Body sink.".
-spec perform(member(), binary(), input(), settings(), context()) -> outcome().
perform(read, Path, #{view_range := Range, file_path := Name}, Settings, Context) ->
    read_tool(#{path => Path, name => Name}, Range, Settings, Context);
perform(write, Path, #{content := Bytes, file_path := Name}, Settings, Context) ->
    case
        commit(Path, Bytes, #{workspace => Settings, context => Context, replacing => undefined})
    of
        ok ->
            Count = integer_to_binary(length(unicode:characters_to_list(Bytes))),
            {ok, <<"wrote ", Count/binary, " bytes to ", Name/binary>>};
        {error, Reason} ->
            tool_error(write, Reason)
    end;
perform(edit, Path, Input, #{write_limit := Limit} = Settings, Context) ->
    case as_text(anthropic_file_store:read(Path, Limit), edit) of
        {ok, Bytes} ->
            edit(Path, Bytes, Input, #{
                workspace => Settings, context => Context, replacing => Bytes
            });
        {error, _} = Error ->
            Error
    end;
perform(glob, Path, #{pattern := Pattern}, _, Context) ->
    as_text(anthropic_file_search:glob(Path, Pattern, Context), glob);
perform(grep, Path, #{pattern := Pattern}, _, Context) ->
    as_text(anthropic_file_search:grep(Path, Pattern, Context), grep).

-doc "Select a base64 content block for recognized media, or return text with an optional line range.".
-spec read_tool(read_target(), [integer()] | null, settings(), context()) -> outcome().
read_tool(Target, [], Settings, Context) ->
    read_tool(Target, null, Settings, Context);
read_tool(_, Range, _, _) when is_list(Range), length(Range) =/= 2 ->
    {error, {tool_error, <<"read: view_range must be [start_line, end_line]">>}};
read_tool(#{path := Path} = Target, Range, #{read_limit := Limit} = Settings, Context) ->
    case detect_media(Path) of
        {ok, #{kind := _} = Media} when Range =:= null ->
            read_media(Path, Media, Settings);
        {ok, #{kind := _}} ->
            {error, {tool_error, <<"read: view_range is not supported for image/PDF files">>}};
        {ok, text} ->
            case Range of
                [Start, End] ->
                    read_text_range(
                        Target, #{start => Start, 'end' => End, max_bytes => Limit}, Context
                    );
                null ->
                    as_text(anthropic_file_store:read(Path, Limit), read)
            end;
        {error, Reason} ->
            tool_error(read, Reason)
    end.

-doc "Report a selected range limit using the caller's path and preserve the other read errors.".
-spec read_text_range(read_target(), anthropic_file_store:range(), context()) -> outcome().
read_text_range(#{path := Path, name := Name}, Range, Context) ->
    case anthropic_file_store:read_range(Path, Range, Context) of
        {error, file_limit} -> {error, {tool_error, range_limit_message(Name, Range)}};
        Result -> as_text(Result, read)
    end.

-doc "Distinguish a single line that cannot be narrowed from a range that can be reduced.".
-spec range_limit_message(binary(), anthropic_file_store:range()) -> binary().
range_limit_message(Name, #{start := Start, 'end' := End, max_bytes := Limit}) ->
    First = max(1, Start),
    Message =
        case End =:= First of
            true ->
                io_lib:format(
                    "read: line ~B of ~ts alone exceeds ~B-byte limit. "
                    "The read tool cannot return part of a line, so view_range cannot narrow this further.",
                    [First, Name, Limit]
                );
            false ->
                io_lib:format(
                    "read: view_range [~B, ~B] of ~ts exceeds ~B-byte limit. "
                    "Narrow the view_range to read a smaller portion.",
                    [Start, End, Name, Limit]
                )
        end,
    unicode:characters_to_binary(Message).

-doc "Inspect a short magic prefix only for the supported image and PDF filename extensions.".
-spec detect_media(binary()) -> {ok, media() | text} | {error, anthropic_file_store:error_reason()}.
detect_media(Path) ->
    Extension = string:lowercase(filename:extension(Path)),
    case
        lists:member(Extension, [
            <<".png">>, <<".jpg">>, <<".jpeg">>, <<".gif">>, <<".webp">>, <<".pdf">>
        ])
    of
        false ->
            {ok, text};
        true ->
            case anthropic_file_store:prefix(Path, 12) of
                {ok, Head} -> {ok, signature(Head)};
                {error, _} = Error -> Error
            end
    end.

-doc "Recognize supported media from its bytes rather than trusting the extension to identify a format.".
-spec signature(binary()) -> media() | text.
signature(<<137, "PNG\r\n", 26, "\n", _/binary>>) ->
    #{kind => image, mime => <<"image/png">>};
signature(<<255, 216, 255, _/binary>>) ->
    #{kind => image, mime => <<"image/jpeg">>};
signature(<<"GIF8", Version, "a", _/binary>>) when Version =:= $7; Version =:= $9 ->
    #{kind => image, mime => <<"image/gif">>};
signature(<<"RIFF", _:32, "WEBP", _/binary>>) ->
    #{kind => image, mime => <<"image/webp">>};
signature(<<"%PDF-", _/binary>>) ->
    #{kind => document, mime => <<"application/pdf">>};
signature(_) ->
    text.

-doc "Bound images by encoded size and PDF files by raw size before materializing their base64 data.".
-spec read_media(binary(), media(), settings()) -> outcome().
read_media(Path, #{kind := Kind, mime := Mime}, #{
    image_limit := Image, pdf_limit := Pdf, raw_limit := Explicit
}) ->
    MediaLimit =
        case Kind of
            image -> (Image div 4) * 3;
            document -> Pdf
        end,
    RawLimit = min(MediaLimit, Explicit),
    case RawLimit > 0 of
        true ->
            case anthropic_file_store:read(Path, RawLimit) of
                {ok, Bytes} ->
                    case signature(Bytes) of
                        #{kind := Kind, mime := Mime} ->
                            {ok, [
                                #{
                                    type => Kind,
                                    source => #{
                                        type => base64,
                                        media_type => Mime,
                                        data => base64:encode(Bytes)
                                    }
                                }
                            ]};
                        _ ->
                            tool_error(read, changed_media)
                    end;
                {error, Reason} ->
                    tool_error(read, Reason)
            end;
        false ->
            tool_error(read, file_limit)
    end.

-doc "Reject binary text with invalid UTF-8 rather than converting bytes to a different encoding.".
-spec as_text(
    {ok, binary()} | {error, anthropic_file_store:error_reason() | invalid_pattern | match_limit},
    read | edit | glob | grep
) -> {ok, binary()} | text_error().
as_text({ok, Bytes}, Name) ->
    case anthropic_file_store:utf8(Bytes) of
        true -> {ok, Bytes};
        false -> tool_error(Name, invalid_utf8)
    end;
as_text({error, Reason}, Name) ->
    tool_error(Name, Reason).

-doc "Count exact replacements and reject ambiguity before touching the file.".
-spec edit(binary(), binary(), input(), publication()) ->
    outcome().
edit(
    Path,
    Bytes,
    #{old_string := Old, new_string := New, file_path := Name, replace_all := All},
    Settings
) when
    Old =/= <<>>
->
    Count = length(binary:matches(Bytes, Old)),
    Edit = #{old => Old, new => New, name => Name, count => Count, all => All},
    replace_checked(Path, Bytes, Edit, Settings);
edit(_, _, _, _) ->
    {error, {tool_error, <<"edit: old_string must be nonempty">>}}.

-doc "Keep the original bytes when no match exists, when a match is ambiguous or when its result exceeds the bound.".
-spec replace_checked(
    binary(),
    binary(),
    #{
        old := nonempty_binary(),
        new := binary(),
        name := binary(),
        count := non_neg_integer(),
        all := boolean()
    },
    publication()
) -> {ok, <<_:64, _:_*8>>} | text_error().
replace_checked(_, _, #{name := Name, count := 0}, _) ->
    {error, {tool_error, <<"edit: old_string not found in ", Name/binary>>}};
replace_checked(_, _, #{name := Name, count := Count, all := false}, _) when Count > 1 ->
    N = integer_to_binary(Count),
    {error,
        {tool_error,
            <<"edit: old_string appears ", N/binary, " times in ", Name/binary,
                " (must be unique)">>}};
replace_checked(
    Path,
    Bytes,
    #{old := Old, new := New, name := Name, count := Count},
    #{workspace := #{write_limit := Limit}} = Context
) ->
    case byte_size(Bytes) + Count * (byte_size(New) - byte_size(Old)) =< Limit of
        true ->
            case commit(Path, binary:replace(Bytes, Old, New, [global]), Context) of
                ok ->
                    N = integer_to_binary(Count),
                    {ok, <<"edited ", Name/binary, " (", N/binary, " replacement(s))">>};
                {error, Reason} ->
                    tool_error(edit, Reason)
            end;
        false ->
            tool_error(edit, file_limit)
    end.

-doc "Publish a bounded UTF-8 file atomically and honor cancellation at the publication boundary.".
-spec commit(binary(), binary(), publication()) ->
    ok | {error, atom() | {publication, anthropic_body_sink:error_details()}}.
commit(Path, Bytes, #{workspace := #{write_limit := Limit}} = Context) when
    byte_size(Bytes) =< Limit
->
    case anthropic_file_store:utf8(Bytes) of
        true -> publish(Path, Bytes, Context);
        false -> {error, invalid_utf8}
    end;
commit(_, _, _) ->
    {error, file_limit}.

-doc "Use the attached Memory Store writer first. Borrowed local paths keep ordinary atomic publication.".
-spec publish(binary(), binary(), publication()) ->
    ok | {error, atom() | {publication, anthropic_body_sink:error_details()}}.
publish(Path, Bytes, #{
    workspace := #{writer := Writer} = Workspace,
    context := Context,
    replacing := Replacing
}) ->
    case Writer(#{path => Path, bytes => Bytes, replacing => Replacing}, Context) of
        unmanaged ->
            case resolve_target(Workspace, Path) of
                {ok, #{root := Root, relative := Parts}} ->
                    case anthropic_file_store:resolve(Root, Parts, #{parents => create}) of
                        {ok, Target} -> publish_local(Target, Bytes, Context);
                        {error, _} = Error -> Error
                    end;
                {error, _} = Error ->
                    Error
            end;
        Outcome ->
            Outcome
    end;
publish(Path, Bytes, #{context := Context}) ->
    publish_local(Path, Bytes, Context).

-doc "Publish local bytes through a temporary sibling and check cancellation before replacing the file.".
-spec publish_local(binary(), binary(), context()) ->
    ok | {error, {publication, anthropic_body_sink:error_details()}}.
publish_local(Path, Bytes, Context) ->
    case
        anthropic_body_sink:publish_bytes(Bytes, Path, #{
            overwrite => true, preserve_mode => true, before_publish => fun() -> check(Context) end
        })
    of
        {ok, _} -> ok;
        {error, {sink_error, Details}} -> {error, {publication, Details}}
    end.

-doc "Check the runner cancellation reference and its absolute deadline.".
-spec check(context()) -> ok | {error, cancelled | timeout}.
check(#{ref := Ref, deadline := Deadline}) ->
    anthropic_callback:check(Ref, Deadline).

-doc "Report a stable tool failure without leaking the absolute host file name.".
-spec tool_error(member(), atom() | {publication, anthropic_body_sink:error_details()}) ->
    outcome().
tool_error(Name, {publication, #{reason := Reason, cleanup := Cleanup}}) ->
    {error,
        {tool_error,
            iolist_to_binary(
                io_lib:format("~s: publication failed (~0p), cleanup ~0p", [Name, Reason, Cleanup])
            )}};
tool_error(Name, Reason) when is_atom(Reason) ->
    {error, {tool_error, <<(atom_to_binary(Name))/binary, ": ", (atom_to_binary(Reason))/binary>>}}.
