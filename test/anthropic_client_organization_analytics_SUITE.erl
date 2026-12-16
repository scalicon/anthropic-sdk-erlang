%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_organization_analytics_SUITE).

-moduledoc "Verify organization analytics paths, query fields and an opaque page cursor on loopback.".

-export([all/0, organization_analytics_wire/1, strict_analytics_pages/1]).

-type cases() :: #{
    module := module(), suffix := binary(), params := #{atom() => binary() | [binary()]}
}.

-doc "List the organization analytics wire test.".
-spec all() -> [organization_analytics_wire | strict_analytics_pages, ...].
all() ->
    [organization_analytics_wire, strict_analytics_pages].

-doc "Reject invalid analytics items and impossible dates while preserving valid report timestamp strings.".
-spec strict_analytics_pages(list()) -> ok.
strict_analytics_pages(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Invalid = answer(<<"date=2026-12-01">>, #{<<"data">> => [#{}]}),
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        routes => #{
            <<"/v1/organizations/analytics/artifacts">> => [Invalid, Invalid],
            <<"/v1/organizations/analytics/cost">> => [
                answer(<<"starting_at=2026-12-01">>, #{
                    <<"data">> => [], <<"data_refreshed_at">> => <<"2026-02-29T12:34:56Z">>
                }),
                answer(<<"starting_at=2026-12-01">>, #{
                    <<"data">> => [], <<"data_refreshed_at">> => <<"2024-02-29T12:34:56+0530">>
                })
            ]
        }
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)),
            api_key => "fixture",
            max_retries => 0,
            strict_response_validation => true
        }),
        try
            Params = #{date => <<"2026-12-01">>},
            {error,
                {response_validation,
                    {model_error, #{
                        descriptor := <<"Organization.Analytics.ArtifactActivity.Page">>
                    }}}} =
                anthropic_client_organization_analytics_artifacts:list(Client, Params),
            {error,
                {response_validation,
                    {model_error, #{
                        descriptor := <<"Beta.Organization.Analytics.ArtifactActivity.Page">>
                    }}}} =
                anthropic_client_beta_organization_analytics_artifacts:list(Client, Params),
            {error, {response_validation, {model_error, #{path := [<<"data_refreshed_at">>]}}}} =
                anthropic_client_beta_organization_analytics_cost:list(Client, #{
                    starting_at => <<"2026-12-01">>
                }),
            {ok, #{<<"data_refreshed_at">> := <<"2024-02-29T12:34:56+0530">>}} =
                anthropic_client_beta_organization_analytics_cost:list(Client, #{
                    starting_at => <<"2026-12-01">>
                }),
            anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Dispatch all analytics operations with fixture-only credentials and check cursor continuation.".
-spec organization_analytics_wire(list()) -> ok.
organization_analytics_wire(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Date = <<"2026-12-01">>,
    Cases = [
        #{
            module => anthropic_client_organization_analytics_apps_chat_projects,
            suffix => <<"apps/chat/projects">>,
            params => #{group_by => [<<"user_id">>]}
        },
        #{
            module => anthropic_client_organization_analytics_artifacts,
            suffix => <<"artifacts">>,
            params => #{date => Date}
        },
        #{
            module => anthropic_client_organization_analytics_connectors,
            suffix => <<"connectors">>,
            params => #{}
        },
        #{
            module => anthropic_client_organization_analytics_plugins,
            suffix => <<"plugins">>,
            params => #{}
        },
        #{
            module => anthropic_client_organization_analytics_skills,
            suffix => <<"skills">>,
            params => #{}
        },
        #{
            module => anthropic_client_organization_analytics_summaries,
            suffix => <<"summaries">>,
            params => #{starting_date => Date}
        },
        #{
            module => anthropic_client_organization_analytics_users,
            suffix => <<"users">>,
            params => #{}
        }
    ],
    Last = #{<<"data">> => [], <<"next_page">> => null},
    Routes = maps:from_list([route(Case, Last) || Case <- Cases]),
    Fixture = anthropic_https_fixture:start(#{plain_http => true, routes => Routes}),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)),
            api_key => "fixture",
            max_retries => 0
        }),
        try
            lists:foreach(fun(Case) -> check(Client, Case, Last) end, Cases),
            anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-type page_json() :: #{binary() => null | binary() | [#{binary() => binary()}]}.
-type step() :: #{
    expect := #{method := binary(), query := binary()},
    response := #{status := 200, headers := #{binary() => binary()}, body := binary()}
}.

-doc "Set the expected query to exactly the names and values the client should send.".
-spec route(cases(), page_json()) -> {binary(), [step(), ...]}.
route(#{suffix := Suffix}, Last) ->
    Path = <<"/v1/organizations/analytics/", Suffix/binary>>,
    Steps =
        case Suffix of
            <<"apps/chat/projects">> ->
                First = Last#{
                    <<"data">> := [#{<<"id">> => <<"fixture">>}], <<"next_page">> := <<"second">>
                },
                [
                    answer(<<"group_by%5B%5D=user_id">>, First),
                    answer(<<"group_by%5B%5D=user_id&page=second">>, Last)
                ];
            <<"artifacts">> ->
                [answer(<<"date=2026-12-01">>, Last)];
            <<"summaries">> ->
                [answer(<<"starting_date=2026-12-01">>, Last)];
            _ ->
                [answer(<<>>, Last)]
        end,
    {Path, Steps}.

-doc "Return a single JSON fixture step for the given query.".
-spec answer(binary(), page_json()) -> step().
answer(Query, Body) ->
    #{
        expect => #{method => <<"GET">>, query => Query},
        response => #{
            status => 200,
            headers => #{<<"content-type">> => <<"application/json">>},
            body => iolist_to_binary(json:encode(Body))
        }
    }.

-doc "Check the returned representation and exercise a continuation through the public Page API.".
-spec check(anthropic_client:client(), cases(), page_json()) -> ok.
check(Client, #{module := Module, params := Params, suffix := <<"apps/chat/projects">>}, _) ->
    {ok, Page} = Module:list(Client, Params, #{mode => page}),
    [#{<<"id">> := <<"fixture">>}] = anthropic_page:items(Page),
    {ok, Last} = anthropic_page:next(Page),
    [] = anthropic_page:items(Last),
    false = anthropic_page:has_next_page(Last),
    ok;
check(Client, #{module := Module, params := Params}, Last) ->
    {ok, Last} = Module:list(Client, Params),
    ok.
