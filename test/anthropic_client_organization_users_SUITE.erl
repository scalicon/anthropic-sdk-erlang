%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_organization_users_SUITE).

-moduledoc "Verify strict response bindings for the public Organization Users resource.".

-export([all/0, strict_responses/1]).

-doc "List the Organization Users response validation cases.".
-spec all() -> [strict_responses, ...].
all() ->
    [strict_responses].

-doc "Validate retrieval, role updates, removals and list entries against their respective response models.".
-spec strict_responses(list()) -> ok.
strict_responses(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Collection = <<"/v1/organizations/users">>,
    Member = <<Collection/binary, "/user_fixture">>,
    Id = #{<<"id">> => <<"user_fixture">>},
    Removed = Id#{<<"type">> => <<"user_deleted">>},
    Page = #{
        <<"data">> => [Id],
        <<"first_id">> => <<"user_fixture">>,
        <<"last_id">> => <<"user_fixture">>,
        <<"has_more">> => false
    },
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        routes => #{
            Collection => [reply(<<"GET">>, Page), reply(<<"GET">>, Page)],
            <<Member/binary, "/sign_out">> => [reply(<<"POST">>, Id)],
            Member => [
                reply(<<"GET">>, Id),
                reply(<<"GET">>, Id),
                reply(<<"POST">>, Id),
                reply(<<"DELETE">>, Removed)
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
            Params = #{user_id => <<"user_fixture">>},
            {ok, Id} = anthropic_client_organization_users:retrieve(Client, Params),
            {ok, Strict} = anthropic_client:copy(Client, #{strict_response_validation => true}),
            {error, {response_validation, _}} =
                anthropic_client_organization_users:retrieve(Strict, Params),
            {error, {response_validation, _}} =
                anthropic_client_organization_users:update(Strict, Params#{role => <<"user">>}),
            {ok, Removed} = anthropic_client_organization_users:remove(Strict, Params),
            {error, {response_validation, _}} =
                anthropic_client_organization_users:list(Strict, #{}),
            {error,
                {response_validation,
                    {model_error, #{descriptor := <<"Beta.Organization.Users.Page">>}}}} =
                anthropic_client_beta_organization_users:list(Strict, #{}),
            {error,
                {response_validation, {model_error, #{descriptor := <<"BetaOrganizationUser">>}}}} =
                anthropic_client_beta_organization_users:sign_out(Strict, Params),
            anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Build a JSON reply for the specified HTTP operation.".
-spec reply(binary(), #{binary() => json:decode_value()}) ->
    #{
        expect := #{method := binary()},
        response := #{status := 200, headers := #{binary() => binary()}, body := binary()}
    }.
reply(Method, Object) ->
    #{
        expect => #{method => Method},
        response => #{
            status => 200,
            headers => #{<<"content-type">> => <<"application/json">>},
            body => iolist_to_binary(json:encode(Object))
        }
    }.
