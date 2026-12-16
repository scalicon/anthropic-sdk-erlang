%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_models_SUITE).

-moduledoc "Exercise the public Models resource against an ordered loopback fixture.".

-export([all/0, models_wire_and_modes/1]).

-doc "List the Models resource cases.".
-spec all() -> [models_wire_and_modes, ...].
all() ->
    [models_wire_and_modes].

-doc """
Verify the parsed model, raw and lazy representations, escaped model ID and
page continuation against the actual query, headers and body.
""".
-spec models_wire_and_modes(list()) -> ok.
models_wire_and_modes(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Model = #{<<"id">> => <<"a/b">>, <<"type">> => <<"model">>},
    First = #{<<"data">> => [Model], <<"has_more">> => true, <<"last_id">> => <<"a/b">>},
    Last = #{<<"data">> => [], <<"has_more">> => false},
    FirstQuery = <<"lifecycle%5B%5D=active&lifecycle%5B%5D=retired&limit=2">>,
    NextQuery = <<FirstQuery/binary, "&after_id=a%2Fb">>,
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        routes => #{
            <<"/v1/models/a%2Fb">> => [
                reply(<<>>, #{<<"anthropic-workspace-id">> => <<"workspace_fixture">>}, Model),
                reply(<<>>, #{<<"anthropic-workspace-id">> => <<"header_override">>}, Model),
                reply(<<>>, #{}, Model),
                reply(<<>>, #{}, Model),
                reply(<<>>, #{<<"anthropic-beta">> => <<"override">>}, Model),
                reply(<<>>, #{}, Model),
                reply(<<>>, #{}, Model),
                reply(<<>>, #{}, Model)
            ],
            <<"/v1/models">> => [
                reply(FirstQuery, #{}, First),
                reply(NextQuery, #{}, Last),
                reply(<<>>, #{<<"anthropic-beta">> => <<"first,second">>}, Last)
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
            Params = #{model_id => <<"a/b">>},
            {ok, Model} = anthropic_client_models:retrieve(Client, Params, #{
                workspace_id => <<"workspace_fixture">>, extra_json => #{<<"unused">> => true}
            }),
            {ok, Model} = anthropic_client_models:retrieve(Client, Params, #{
                workspace_id => <<"workspace_fixture">>,
                headers => [
                    #{name => <<"Anthropic-Workspace-Id">>, value => <<"header_override">>}
                ]
            }),
            {error, invalid_bindings} = anthropic_client_models:retrieve(Client, #{
                model_id => <<>>
            }),
            {ok, Raw} = anthropic_client_models:retrieve(Client, Params, #{mode => raw}),
            #{status := 200} = anthropic_response:metadata(Raw),
            {ok, Lazy} = anthropic_client_models:retrieve(Client, Params, #{mode => lazy}),
            try
                #{status := 200} = anthropic_body:metadata(Lazy),
                ok
            after
                ok = anthropic_body:close(Lazy)
            end,
            {ok, FirstPage} = anthropic_client_models:list(
                Client, #{lifecycle => [<<"active">>, <<"retired">>], limit => 2}, #{mode => page}
            ),
            [Model] = anthropic_page:items(FirstPage),
            {ok, LastPage} = anthropic_page:next(FirstPage),
            [] = anthropic_page:items(LastPage),
            false = anthropic_page:has_next_page(LastPage),
            {ok, Model} = anthropic_client_beta_models:retrieve(
                Client,
                Params#{betas => [<<"first">>]},
                #{headers => [#{name => <<"Anthropic-Beta">>, value => <<"override">>}]}
            ),
            {ok, Last} = anthropic_client_beta_models:list(Client, #{
                betas => [<<"first">>, <<"second">>]
            }),
            {ok, Strict} = anthropic_client:copy(Client, #{strict_response_validation => true}),
            {error, {response_validation, _}} = anthropic_client_models:retrieve(Strict, Params),
            {error, {response_validation, _}} = anthropic_client_beta_models:retrieve(
                Strict, Params
            ),
            {ok, StrictRaw} = anthropic_client_models:retrieve(Strict, Params, #{mode => raw}),
            ok = assert_strict_raw(StrictRaw, Model),
            anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Raw retrieval preserves bytes, inherits strict model validation and permits an explicit tolerant parse.".
-spec assert_strict_raw(anthropic_response:response(), #{binary() => json:decode_value()}) -> ok.
assert_strict_raw(Response, Model) ->
    Target = #{descriptor => <<"ModelInfo">>},
    Bytes = anthropic_response:body(Response),
    Model = json:decode(Bytes),
    {error,
        {response_error, #{
            reason := {validation, {model_error, #{path := [<<"created_at">>]}}},
            body := Bytes,
            metadata := #{status := 200}
        }}} = anthropic_response:parse(Response, Target),
    {ok, _, _} = anthropic_response:parse(Response, Target#{validation => tolerant}),
    ok.

-doc "Return one JSON fixture response and require a GET with no body.".
-spec reply(binary(), #{binary() => binary()}, #{binary() => json:decode_value()}) ->
    #{
        expect := #{
            method := binary(),
            query := binary(),
            body := binary(),
            headers := #{binary() => binary()}
        },
        response := #{status := 200, headers := #{binary() => binary()}, body := binary()}
    }.
reply(Query, Headers, Object) ->
    #{
        expect => #{method => <<"GET">>, query => Query, body => <<>>, headers => Headers},
        response => #{
            status => 200,
            headers => #{<<"content-type">> => <<"application/json">>},
            body => iolist_to_binary(json:encode(Object))
        }
    }.
