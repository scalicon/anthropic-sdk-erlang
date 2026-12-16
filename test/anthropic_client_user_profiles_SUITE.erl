%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_user_profiles_SUITE).

-moduledoc "Observe the methods and JSON payloads of stable User Profiles on loopback.".

-export([all/0, profile_operations/1, google_beta_headers/1]).

-doc "Return the User Profiles test cases.".
-spec all() -> [profile_operations | google_beta_headers, ...].
all() ->
    [profile_operations, google_beta_headers].

-doc "Google controls send both default beta flags and honor supplied flags and explicit headers.".
-spec google_beta_headers(list()) -> ok.
google_beta_headers(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Defaults = <<"user-profiles-2026-09-04,google-managed-data-controls-2026-09-01">>,
    Response = #{<<"storage">> => null},
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        routes => #{
            <<"/v1/user_profiles/profile_fixture/providers/google/data_controls">> => [
                beta_step(<<"GET">>, none, Response, Defaults),
                beta_step(<<"POST">>, #{}, Response, <<"custom,", Defaults/binary>>),
                beta_step(<<"GET">>, none, Response, <<"override">>)
            ]
        }
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)),
            api_key => "fixture",
            max_retries => 0
        }),
        try
            Id = #{user_profile_id => <<"profile_fixture">>},
            Resource = anthropic_client_beta_user_profiles_providers_google_data_controls,
            {ok, Response} = Resource:retrieve(Client, Id),
            {ok, Response} = Resource:update(Client, Id#{betas => [<<"custom">>]}),
            {ok, Response} = Resource:retrieve(Client, Id#{betas => [<<"custom">>]}, #{
                headers => [#{name => <<"anthropic-beta">>, value => <<"override">>}]
            }),
            anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Check create, retrieve, update, list, delete and action URL using the public resource MFAs.".
-spec profile_operations(list()) -> ok.
profile_operations(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Profile = #{<<"id">> => <<"profile_fixture">>},
    Listing = #{<<"data">> => [Profile], <<"next_page">> => null},
    Action = #{<<"type">> => <<"enroll_end_user">>},
    Url = #{<<"url">> => <<"https://fixture.invalid/action">>},
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        routes => #{
            <<"/v1/user_profiles">> => [
                step(<<"POST">>, #{<<"name">> => null}, Profile),
                step(<<"GET">>, none, Listing)
            ],
            <<"/v1/user_profiles/profile_fixture">> => [
                step(<<"GET">>, none, Profile),
                step(<<"POST">>, #{<<"access_type">> => null}, Profile),
                step(<<"DELETE">>, none, Profile)
            ],
            <<"/v1/user_profiles/profile_fixture/action_urls">> => [
                step(<<"POST">>, #{<<"action">> => Action}, Url)
            ]
        }
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)),
            api_key => "fixture",
            max_retries => 0
        }),
        try
            Id = #{user_profile_id => <<"profile_fixture">>},
            Strict = #{validation => strict},
            {ok, Profile} = anthropic_client_user_profiles:create(Client, #{name => null}, Strict),
            {ok, Profile} = anthropic_client_user_profiles:retrieve(Client, Id),
            {ok, Profile} = anthropic_client_user_profiles:update(
                Client, Id#{access_type => null, name => omit}, Strict
            ),
            {ok, Page} = anthropic_client_user_profiles:list(Client, #{}, #{mode => page}),
            [Profile] = anthropic_page:items(Page),
            false = anthropic_page:has_next_page(Page),
            {ok, Url} = anthropic_client_user_profiles_action_urls:create(
                Client, Id#{action => #{type => <<"enroll_end_user">>}}, Strict
            ),
            {ok, Profile} = anthropic_client_user_profiles:delete(Client, Id),
            anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-type object() :: #{binary() => json:decode_value()}.
-type step() :: #{
    expect := #{method := binary(), body := binary(), headers => #{binary() => binary()}},
    response := #{status := 200, headers := #{binary() => binary()}, body := binary()}
}.

-doc "Require an exact JSON payload or no body and return a fixture object.".
-spec step(binary(), none | object(), object()) -> step().
step(Method, Expected, Result) ->
    Body =
        case Expected of
            none -> <<>>;
            _ -> iolist_to_binary(json:encode(Expected))
        end,
    #{
        expect => #{method => Method, body => Body},
        response => #{
            status => 200,
            headers => #{<<"content-type">> => <<"application/json">>},
            body => iolist_to_binary(json:encode(Result))
        }
    }.

-doc "Add the expected beta header to the command's existing wire assertions.".
-spec beta_step(binary(), none | object(), object(), binary()) -> step().
beta_step(Method, Body, Response, Beta) ->
    #{expect := Expect} = Step = step(Method, Body, Response),
    Step#{expect := Expect#{headers => #{<<"anthropic-beta">> => Beta}}}.
