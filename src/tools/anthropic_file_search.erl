%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_file_search).

-include_lib("kernel/include/file.hrl").

-moduledoc false.

-export([glob/3, grep/3]).

-define(ENTRY_LIMIT, 50000).
-define(GLOB_LIMIT, 200).
-define(LINE_LIMIT, 2000).
-define(OUTPUT_LIMIT, 102400).

-type context() :: anthropic_tool:context().
-type failure() :: {error, anthropic_file_store:error_reason() | invalid_pattern | match_limit}.
-type glob_part() :: recursive | re:mp().
-type output() :: #{remaining := non_neg_integer(), lines := [binary()], truncated := boolean()}.
-type active_output() :: #{remaining := non_neg_integer(), lines := [binary()], truncated := false}.
-type scan_error() :: {error, cancelled | match_limit | timeout}.
-type cursor() :: #{line := pos_integer(), prefix := binary() | skipped}.
-type matcher() :: #{path := binary(), regex := re:mp(), context := context()}.

-doc "Return paths matching a relative glob under a link-free search root, newest first.".
-spec glob(binary(), binary(), context()) -> {ok, binary()} | failure().
glob(Root, Pattern, Context) ->
    case glob_parts(Pattern) of
        {ok, #{parts := Parts, directories := Directories}} ->
            case
                anthropic_file_store:entries(
                    Root, #{max_entries => ?ENTRY_LIMIT, skip_dirs => []}, Context
                )
            of
                {ok, Entries} ->
                    Hits = [
                        Entry
                     || #{relative := Relative, type := Type} = Entry <- Entries,
                        not Directories orelse Type =:= directory,
                        glob_matches(Parts, Relative)
                    ],
                    Sorted = lists:sort(fun newest/2, add_search_root(Root, Parts, Hits)),
                    {ok, lines([Path || #{path := Path} <- lists:sublist(Sorted, ?GLOB_LIMIT)])};
                {error, _} = Error ->
                    Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Compile each relative pattern component, treating a whole ** component as recursive.".
-spec glob_parts(binary()) ->
    {ok, #{parts := [glob_part()], directories := boolean()}} | {error, invalid_pattern}.
glob_parts(<<"/", _/binary>>) ->
    {error, invalid_pattern};
glob_parts(Pattern) when byte_size(Pattern) > 0, byte_size(Pattern) =< 4096 ->
    Components = binary:split(Pattern, <<"/">>, [global]),
    Parts = [Part || Part <- Components, Part =/= <<>>, Part =/= <<".">>],
    case length(Components) =< 128 of
        true ->
            case compile_parts(Parts, []) of
                {ok, Compiled} ->
                    Directories =
                        binary:last(Pattern) =:= $/ orelse lists:last(Components) =:= <<".">> orelse
                            (Parts =/= [] andalso lists:last(Parts) =:= <<"**">>),
                    {ok, #{parts => Compiled, directories => Directories}};
                {error, _} = Error ->
                    Error
            end;
        false ->
            {error, invalid_pattern}
    end;
glob_parts(_) ->
    {error, invalid_pattern}.

-doc "Include the starting directory when the pattern matches zero relative components.".
-spec add_search_root(binary(), [glob_part()], [anthropic_file_store:entry()]) ->
    [anthropic_file_store:entry()].
add_search_root(Root, Parts, Hits) ->
    case glob_matches(Parts, []) of
        true ->
            case file:read_link_info(Root) of
                {ok, #file_info{type = directory, mtime = Modified}} ->
                    [
                        #{path => Root, relative => [], type => directory, modified => Modified}
                        | Hits
                    ];
                _ ->
                    Hits
            end;
        false ->
            Hits
    end.

-doc "Reject absolute and parent components and compile bounded per-name wildcard expressions.".
-spec compile_parts([binary()], [glob_part()]) -> {ok, [glob_part()]} | {error, invalid_pattern}.
compile_parts([], Acc) ->
    {ok, lists:reverse(Acc)};
compile_parts([<<>> | _], _) ->
    {error, invalid_pattern};
compile_parts([<<"..">> | _], _) ->
    {error, invalid_pattern};
compile_parts([<<"**">> | Rest], [recursive | _] = Acc) ->
    compile_parts(Rest, Acc);
compile_parts([<<"**">> | Rest], Acc) ->
    compile_parts(Rest, [recursive | Acc]);
compile_parts([Part | Rest], Acc) ->
    Expression = iolist_to_binary([<<"\\A">>, glob_expression(Part), <<"\\z">>]),
    case re:compile(Expression, [unicode, dotall]) of
        {ok, Regex} -> compile_parts(Rest, [Regex | Acc]);
        {error, _} -> {error, invalid_pattern}
    end.

-doc "Translate wildcard, single-character and bracket patterns without interpreting literal regexp operators.".
-spec glob_expression(binary()) -> [binary() | byte()].
glob_expression(<<>>) ->
    [];
glob_expression(<<$*, Rest/binary>>) ->
    [<<".*">> | glob_expression(Rest)];
glob_expression(<<$?, Rest/binary>>) ->
    [<<".">> | glob_expression(Rest)];
glob_expression(<<$[, Rest/binary>>) ->
    case binary:split(Rest, <<"]">>) of
        [Class, Tail] when Class =/= <<>> ->
            [<<"[">>, glob_class(Class), <<"]">> | glob_expression(Tail)];
        _ ->
            [<<"\\[">> | glob_expression(Rest)]
    end;
glob_expression(<<Byte, Rest/binary>>) ->
    case lists:member(Byte, "\\.^$|(){}]+") of
        true -> [<<$\\, Byte>> | glob_expression(Rest)];
        false -> [Byte | glob_expression(Rest)]
    end.

-doc "Handle bracket-class negation without letting a literal backslash escape the closing bracket.".
-spec glob_class(binary()) -> binary().
glob_class(<<$!, Rest/binary>>) ->
    <<$^, (binary:replace(Rest, <<"\\">>, <<"\\\\">>, [global]))/binary>>;
glob_class(Class) ->
    binary:replace(Class, <<"\\">>, <<"\\\\">>, [global]).

-doc "Match path segments using a set of pattern suffixes so recursive wildcards never backtrack exponentially.".
-spec glob_matches([glob_part()], [binary()]) -> boolean().
glob_matches(Parts, Names) ->
    Reachable = lists:foldl(fun match_component/2, expand_recursive([Parts]), Names),
    lists:member([], Reachable).

-doc "Advance the reachable glob states by one real path component.".
-spec match_component(binary(), [[glob_part()]]) -> [[glob_part()]].
match_component(Name, Reachable) ->
    Next = lists:flatmap(
        fun
            ([recursive | _] = Suffix) ->
                [Suffix];
            ([Regex | Rest]) ->
                case regex_match(Name, Regex) of
                    match -> [Rest];
                    _ -> []
                end;
            ([]) ->
                []
        end,
        Reachable
    ),
    expand_recursive(Next).

-doc "Include the state reached when each recursive pattern matches zero directories.".
-spec expand_recursive([[glob_part()]]) -> [[glob_part()]].
expand_recursive(States) ->
    lists:usort(
        lists:flatmap(
            fun
                ([recursive | Rest] = State) -> [State, Rest];
                (State) -> [State]
            end,
            States
        )
    ).

-doc "Order newer entries first and break equal timestamp ties by their path.".
-spec newest(anthropic_file_store:entry(), anthropic_file_store:entry()) -> boolean().
newest(#{modified := Time, path := A}, #{modified := Time, path := B}) -> A =< B;
newest(#{modified := A}, #{modified := B}) -> A > B.

-doc "Search regular text files with native bounded regular expressions and a capped result.".
-spec grep(binary(), binary(), context()) -> {ok, binary()} | failure().
grep(Root, Pattern, Context) when byte_size(Pattern) =< 4096 ->
    case re:compile(Pattern, [unicode]) of
        {ok, Regex} ->
            case
                anthropic_file_store:entries(
                    Root,
                    #{max_entries => ?ENTRY_LIMIT, skip_dirs => [<<".git">>, <<"node_modules">>]},
                    Context
                )
            of
                {ok, Entries} ->
                    Search = #{regex => Regex, context => Context},
                    SearchOutput = #{remaining => ?OUTPUT_LIMIT, lines => [], truncated => false},
                    case grep_entries(Entries, Search, SearchOutput) of
                        {ok, #{lines := Hits}} -> {ok, lines(lists:reverse(Hits))};
                        {error, _} = Error -> Error
                    end;
                {error, _} = Error ->
                    Error
            end;
        {error, _} ->
            {error, invalid_pattern}
    end;
grep(_, _, _) ->
    {error, invalid_pattern}.

-doc "Scan regular files sequentially and skip binary files and files that disappeared.".
-spec grep_entries(
    [anthropic_file_store:entry()], #{regex := re:mp(), context := context()}, output()
) ->
    {ok, output()} | failure().
grep_entries([], _, Output) ->
    {ok, Output};
grep_entries(_, _, #{truncated := true} = Output) ->
    {ok, Output};
grep_entries([#{type := regular, path := Path} | Rest], Search, Output) ->
    case grep_file(Search#{path => Path}, Output) of
        {ok, Next} -> grep_entries(Rest, Search, Next);
        {error, _} = Error -> Error
    end;
grep_entries([_ | Rest], Search, Output) ->
    grep_entries(Rest, Search, Output).

-doc "Check the first 512 bytes for a NUL before opening an entry for text scanning.".
-spec grep_file(matcher(), active_output()) -> {ok, output()} | scan_error().
grep_file(#{path := Path} = Search, Output) ->
    case anthropic_file_store:prefix(Path, 512) of
        {ok, Header} ->
            case binary:match(Header, <<0>>) of
                nomatch -> grep_open(Search, Output);
                _ -> {ok, Output}
            end;
        {error, _} ->
            {ok, Output}
    end.

-doc "Close each per-file descriptor independently even after cancellation or regexp failure.".
-spec grep_open(matcher(), active_output()) -> {ok, output()} | scan_error().
grep_open(#{path := Path} = Search, Output) ->
    case file:open(Path, [raw, binary, read]) of
        {ok, Device} ->
            try
                grep_read(Device, Search, #{line => 1, prefix => <<>>}, Output)
            after
                _ = file:close(Device)
            end;
        {error, _} ->
            {ok, Output}
    end.

-doc "Read fixed-sized chunks, stopping on cancellation, deadline or result truncation.".
-spec grep_read(file:io_device(), matcher(), cursor(), output()) -> {ok, output()} | failure().
grep_read(_, _, _, #{truncated := true} = Output) ->
    {ok, Output};
grep_read(Device, #{context := #{ref := Ref, deadline := Deadline}} = Search, Cursor, Output) ->
    case anthropic_callback:check(Ref, Deadline) of
        ok ->
            case file:read(Device, 65536) of
                eof ->
                    case Cursor of
                        #{prefix := <<>>} -> {ok, Output};
                        _ -> grep_line(Search, Cursor, Output)
                    end;
                {ok, Bytes} ->
                    case grep_chunk(Bytes, Search, Cursor, Output) of
                        {ok, Next, Collected} -> grep_read(Device, Search, Next, Collected);
                        {error, _} = Error -> Error
                    end;
                {error, _} ->
                    {ok, Output}
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Accumulate only short incomplete lines and preserve one-based line numbers across chunks.".
-spec grep_chunk(binary(), matcher(), cursor(), output()) -> {ok, cursor(), output()} | failure().
grep_chunk(<<>>, _, Cursor, Output) ->
    {ok, Cursor, Output};
grep_chunk(_, _, Cursor, #{truncated := true} = Output) ->
    {ok, Cursor, Output};
grep_chunk(Bytes, Search, #{prefix := Prefix, line := Line} = Cursor, Output) ->
    case binary:split(Bytes, <<"\n">>) of
        [Tail] ->
            {ok, Cursor#{prefix := extend(Prefix, Tail)}, Output};
        [Complete, Rest] ->
            case grep_line(Search, Cursor#{prefix := extend(Prefix, Complete)}, Output) of
                {ok, Next} -> grep_chunk(Rest, Search, #{line => Line + 1, prefix => <<>>}, Next);
                {error, _} = Error -> Error
            end
    end.

-doc "Discard oversized lines before materializing or matching them.".
-spec extend(binary() | skipped, binary()) -> binary() | skipped.
extend(Prefix, Tail) when is_binary(Prefix), byte_size(Prefix) + byte_size(Tail) =< ?LINE_LIMIT ->
    <<Prefix/binary, Tail/binary>>;
extend(_, _) ->
    skipped.

-doc "Run a bounded match over valid UTF-8 and emit the path, line number and matching text.".
-spec grep_line(matcher(), cursor(), active_output()) -> {ok, output()} | {error, match_limit}.
grep_line(_, #{prefix := skipped}, Output) ->
    {ok, Output};
grep_line(#{path := Path, regex := Regex}, #{prefix := Prefix, line := Line}, Output) ->
    case anthropic_file_store:utf8(Prefix) of
        true ->
            Text = string:trim(Prefix, trailing, "\r"),
            case regex_match(Text, Regex) of
                match -> {ok, grep_hit(Path, Line, Text, Output)};
                nomatch -> {ok, Output};
                {error, _} -> {error, match_limit}
            end;
        false ->
            {ok, Output}
    end.

-doc "Limit regular-expression work independently of the outer runner deadline.".
-spec regex_match(binary(), re:mp()) -> match | nomatch | {error, term()}.
regex_match(Bytes, Regex) ->
    re:run(Bytes, Regex, [
        {capture, none}, report_errors, {match_limit, 10000}, {match_limit_recursion, 1000}
    ]).

-doc "Account exact retained bytes and add one explicit marker when the output budget is exhausted.".
-spec grep_hit(binary(), pos_integer(), binary(), output()) -> output().
grep_hit(Path, Line, Text, #{remaining := Remaining, lines := Hits} = Output) ->
    N = integer_to_binary(Line),
    Cost = byte_size(Path) + byte_size(N) + byte_size(Text) + 3,
    case Cost =< Remaining of
        true ->
            Output#{
                remaining := Remaining - Cost,
                lines := [<<Path/binary, $:, N/binary, $:, Text/binary>> | Hits]
            };
        false ->
            Output#{truncated := true, lines := [<<"[output truncated at 102400 bytes]">> | Hits]}
    end.

-doc "Use the shared no-match literal or join the selected results in their observed order.".
-spec lines([binary()]) -> binary().
lines([]) -> <<"no matches">>;
lines(Values) -> iolist_to_binary(lists:join(<<"\n">>, Values)).
