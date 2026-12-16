%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_path_SUITE).

-moduledoc "Test URI assembly and rejection before any request can be sent.".

-export([all/0, encoding/1, invalid_inputs/1, template_utf8/1, unsafe_segments/1]).

-doc "Run the pure template cases without starting the application.".
-spec all() -> [encoding | invalid_inputs | template_utf8 | unsafe_segments, ...].
all() -> [encoding, invalid_inputs, template_utf8, unsafe_segments].

-doc "Quote path and query bindings as data in their respective URI components.".
-spec encoding(list()) -> ok.
encoding(_) ->
    {ok, <<"/v1/plain-id">>} = anthropic_path:path_template(<<"/v1/{id}">>, #{id => <<"plain-id">>}),
    {ok, <<"/v1/%C3%A9%2F%25:@&=%3F%23">>} =
        anthropic_path:path_template(<<"/v1/{id}">>, #{id => <<"é/%:@&=?#"/utf8>>}),
    {ok, <<"https://example.test/%252e?q=a/b%26c%3Dd?">>} =
        anthropic_path:path_template(
            <<"https://example.test/{id}?q={query}">>,
            #{id => <<"%2e">>, query => <<"a/b&c=d?">>}
        ),
    {ok, <<"/v1/%2f">>} = anthropic_path:path_template(<<"/v1/%2f">>, #{}),
    {ok, <<"/v1/path?">>} = anthropic_path:path_template(<<"/v1/path?">>, #{}),
    ok.

-doc "Reject malformed and incomplete UTF-8 before URI parsing and keep valid URI escapes.".
-spec template_utf8(list()) -> ok.
template_utf8(_) ->
    {error, invalid_template} = anthropic_path:path_template(<<"/v1/", 255>>, #{}),
    {error, invalid_template} = anthropic_path:path_template(<<"/v1/", 226, 130>>, #{}),
    {error, invalid_template} = anthropic_path:path_template(<<"/v1/{missing}?q=", 255>>, #{}),
    {error, invalid_template} = anthropic_path:path_template(<<"/v1/é"/utf8>>, #{}),
    {ok, <<"/v1/%c3%a9/%E6%9D%B1">>} =
        anthropic_path:path_template(<<"/v1/%c3%a9/{id}">>, #{id => <<"東"/utf8>>}),
    ok.

-doc "Reject invalid templates and bindings without creating atoms for placeholders.".
-spec invalid_inputs(list()) -> ok.
invalid_inputs(_) ->
    {error, {missing_binding, <<"unknown_name_xyz">>}} =
        anthropic_path:path_template(<<"/{unknown_name_xyz}">>, #{}),
    {error, invalid_bindings} = anthropic_path:path_template(<<"/{id}">>, #{id => <<>>}),
    {error, invalid_bindings} = anthropic_path:path_template(<<"/{id}">>, #{id => <<255>>}),
    {error, invalid_bindings} = anthropic_path:path_template(<<"/{id}">>, #{id => <<"\n">>}),
    lists:foreach(
        fun(Template) ->
            {error, invalid_template} = anthropic_path:path_template(Template, #{id => <<"value">>})
        end,
        [
            <<"/bad%escape">>,
            <<"/bad/{id">>,
            <<"/bad#{id}">>,
            <<"https://{id}/valid">>,
            <<"//host/path">>
        ]
    ).

-doc "Validate complete segments, including literal text adjacent to placeholders.".
-spec unsafe_segments(list()) -> ok.
unsafe_segments(_) ->
    lists:foreach(
        fun(Template) ->
            {error, invalid_segment} = anthropic_path:path_template(Template, #{dot => <<".">>})
        end,
        [
            <<"/v1/./id">>,
            <<"/v1/%2E.;key">>,
            <<"/v1/;key">>,
            <<"/v1/{dot}{dot}/end">>,
            <<"/v1/.{dot};x">>
        ]
    ).
