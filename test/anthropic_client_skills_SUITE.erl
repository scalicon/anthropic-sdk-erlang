%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_skills_SUITE).

-moduledoc "Check skill and version multipart relative filenames against a loopback fixture.".

-export([all/0, skill_multipart/1]).

-doc "Return the Skills resource cases.".
-spec all() -> [skill_multipart, ...].
all() ->
    [skill_multipart].

-doc "Pass the same relative files to both upload paths and reject traversal before dispatch.".
-spec skill_multipart(list()) -> ok.
skill_multipart(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Path = <<"/v1/skills">>,
    VersionPath = <<"/v1/skills/skill_fixture/versions">>,
    Step = #{
        expect => #{method => <<"POST">>},
        response => #{
            status => 200,
            headers => #{<<"content-type">> => <<"application/json">>},
            body => <<"{}">>
        }
    },
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        observer => self(),
        routes => #{Path => [Step, Step], VersionPath => [Step, Step]}
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)),
            api_key => "fixture",
            max_retries => 0
        }),
        try
            Source = #{bytes => <<"skill-content">>},
            {error, _} = anthropic_client_skills:create(
                Client, #{files => [#{path => <<"dir/../SKILL.md">>, source => Source}]}
            ),
            Files = [
                #{path => <<"demo/SKILL.md">>, source => Source},
                #{path => <<"demo/notes/example.txt">>, source => #{bytes => <<"example-content">>}}
            ],
            {ok, #{}} = anthropic_client_skills:create(Client, #{files => Files}),
            ok = assert_upload(skill),
            {ok, #{}} = anthropic_client_skills_versions:create(
                Client, #{skill_id => <<"skill_fixture">>, files => Files}
            ),
            ok = assert_upload(version),
            {ok, Strict} = anthropic_client:copy(Client, #{strict_response_validation => true}),
            {error, {response_validation, {model_error, #{descriptor := <<"BetaSkill">>}}}} =
                anthropic_client_beta_skills:create(Strict, #{files => Files}),
            ok = assert_upload(skill),
            {error, {response_validation, {model_error, #{descriptor := <<"BetaSkillVersion">>}}}} =
                anthropic_client_beta_skills_versions:create(
                    Strict, #{skill_id => <<"skill_fixture">>, files => Files}
                ),
            ok = assert_upload(version),
            anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Verify both repeated file parts, including their order and relative filenames.".
-spec assert_upload(skill | version) -> ok.
assert_upload(Kind) ->
    Path =
        case Kind of
            skill -> <<"/v1/skills">>;
            version -> <<"/v1/skills/skill_fixture/versions">>
        end,
    receive
        {fixture_request, _, #{path := Path, body := Body}} ->
            [_, _, _] = binary:split(Body, <<"name=\"files[]\"">>, [global]),
            {First, _} = binary:match(Body, <<"filename=\"demo/SKILL.md\"">>),
            {Second, _} = binary:match(Body, <<"filename=\"demo/notes/example.txt\"">>),
            true = First < Second,
            ok
    after 1000 ->
        ct:fail({missing_upload, Path})
    end.
