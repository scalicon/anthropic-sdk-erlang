%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT
%%
%% Licensed under the MIT License. See LICENSE in the project root.

-module(anthropic_client_messages_SUITE).

-moduledoc """
Common Test suite for `anthropic_client_messages:create/2`.

The requests go to a local `anthropic_https_server` that answers with a canned
HTTP response, so the tests check how the SDK handles each kind of answer.
The server is TLS, with the certificate of `anthropic_https_SUITE`, and the
client is given it as its `cacertfile`, so every case also goes through the
verified connection a real request uses.

Cases:
  `http_200` - a 200 answer is decoded into a map.
  `http_401` - a 401 with a JSON body gives `{http_error, ...}` with
    status, `request-id` header and the decoded body.
  `http_500` - a 500 with a plain text body keeps the raw binary.
  `missing_fields` - `{error, _}` is returned without any request.
  `server_unreachable` - `{error, _}` from `httpc` when nothing listens.
""".

-compile(export_all).

all() -> [
    http_200,
    http_401,
    http_500,
    missing_fields,
    server_unreachable
].

init_per_suite(Config) ->
    {ok, _} = application:ensure_all_started(anthropic),
    Config.

end_per_suite(_) -> ok.

init_per_testcase(Case, Config) ->
    CertsDir = filename:join(filename:dirname(code:which(?MODULE)), "anthropic_https_SUITE_data"),
    {ok, Server, Port} = anthropic_https_server:start(CertsDir, [response(Case)]),
    {ok, Client} = anthropic_client:new(#{
        api_key => "sk-ant-test",
        base_url => "https://127.0.0.1:" ++ integer_to_list(Port),
        cacertfile => filename:join(CertsDir, "ca.pem")
    }),
    [{server, Server}, {client, Client} | Config].

end_per_testcase(server_unreachable, _) ->
    ok;
end_per_testcase(_, Config) ->
    anthropic_https_server:stop(proplists:get_value(server, Config)).

%% ===================
%% Cases
%% ===================

%% A 200 answer is decoded into a map with the message fields.
http_200(Config) ->
    {ok, #{
        <<"id">> := <<"msg_011Cg7Y2g7E7nBAqVAqpNQau">>,
        <<"role">> := <<"assistant">>,
        <<"content">> := [#{<<"type">> := <<"text">>, <<"text">> := <<"2 + 2 = 4">>}],
        <<"stop_reason">> := <<"end_turn">>
    }} = anthropic_client_messages:create(client(Config), params()).

%% A JSON error body gives `{http_error, ...}` with status, `request-id` and the decoded body.
http_401(Config) ->
    {error, {http_error, #{
        status := 401,
        request_id := "req_011Cg7Y2euYt81wRFoQuwggU",
        body := #{<<"error">> := #{<<"type">> := <<"authentication_error">>}}
    }}} = anthropic_client_messages:create(client(Config), params()).

%% A non-JSON error body is kept as the raw binary.
http_500(Config) ->
    {error, {http_error, #{status := 500, body := <<"upstream down">>}}} =
        anthropic_client_messages:create(client(Config), params()).

%% Each required param, dropped in turn, fails before any request is sent.
missing_fields(Config) ->
    [{error, _} = anthropic_client_messages:create(client(Config), maps:remove(Field, params()))
     || Field <- [model, max_tokens, messages]],
    ok.

%% With nothing listening, the `httpc` failure comes back as `{error, _}`.
server_unreachable(Config) ->
    anthropic_https_server:stop(proplists:get_value(server, Config)),
    {error, _} = anthropic_client_messages:create(client(Config), params()).

%% ===================
%% Helpers
%% ===================

client(Config) -> proplists:get_value(client, Config).

params() ->
    #{
        model => <<"claude-haiku-4-5-20251001">>,
        max_tokens => 1024,
        messages => [#{role => <<"user">>, content => <<"What is 2+2?">>}]
    }.

json(Term) -> iolist_to_binary(json:encode(Term)).

ok_body() ->
    json(#{
        <<"model">> => <<"claude-haiku-4-5-20251001">>,
        <<"id">> => <<"msg_011Cg7Y2g7E7nBAqVAqpNQau">>,
        <<"type">> => <<"message">>,
        <<"role">> => <<"assistant">>,
        <<"content">> => [#{<<"type">> => <<"text">>, <<"text">> => <<"2 + 2 = 4">>}],
        <<"stop_reason">> => <<"end_turn">>,
        <<"stop_sequence">> => null,
        <<"usage">> => #{<<"input_tokens">> => 13, <<"output_tokens">> => 13}
    }).

error_body() ->
    json(#{
        <<"type">> => <<"error">>,
        <<"error">> => #{
            <<"type">> => <<"authentication_error">>,
            <<"message">> => <<"invalid x-api-key">>
        }
    }).

%% Canned HTTP answer for each case. Cases that never reach the server
%% (`missing_fields`, `server_unreachable`) get a harmless empty object.
response(http_200) ->
    http(<<"200 OK">>, json, ok_body());
response(http_401) ->
    http(<<"401 Unauthorized">>, json, error_body(),
        [{<<"request-id">>, <<"req_011Cg7Y2euYt81wRFoQuwggU">>}]);
response(http_500) ->
    http(<<"500 Internal Server Error">>, text, <<"upstream down">>);
response(_) ->
    http(<<"200 OK">>, json, <<"{}">>).

http(Status, Type, Body) -> http(Status, Type, Body, []).

http(Status, Type, Body, Headers) ->
    All = [{<<"content-type">>, content_type(Type)},
           {<<"content-length">>, integer_to_binary(byte_size(Body))},
           {<<"connection">>, <<"close">>} | Headers],
    iolist_to_binary([<<"HTTP/1.1 ">>, Status, <<"\r\n">>,
        [[K, <<": ">>, V, <<"\r\n">>] || {K, V} <- All],
        <<"\r\n">>, Body]).

content_type(json) -> <<"application/json">>;
content_type(text) -> <<"text/plain">>.
