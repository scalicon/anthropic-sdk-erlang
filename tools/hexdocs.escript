#!/usr/bin/env escript
%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0
%% coding: utf-8

-mode(compile).

-define(CONFIG, "tools/hexdocs.config").
-define(REPO, "https://github.com/scalicon/anthropic-sdk-erlang").
-define(PACKAGE, "anthropic_sdk_erlang").

-type guide() :: {binary(), #{source := binary(), filename := binary()}}.
-type guides() :: [guide()].
-type guide_index() :: #{binary() => binary()}.
-type markdown() :: #{fence := binary(), used := #{binary() => true}}.
-type page() :: #{
    anchors := #{binary() => pos_integer()},
    links := [{binary(), binary()}],
    sources := [binary()]
}.
-type site() :: #{binary() => page()}.
-type check_context() :: #{
    guides := guides(), root := binary(), version := binary(), revision := binary()
}.
-type overrides() :: #{binary() => binary()}.

%% Dispatch preparation, verification and the checker regressions.
-spec main([string()]) -> ok.
main(Args) ->
    try run(Args) of
        ok -> ok
    catch
        throw:{hexdocs, Message} ->
            io:format(standard_error, "~ts~n", [Message]),
            halt(1)
    end.

%% Read the external ExDoc catalog and select the requested workflow.
-spec run([string()]) -> ok.
run(["--help"]) ->
    io:put_chars("Usage: escript tools/hexdocs.escript prepare|check|test-checker\n");
run(Args) ->
    {ok, Config} = file:consult(?CONFIG),
    Guides = [
        {Stage, maps:from_list(Options)}
     || {Stage, Options} <- proplists:get_value(extras, Config)
    ],
    Slugs = [Slug || {_, #{filename := Slug}} <- Guides],
    require(
        Guides =/= [] andalso length(Slugs) =:= length(lists:usort(Slugs)),
        "Invalid ExDoc guide catalog"
    ),
    Revision = source_revision(),
    case Args of
        ["prepare"] ->
            prepare(Guides, Revision);
        ["check"] ->
            verify(context(Guides, Revision), #{});
        ["test-checker"] ->
            controls(context(Guides, Revision));
        _ ->
            fail("Usage: escript tools/hexdocs.escript prepare|check|test-checker")
    end.

%% Use HEAD for previews and require a stable tag pointing at HEAD for releases.
-spec source_revision() -> binary().
source_revision() ->
    Head = git(["rev-parse", "--verify", "HEAD"]),
    case os:getenv("RELEASE_TAG", "") of
        "" ->
            Head;
        Tag ->
            require(
                re:run(Tag, "^(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)$", [
                    {capture, none}
                ]) =:= match,
                "Invalid release tag"
            ),
            require(
                git(["rev-parse", "--verify", "refs/tags/" ++ Tag ++ "^{commit}"]) =:= Head,
                "Release tag does not identify HEAD"
            ),
            list_to_binary(Tag)
    end.

%% Invoke Git directly so revision arguments never go through a shell.
-spec git([string()]) -> binary().
git(Args) ->
    Port = open_port({spawn_executable, os:find_executable("git")}, [
        binary, exit_status, stderr_to_stdout, {args, Args}
    ]),
    git_reply(Port, []).

%% Collect Git output and fail on a nonzero exit status.
-spec git_reply(port(), [binary()]) -> binary().
git_reply(Port, Output) ->
    receive
        {Port, {data, Data}} -> git_reply(Port, [Data | Output]);
        {Port, {exit_status, 0}} -> string:trim(iolist_to_binary(lists:reverse(Output)));
        {Port, {exit_status, _}} -> fail(lists:reverse(Output))
    end.

%% Stage guide copies and write the source-link pattern into the ExDoc config.
-spec prepare(guides(), binary()) -> ok.
prepare(Guides, Revision) ->
    Index = maps:from_list([{Source, Slug} || {_, #{source := Source, filename := Slug}} <- Guides]),
    ConfigPath = "_build/hexdocs.config",
    ok = filelib:ensure_dir(ConfigPath),
    ok = file:write_file(ConfigPath, [
        read(?CONFIG),
        "\n{source_url_pattern, <<\"",
        ?REPO,
        "/blob/",
        Revision,
        "/%{path}#L%{line}\">>}.\n"
    ]),
    lists:foreach(
        fun({Stage, #{source := Source}}) ->
            ok = filelib:ensure_dir(Stage),
            Raw = read(Source),
            Content =
                case filename:extension(Stage) of
                    <<".md">> -> render(Raw, Source, Index, Revision);
                    _ -> Raw
                end,
            ok = file:write_file(Stage, Content)
        end,
        Guides
    ).

%% Preserve source lines and add compatibility anchors only outside fenced code.
-spec render(binary(), binary(), guide_index(), binary()) -> iodata().
render(Raw, Source, Index, Revision) ->
    Lines = binary:split(Raw, <<"\n">>, [global]),
    {Rendered, _} = lists:mapfoldl(
        fun(Line, State) -> markdown_line(Line, State, Source, Index, Revision) end,
        #{fence => <<>>, used => #{}},
        Lines
    ),
    lists:join(<<"\n">>, Rendered).

%% Recognize opening and closing fences before considering inline markup.
-spec markdown_line(binary(), markdown(), binary(), guide_index(), binary()) ->
    {iodata(), markdown()}.
markdown_line(Line, #{fence := Fence} = State, Source, Index, Revision) ->
    Marker = re:run(Line, "^ {0,3}(`{3,}|~{3,})(.*)$", [{capture, [1, 2], binary}]),
    case {Fence, Marker} of
        {<<>>, {match, [Open, _]}} ->
            {Line, State#{fence := Open}};
        {<<>>, nomatch} ->
            guide_markup(Line, State, Source, Index, Revision);
        {_, {match, [Close, Tail]}} ->
            case starts(Close, Fence) andalso string:trim(Tail) =:= <<>> of
                true -> {Line, State#{fence := <<>>}};
                false -> {Line, State}
            end;
        {_, nomatch} ->
            {Line, State}
    end.

%% Prefix GitHub anchors and resolve Markdown links relative to the source guide.
-spec guide_markup(binary(), markdown(), binary(), guide_index(), binary()) ->
    {iodata(), markdown()}.
guide_markup(Line, #{used := Used} = State, Source, Index, Revision) ->
    Anchors = re:replace(
        Line,
        "<a\\s+(?:id|name)=\"([^\"]+)\"\\s*></a>",
        "<a id=\"gh-\\1\"></a>",
        [global, {return, binary}]
    ),
    Linked = re:replace(
        Anchors,
        "\\]\\(([^\\s()]+)\\)",
        fun(Whole, [Link]) -> guide_link(Whole, Link, Source, {Index, Revision}) end,
        [global, {return, binary}]
    ),
    case re:run(Line, "^ {0,3}#{1,6}[ \\t]+(.+?)\\s*$", [{capture, [1], binary}]) of
        {match, [Title]} ->
            Base = github_slug(Title),
            Anchor = free_anchor(Base, Base, 1, Used),
            {[<<"<a id=\"gh-">>, Anchor, <<"\"></a>\n\n">>, Linked], State#{
                used := Used#{Anchor => true}
            }};
        nomatch ->
            {Linked, State}
    end.

%% Convert ATX heading text into the GitHub-style slug used by the source links.
-spec github_slug(binary()) -> binary().
github_slug(Title) ->
    Trimmed = re:replace(Title, "[ \\t]+#+[ \\t]*$", "", [{return, binary}]),
    Labels = re:replace(Trimmed, "!?\\[([^\\]]+)\\]\\([^)]+\\)", "\\1", [global, {return, binary}]),
    Plain = re:replace(
        Labels,
        "(?<!\\w)([_*]{1,3})(\\S(?:.*?\\S)?)\\1(?!\\w)",
        "\\2",
        [global, unicode, {return, binary}]
    ),
    Text = entities(re:replace(Plain, "<[^>]+>", "", [global, {return, binary}])),
    Lower = string:lowercase(string:trim(Text)),
    re:replace(
        binary:replace(Lower, <<" ">>, <<"-">>, [global]),
        "[^\\p{L}\\p{N}_-]",
        "",
        [global, unicode, {return, binary}]
    ).

%% Allocate the first unused heading slug, following GitHub duplicate suffixes.
-spec free_anchor(binary(), binary(), pos_integer(), #{binary() => true}) -> binary().
free_anchor(Base, Candidate, Next, Used) ->
    case maps:is_key(Candidate, Used) of
        true ->
            free_anchor(
                Base, <<Base/binary, "-", (integer_to_binary(Next))/binary>>, Next + 1, Used
            );
        false ->
            Candidate
    end.

%% Translate local guide links and leave external links and assets intact.
-spec guide_link(binary(), binary(), binary(), {guide_index(), binary()}) -> iodata().
guide_link(Whole, Link, Source, {Index, Revision}) ->
    Uri = uri_string:parse(Link),
    case Uri of
        #{scheme := _} ->
            Whole;
        #{host := _} ->
            Whole;
        #{query := _} ->
            Whole;
        #{path := Path} ->
            Destination = resolve_path(Source, Path),
            Chapter =
                case Destination of
                    <<"docs">> -> <<"docs/README.md">>;
                    _ -> Destination
                end,
            Fragment = maps:get(fragment, Uri, <<>>),
            case {Path, Fragment, maps:find(Chapter, Index), filelib:is_dir(Destination)} of
                {<<>>, <<>>, _, _} ->
                    Whole;
                {<<>>, _, _, _} ->
                    [<<"](#gh-">>, Fragment, <<")">>];
                {_, _, {ok, Slug}, _} ->
                    [<<"](">>, Slug, <<".html">>, fragment(Fragment), <<")">>];
                {_, _, error, true} ->
                    [<<"](">>, ?REPO, "/tree/", Revision, $/, Destination, <<")">>];
                _ ->
                    Whole
            end;
        _ ->
            Whole
    end.

%% Prefix nonempty guide fragments with the generated compatibility namespace.
-spec fragment(binary()) -> binary().
fragment(<<>>) -> <<>>;
fragment(Value) -> <<"#gh-", Value/binary>>.

%% Resolve and normalize a relative URL path without permitting root escapes.
-spec resolve_path(binary(), binary()) -> binary().
resolve_path(Source, Path) ->
    Decoded = uri_string:percent_decode(Path),
    case Decoded of
        <<"/", _/binary>> ->
            Decoded;
        _ ->
            Components = binary:split(
                <<(filename:dirname(Source))/binary, "/", Decoded/binary>>, <<"/">>, [global]
            ),
            iolist_to_binary(
                lists:join($/, lists:reverse(lists:foldl(fun path_part/2, [], Components)))
            )
    end.

%% Collapse dot segments while retaining any parent directory escape.
-spec path_part(binary(), [binary()]) -> [binary()].
path_part(<<>>, Acc) -> Acc;
path_part(<<".">>, Acc) -> Acc;
path_part(<<"..">>, [Previous | Rest]) when Previous =/= <<"..">> -> Rest;
path_part(Part, Acc) -> [Part | Acc].

%% Decode the HTML entities used in ExDoc attributes and guide headings.
-spec entities(binary()) -> binary().
entities(Text) ->
    re:replace(
        Text,
        "&(#x[0-9a-fA-F]+|#[0-9]+|amp|lt|gt|quot|apos|nbsp);",
        fun(_, [Name]) -> entity(Name) end,
        [global, {return, binary}]
    ).

%% Map a recognized entity to its Unicode character.
-spec entity(binary()) -> binary().
entity(<<"#x", Hex/binary>>) -> unicode:characters_to_binary([binary_to_integer(Hex, 16)]);
entity(<<"#", Decimal/binary>>) -> unicode:characters_to_binary([binary_to_integer(Decimal)]);
entity(<<"amp">>) -> <<"&">>;
entity(<<"lt">>) -> <<"<">>;
entity(<<"gt">>) -> <<">">>;
entity(<<"quot">>) -> <<"\"">>;
entity(<<"apos">>) -> <<"'">>;
entity(<<"nbsp">>) -> <<160/utf8>>.

%% Read the exact version from the compiled OTP application.
-spec context(guides(), binary()) -> check_context().
context(Guides, Revision) ->
    {ok, [{application, anthropic, Metadata}]} =
        file:consult("_build/default/lib/anthropic/ebin/anthropic.app"),
    #{
        guides => Guides,
        revision => Revision,
        version => iolist_to_binary(proplists:get_value(vsn, Metadata)),
        root => <<"doc">>
    }.

%% Verify the generated site, optionally substituting inputs for negative controls.
-spec verify(check_context(), overrides()) -> ok.
verify(#{guides := Guides, root := Root, version := Version, revision := Revision}, Overrides) ->
    Files = filelib:fold_files(Root, "\\.html$", true, fun(File, Acc) -> [File | Acc] end, []),
    PrefixSize = byte_size(Root) + 1,
    Pages = maps:from_list([
        {Name, page(site_file(Root, Name, Overrides))}
     || <<_:PrefixSize/binary, Name/binary>> <- Files
    ]),
    Required = [
        <<"index.html">>,
        <<"documentation.html">>,
        <<"api-reference.html">>,
        <<"anthropic_client.html">>
    ],
    lists:foreach(
        fun(Name) -> require(maps:is_key(Name, Pages), ["Missing generated page: ", Name]) end,
        Required
    ),
    unique_file(Root, <<"dist/search_data-*.js">>),
    require(
        filelib:is_regular(filename:join(Root, <<"assets/deferred-tool-runner.gif">>)),
        "Missing examples GIF"
    ),
    verify_sidebar(
        Guides,
        Pages,
        sidebar(site_file(Root, unique_file(Root, <<"dist/sidebar_items-*.js">>), Overrides))
    ),
    verify_client(maps:get(<<"anthropic_client.html">>, Pages), Version, Revision),
    check_overview(maps:get(<<"documentation.html">>, Pages)),
    Checked = maps:fold(
        fun(Name, Page, Count) -> Count + verify_page(Name, Page, Pages, Root, Revision) end,
        0,
        Pages
    ),
    io:format(
        "Verified ~B HTML pages, ~B guides and ~B local references~n",
        [map_size(Pages), length(Guides), Checked]
    ).

%% Extract only opening tags from ExDoc output using OTP re; no DOM is needed.
%% Skip comments and raw-text element bodies, retaining their opening tags.
-spec page(binary()) -> page().
page(Html) ->
    Pattern =
        <<"<!--.*?-->|<(script|style|textarea|title)\\b(", (tag_tail())/binary,
            ")>.*?</\\1\\s*>|<([a-z][a-z0-9:-]*)(\\s", (tag_tail())/binary, "|/?)>">>,
    Options = [global, dotall, caseless, {capture, [1, 2, 3, 4], binary}],
    Empty = #{anchors => #{}, links => [], sources => []},
    case re:run(Html, Pattern, Options) of
        {match, Tags} -> lists:foldl(fun collect_tag/2, Empty, Tags);
        nomatch -> Empty
    end.

%% Match attribute lists without treating a quoted greater-than sign as a terminator.
-spec tag_tail() -> binary().
tag_tail() -> <<"(?:[^<>\"']|\"[^\"]*\"|'[^']*')*">>.

%% Collect identifiers, href/src attributes and generated View Source links.
-spec collect_tag([binary()], page()) -> page().
collect_tag([<<>>, _, <<>>, _], Page) -> Page;
collect_tag([<<>>, _, Tag, Raw], Page) -> collect_attributes(Tag, Raw, Page);
collect_tag([Tag, Raw, _, _], Page) -> collect_attributes(Tag, Raw, Page).

%% Count an identifier only once when an anchor has equal id and name attributes.
-spec collect_attributes(binary(), binary(), page()) -> page().
collect_attributes(Tag0, Raw, #{anchors := Anchors, links := Links, sources := Sources}) ->
    Tag = string:lowercase(Tag0),
    Pattern = "([^\\s=<>/\"']+)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s<>]+))",
    Attrs =
        case re:run(Raw, Pattern, [global, {capture, [1, 2, 3, 4], binary}]) of
            {match, Matches} ->
                maps:from_list([
                    {string:lowercase(Key), entities(<<Double/binary, Single/binary, Bare/binary>>)}
                 || [Key, Double, Single, Bare] <- Matches
                ]);
            nomatch ->
                #{}
        end,
    Keys =
        case Tag of
            <<"a">> -> [<<"id">>, <<"name">>];
            _ -> [<<"id">>]
        end,
    Ids = lists:usort(maps:values(maps:with(Keys, Attrs))),
    Counts = lists:foldl(
        fun(Id, Acc) -> maps:update_with(Id, fun(N) -> N + 1 end, 1, Acc) end, Anchors, Ids
    ),
    Targets = [{Tag, Link} || Link <- maps:values(maps:with([<<"href">>, <<"src">>], Attrs))],
    NewSources =
        case Attrs of
            #{<<"title">> := <<"View Source">>, <<"href">> := Source} when Tag =:= <<"a">> ->
                [Source | Sources];
            _ ->
                Sources
        end,
    #{anchors => Counts, links => Targets ++ Links, sources => NewSources}.

%% Confirm the entire sidebar catalog, group order, final labels and module pages.
-spec verify_sidebar(guides(), site(), json:decode_value()) -> ok.
verify_sidebar(Guides, Pages, #{<<"extras">> := Extras, <<"modules">> := Modules}) ->
    Ids = [maps:get(<<"id">>, Entry) || Entry <- Extras],
    Expected = [<<"api-reference">> | [Slug || {_, #{filename := Slug}} <- Guides]],
    require(Ids =:= Expected, "Incorrect HexDocs sidebar guide order"),
    require(
        lists:any(
            fun(#{<<"id">> := Id, <<"title">> := Title, <<"group">> := Group}) ->
                {Id, Title, Group} =:= {<<"release-notes">>, <<"Release notes">>, <<"Project">>}
            end,
            Extras
        ),
        "Missing Release notes in the HexDocs Project group"
    ),
    ExpectedTitles = [<<"SDK API reference">>, <<"Python → Erlang mapping"/utf8>>],
    require(
        [maps:get(<<"title">>, Entry) || Entry <- lists:nthtail(length(Extras) - 2, Extras)] =:=
            ExpectedTitles,
        "Incorrect final HexDocs sidebar entries"
    ),
    Groups = lists:uniq([Group || #{<<"group">> := Group} <- Extras, Group =/= <<>>]),
    require(
        Groups =:=
            [
                <<"Documentation">>,
                <<"First steps">>,
                <<"Building with Claude">>,
                <<"Model capabilities">>,
                <<"Tools">>,
                <<"Tool infrastructure">>,
                <<"Context management">>,
                <<"Working with files">>,
                <<"Skills">>,
                <<"MCP">>,
                <<"OpenTelemetry">>,
                <<"Claude on cloud platforms">>,
                <<"Managed Agents">>,
                <<"Native SDK reference">>,
                <<"Examples">>,
                <<"Project">>,
                <<"Reference">>
            ],
        "Incorrect HexDocs sidebar group order"
    ),
    lists:foreach(
        fun(Id) ->
            require(maps:is_key(<<Id/binary, ".html">>, Pages), ["Missing generated page: ", Id])
        end,
        Ids ++ [maps:get(<<"id">>, Module) || Module <- Modules]
    ).

%% Parse the JSON value in ExDoc's sidebarNodes JavaScript assignment.
-spec sidebar(binary()) -> json:decode_value().
sidebar(<<"sidebarNodes=", Data/binary>>) ->
    {Value, ok, Tail} = json:decode(Data, ok, #{}),
    require(lists:member(string:trim(Tail), [<<>>, <<";">>]), "Unexpected sidebar data suffix"),
    Value.

%% Verify the main API anchors and both versioned Hex footer links.
-spec verify_client(page(), binary(), binary()) -> ok.
verify_client(#{anchors := Anchors, links := Links, sources := Sources}, Version, Revision) ->
    require(
        lists:all(fun(Id) -> maps:is_key(Id, Anchors) end, [
            <<"new/0">>, <<"new/1">>, <<"t:opts/0">>
        ]),
        "Missing Client function or public type in generated reference"
    ),
    Package = <<?PACKAGE, "/", Version/binary>>,
    Expected = lists:sort([
        <<"https://hex.pm/packages/", Package/binary>>,
        <<"https://preview.hex.pm/preview/", Package/binary>>
    ]),
    Actual = lists:usort([
        Link
     || {_, Link} <- Links,
        starts(Link, <<"https://hex.pm/packages/">>) orelse
            starts(Link, <<"https://preview.hex.pm/preview/">>)
    ]),
    require(Actual =:= Expected, "Incorrect HexDocs package or version links"),
    Prefix = <<?REPO, "/blob/", Revision/binary, "/src/client/anthropic_client.erl#L">>,
    require(
        lists:any(fun(Link) -> starts(Link, Prefix) end, Sources), "Missing Client source link"
    ).

%% Confirm that similarly named guides resolve to their exact intended pages.
-spec check_overview(page()) -> ok.
check_overview(#{links := Links}) ->
    Targets = [Link || {_, Link} <- Links],
    require(
        lists:all(fun(Link) -> lists:member(Link, Targets) end, [
            <<"building-with-claude-overview.html">>,
            <<"tools-overview.html#gh-how-tool-use-works">>,
            <<"model-capabilities-streaming.html">>,
            <<"reference-streaming.html">>
        ]),
        "Documentation index points to the wrong thematic guide"
    ).

%% Verify unique IDs and all local and source links on one generated page.
-spec verify_page(binary(), page(), site(), binary(), binary()) -> non_neg_integer().
verify_page(Name, #{anchors := Anchors, links := Links, sources := Sources}, Pages, Root, Revision) ->
    maps:foreach(
        fun(Id, Count) -> require(Count =:= 1, [Name, ": duplicate identifier ", Id]) end,
        Anchors
    ),
    lists:foreach(fun(Link) -> verify_source(Name, Link, Revision) end, Sources),
    lists:sum([verify_link(Name, Link, Pages, Root) || Link <- Links]).

%% Require View Source to identify an existing repository path at the selected ref.
-spec verify_source(binary(), binary(), binary()) -> ok.
verify_source(<<"api-reference.html">>, <<?REPO>>, _) ->
    ok;
verify_source(Name, Link, Revision) ->
    Prefix = <<?REPO, "/blob/", Revision/binary, "/">>,
    case Link of
        <<Prefix:(byte_size(Prefix))/binary, Suffix/binary>> ->
            #{path := Path} = uri_string:parse(Suffix),
            require(filelib:is_regular(uri_string:percent_decode(Path)), [
                Name, ": missing repository source ", Path
            ]);
        _ ->
            fail([Name, ": incorrect source ref in ", Link])
    end.

%% Count each checked local resource; external links and hosting config are excluded.
-spec verify_link(binary(), {binary(), binary()}, site(), binary()) -> 0 | 1.
verify_link(Name, {Tag, Link}, Pages, Root) ->
    case uri_string:parse(Link) of
        #{scheme := _} ->
            0;
        #{host := _} ->
            0;
        #{path := Path} = Uri ->
            Target =
                case Path of
                    <<>> -> Name;
                    _ -> resolve_path(Name, Path)
                end,
            File = filename:join(Root, Target),
            Exists = filelib:is_regular(File),
            % HexDocs hosting supplies this optional site configuration script.
            case {Tag, Path, Target, Exists} of
                {<<"script">>, <<"docs_config.js">>, <<"docs_config.js">>, false} ->
                    0;
                _ ->
                    require(
                        Exists andalso not starts(Target, <<"../">>) andalso
                            not starts(Target, <<"/">>),
                        [Name, ": missing local file ", Link]
                    ),
                    verify_fragment(
                        Name, Link, maps:find(Target, Pages), maps:get(fragment, Uri, <<>>)
                    ),
                    1
            end;
        _ ->
            fail([Name, ": malformed link ", Link])
    end.

%% Verify nonempty fragments on generated HTML pages.
-spec verify_fragment(binary(), binary(), {ok, page()} | error, binary()) -> ok.
verify_fragment(Name, Link, {ok, #{anchors := Anchors}}, Fragment) when Fragment =/= <<>> ->
    require(maps:is_key(uri_string:percent_decode(Fragment), Anchors), [
        Name, ": missing fragment ", Link
    ]);
verify_fragment(_, _, _, _) ->
    ok.

%% Reject targeted corruptions without modifying the generated files.
-spec controls(check_context()) -> ok.
controls(#{root := Root} = Context) ->
    Client = <<"anthropic_client.html">>,
    Html = site_file(Root, Client, #{}),
    Sidebar = unique_file(Root, <<"dist/sidebar_items-*.js">>),
    Data = #{<<"extras">> := Entries} = sidebar(site_file(Root, Sidebar, #{})),
    {First, Last} = lists:split(length(Entries) - 2, Entries),
    Swapped = Data#{<<"extras">> := First ++ lists:reverse(Last)},
    Cases = [
        {Client, <<Html/binary, "<a href=\"missing.html\">broken</a>">>,
            <<"missing local file missing.html">>},
        {Client, <<Html/binary, "<a href=\"#missing-fragment\">broken</a>">>,
            <<"missing fragment #missing-fragment">>},
        {Client, binary:replace(Html, <<"/packages/", ?PACKAGE, "/">>, <<"/packages/anthropic/">>),
            <<"Incorrect HexDocs package">>},
        {Client, <<Html/binary, "<div id=\"new/0\"></div>">>, <<"duplicate identifier new/0">>},
        {Sidebar, iolist_to_binary(["sidebarNodes=", json:encode(Swapped)]),
            <<"Incorrect HexDocs sidebar guide order">>}
    ],
    lists:foreach(fun(Control) -> reject_control(Context, Control) end, Cases).

%% Require each corrupted input to fail for its intended reason.
-spec reject_control(check_context(), {binary(), binary(), binary()}) -> ok.
reject_control(Context, {File, Changed, Expected}) ->
    Result =
        try verify(Context, #{File => Changed}) of
            ok -> accepted
        catch
            throw:{hexdocs, Reason} -> {rejected, Reason}
        end,
    case Result of
        accepted ->
            fail(["Checker accepted negative control: ", Expected]);
        {rejected, Diagnostic} ->
            require(binary:match(Diagnostic, Expected) =/= nomatch, [
                "Unexpected negative-control result: ", Diagnostic
            ]),
            io:format("Rejected negative control: ~ts~n", [Expected])
    end.

%% Return a single artifact named by a wildcard relative to the site root.
-spec unique_file(binary(), binary()) -> binary().
unique_file(Root, Pattern) ->
    case filelib:wildcard(binary_to_list(Pattern), binary_to_list(Root)) of
        [Name] -> list_to_binary(Name);
        _ -> fail(["Expected one HexDocs file matching ", Pattern])
    end.

%% Use an in-memory replacement when a negative control targets this file.
-spec site_file(binary(), binary(), overrides()) -> binary().
site_file(Root, Name, Overrides) ->
    case maps:find(Name, Overrides) of
        {ok, Data} -> Data;
        error -> read(filename:join(Root, Name))
    end.

%% Read a required file or report its path and I/O error.
-spec read(file:name_all()) -> binary().
read(Path) ->
    case file:read_file(Path) of
        {ok, Data} -> Data;
        {error, Reason} -> fail(io_lib:format("Cannot read ~ts: ~p", [Path, Reason]))
    end.

%% Match a binary prefix without transcoding the URL.
-spec starts(binary(), binary()) -> boolean().
starts(Value, Prefix) ->
    case Value of
        <<Prefix:(byte_size(Prefix))/binary, _/binary>> -> true;
        _ -> false
    end.

%% Report a failed verification condition with its diagnostic.
-spec require(boolean(), iodata()) -> ok.
require(true, _) -> ok;
require(false, Message) -> fail(Message).

%% Raise a tool error that the entry point can print without a stack trace.
-spec fail(iodata()) -> no_return().
fail(Message) -> throw({hexdocs, iolist_to_binary(Message)}).
