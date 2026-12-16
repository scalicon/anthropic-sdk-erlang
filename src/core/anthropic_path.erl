%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_path).

-moduledoc "Expand URI path and query placeholders for SDK requests.".

-export([path_template/2]).
-export_type([bindings/0, path_error/0]).

-doc "Atom keys name placeholders. Values are nonempty UTF-8 binaries without ASCII controls.".
-type bindings() :: #{atom() => binary()}.

-doc "Validation failures. Missing placeholder names are returned as binaries.".
-type path_error() ::
    invalid_template | invalid_bindings | invalid_segment | {missing_binding, binary()}.

-type expanded() :: binary() | [expanded(), ...].
-type target_error() :: invalid_template | invalid_segment | {missing_binding, binary()}.

-doc """
Expand ASCII {name} placeholders in a relative URI path or absolute HTTP(S) URI.
Path values use RFC 3986 pchar, with slash and literal percent encoded. Query
values also preserve slash and question mark, while encoding ampersand and equals.
The template must be valid UTF-8 and use URI syntax, with non-ASCII path
text written as percent escapes. Existing escapes are preserved byte for byte.
URI fragments, user info,
network-path references and authority placeholders are rejected. Dot segments
(including escaped dots and dot segments followed by semicolon parameters) and
semicolon-prefixed segments are rejected after expansion. This function does
not resolve relative paths or authorize the target origin.
""".
-spec path_template(binary(), bindings()) -> {ok, binary()} | {error, path_error()}.
path_template(Template, Bindings) when is_binary(Template), byte_size(Template) > 0 ->
    case unicode:characters_to_binary(Template) of
        Template -> expand_bindings(Template, Bindings);
        _ -> {error, invalid_template}
    end;
path_template(_, _) ->
    {error, invalid_template}.

-doc "Validate bindings before substituting their values into a UTF-8 template.".
-spec expand_bindings(binary(), bindings()) -> {ok, binary()} | {error, path_error()}.
expand_bindings(Template, Bindings) when is_map(Bindings) ->
    Pairs = maps:to_list(Bindings),
    case lists:all(fun valid_binding/1, Pairs) of
        true -> expand(Template, maps:from_list([{atom_to_binary(K), V} || {K, V} <- Pairs]));
        false -> {error, invalid_bindings}
    end;
expand_bindings(_, _) ->
    {error, invalid_bindings}.

-doc "Check types and UTF-8 before URI quoting any binding.".
-spec valid_binding({term(), term()}) -> boolean().
valid_binding({Name, Value}) when is_atom(Name), is_binary(Value), byte_size(Value) > 0 ->
    unicode:characters_to_binary(Value) =:= Value andalso
        re:run(Value, <<"[\\x00-\\x1F\\x7F]">>, [{capture, none}]) =:= nomatch;
valid_binding(_) ->
    false.

-doc "Reject unsupported URI parts before treating path and query placeholders separately.".
-spec expand(binary(), #{binary() => binary()}) -> {ok, binary()} | {error, path_error()}.
expand(Template, Values) ->
    case re:run(Template, <<"#|^//|^[^/?#]+://[^/?#]*[{}]">>, [{capture, none}]) of
        match ->
            {error, invalid_template};
        nomatch ->
            [Path | QueryParts] = binary:split(Template, <<"?">>),
            Query =
                case QueryParts of
                    [] -> undefined;
                    [Part] -> Part
                end,
            case interpolate(Path, Values, "!$&'()*+,;=:@") of
                {ok, Expanded} -> assemble(iolist_to_binary(Expanded), Query, Values);
                {error, _} = Error -> Error
            end
    end.

-doc "Append a separately encoded query when present, preserving an explicitly empty query.".
-spec assemble(binary(), undefined | binary(), #{binary() => binary()}) ->
    {ok, binary()} | {error, target_error()}.
assemble(Path, undefined, _) ->
    validate(Path);
assemble(Path, Query, Values) ->
    case interpolate(Query, Values, "!$'()*+,;:@/?") of
        {ok, Encoded} -> validate(iolist_to_binary([Path, <<"?">>, Encoded]));
        {error, _} = Error -> Error
    end.

-doc "Substitute placeholders without converting names to atoms or coercing values.".
-spec interpolate(binary(), #{binary() => binary()}, string()) ->
    {ok, expanded()} | {error, {missing_binding, binary()}}.
interpolate(Text, Values, Safe) ->
    case re:run(Text, <<"\\{([A-Za-z0-9_]+)\\}">>, [{capture, [0, 1], index}]) of
        {match, [{Start, Length}, {NameStart, NameLength}]} ->
            Name = binary:part(Text, NameStart, NameLength),
            case maps:find(Name, Values) of
                {ok, Value} ->
                    <<Prefix:Start/binary, _:Length/binary, Rest/binary>> = Text,
                    case interpolate(Rest, Values, Safe) of
                        {ok, Suffix} -> {ok, [Prefix, uri_string:quote(Value, Safe), Suffix]};
                        {error, _} = Error -> Error
                    end;
                error ->
                    {error, {missing_binding, Name}}
            end;
        nomatch ->
            {ok, Text}
    end.

-doc "Check URI syntax and reject unsafe segments in the assembled URI path.".
-spec validate(binary()) -> {ok, binary()} | {error, invalid_template | invalid_segment}.
validate(URI) ->
    case re:run(URI, <<"[{}]|%(?![0-9A-Fa-f]{2})">>, [{capture, none}]) of
        match ->
            {error, invalid_template};
        nomatch ->
            case uri_string:parse(URI) of
                #{path := Path} = Parts ->
                    case valid_target(Parts) of
                        true -> validate_segments(URI, Path);
                        false -> {error, invalid_template}
                    end;
                _ ->
                    {error, invalid_template}
            end
    end.

-doc "Accept HTTP(S) with a literal host or a nonempty relative path.".
-spec valid_target(uri_string:uri_map()) -> boolean().
valid_target(#{scheme := Scheme, host := Host} = Parts) ->
    Protocol = string:lowercase(Scheme),
    Host =/= <<>> andalso not maps:is_key(userinfo, Parts) andalso
        (Protocol =:= <<"http">> orelse Protocol =:= <<"https">>);
valid_target(#{path := Path} = Parts) ->
    Path =/= <<>> andalso not maps:is_key(scheme, Parts) andalso not maps:is_key(host, Parts).

-doc "Exclude dot and semicolon-prefixed segments before sending any request.".
-spec validate_segments(binary(), binary()) -> {ok, binary()} | {error, invalid_segment}.
validate_segments(URI, Path) ->
    case lists:any(fun unsafe_segment/1, binary:split(Path, <<"/">>, [global])) of
        true -> {error, invalid_segment};
        false -> {ok, URI}
    end.

-doc "Compare the portion before any semicolon parameters to literal or escaped dots.".
-spec unsafe_segment(binary()) -> boolean().
unsafe_segment(<<";", _/binary>>) ->
    true;
unsafe_segment(Segment) ->
    [Base | _] = binary:split(Segment, <<";">>),
    re:run(Base, <<"^(?:\\.|%2[eE]){1,2}$">>, [{capture, none}]) =:= match.
