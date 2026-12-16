%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_messages_SUITE).

-moduledoc """
Common Test suite for `anthropic_client_messages:create/2`.

The requests go to a local `anthropic_https_server` (an Cowboy) that answers with a
canned HTTP response, so the tests check how the SDK handles each kind of answer.
The server is TLS, with the certificate of `anthropic_https_SUITE`, and the
client is given it as its `cacertfile`, so every case also goes through the
verified connection a real request uses.

Cases:
  `http_200` - a 200 answer is decoded into a map, and the request the server
    got is the expected `POST /v1/messages`.
  `optional_headers` - workspace and user profile ids are sent when set and
    left out when empty.
  `http_400` - the 400 the API sends to a plain `http://` request gives
    `{http_error, ...}` with no `request_id` and the decoded body.
  `http_401` - a 401 with a JSON body gives `{http_error, ...}` with
    status, `request-id` header and the decoded body.
  `http_500` - a 500 with a plain text body keeps the raw binary.
  `html_200` - a 200 with an HTML body is not a message.
  `malformed_json_200` - a 200 with truncated JSON is not a message.
  `array_200` - a 200 with a JSON array is not a message.
  `scalar_200` - a 200 with a JSON scalar is not a message.
  `empty_200` - a 200 with no body is not a message.
  `redirect` - a 301, 302, 303, 307 or 308 to another origin is not followed:
    it gives `{http_error, ...}` and the server it points to gets no request.
  `missing_fields` - `{error, _}` is returned and the server gets no request.
  `server_unreachable` - `{error, _}` from the transport when nothing listens.
""".

-export([
    all/0,
    array_200/1,
    empty_200/1,
    end_per_suite/1,
    end_per_testcase/2,
    generic_dispatch/1,
    html_200/1,
    http_200/1,
    http_400/1,
    http_401/1,
    http_500/1,
    init_per_suite/1,
    init_per_testcase/2,
    malformed_json_200/1,
    missing_fields/1,
    optional_headers/1,
    redirect/1,
    scalar_200/1,
    strict_server_response/1,
    server_unreachable/1
]).

all() ->
    [
        http_200,
        generic_dispatch,
        optional_headers,
        http_400,
        http_401,
        http_500,
        html_200,
        malformed_json_200,
        array_200,
        scalar_200,
        strict_server_response,
        empty_200,
        redirect,
        missing_fields,
        server_unreachable
    ].

init_per_suite(Config) ->
    {ok, _} = application:ensure_all_started(anthropic),
    Config.

end_per_suite(_) ->
    ok.

init_per_testcase(Case, Config) ->
    CertsDir = filename:join(filename:dirname(code:which(?MODULE)), "anthropic_https_SUITE_data"),
    {ok, Server, Port} = anthropic_https_fixture:start_response(CertsDir, response(Case)),
    {ok, Client} = anthropic_client:new(#{
        api_key => "sk-ant-test",
        base_url => "https://127.0.0.1:" ++ integer_to_list(Port),
        cacertfile => filename:join(CertsDir, "ca.pem")
    }),
    [{server, Server}, {client, Client} | Config].

end_per_testcase(server_unreachable, _) ->
    ok;
end_per_testcase(_, Config) ->
    anthropic_https_fixture:stop(proplists:get_value(server, Config)).

-doc "Validate the response independently of request validation, including inherited strict and deferred raw parsing.".
-spec strict_server_response(list()) -> ok.
strict_server_response(_) ->
    Malformed = #{<<"input_tokens">> => <<"not an integer">>},
    Reply = #{
        response => #{
            status => 200,
            headers => #{<<"content-type">> => <<"application/json">>},
            body => iolist_to_binary(json:encode(Malformed))
        }
    },
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        routes => #{
            <<"/v1/messages/count_tokens">> => lists:duplicate(4, Reply)
        }
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            api_key => "fixture", base_url => binary_to_list(maps:get(url, Fixture))
        }),
        try
            Count = maps:remove(max_tokens, params()),
            {ok, Malformed} = anthropic_client_messages:count_tokens(Client, Count),
            {ok, Strict} = anthropic_client:copy(Client, #{strict_response_validation => true}),
            {error, {response_validation, _}} = anthropic_client_messages:count_tokens(
                Strict, Count
            ),
            {ok, Inherited} = anthropic_client:copy(Strict, #{}),
            {error, {response_validation, _}} = anthropic_client_messages:count_tokens(
                Inherited, Count, #{mode => with_metadata}
            ),
            {ok, Raw} = anthropic_client_messages:count_tokens(Inherited, Count, #{mode => raw}),
            {ok, Malformed, _} = anthropic_response:parse(Raw, json),
            {error, {response_error, #{reason := {validation, _}}}} =
                anthropic_response:parse(Raw, #{descriptor => <<"MessageTokensCount">>}),
            ok = anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

%% ===================
%% Cases
%% ===================

%% A 200 answer is decoded into a map with the message fields.
-doc "a 200 answer is decoded into a map, and the request the server got is the expected `POST /v1/messages`.".
http_200(Config) ->
    {ok, #{
        <<"id">> := <<"msg_011Cg7Y2g7E7nBAqVAqpNQau">>,
        <<"role">> := <<"assistant">>,
        <<"content">> := [#{<<"type">> := <<"text">>, <<"text">> := <<"2 + 2 = 4">>}],
        <<"stop_reason">> := <<"end_turn">>
    }} = anthropic_client_messages:create(client(Config), params()),
    [#{headers := Headers}] = assert_request(Config, params()),
    undefined = proplists:get_value("anthropic-workspace-id", Headers),
    undefined = proplists:get_value("anthropic-user-profile-id", Headers).

%% Workspace and user profile ids are sent when set, and left out when empty.
-doc "Copy a request, retain repeated query values and return observed response metadata.".
generic_dispatch(Config) ->
    Client = client(Config),
    Request = #{
        method => post,
        path => <<"/v1/messages?q=old&keep=1">>,
        body => #{json => params()},
        mode => with_metadata
    },
    {ok, Copy} = anthropic_client:copy_request(Request, #{
        query => [#{name => <<"q">>, value => <<"one">>}, #{name => <<"q">>, value => <<"two">>}]
    }),
    false = maps:is_key(query, Request),
    {error, timeout} = anthropic_client:request(Client, Copy#{timeout => #{total_ms => 0}}),
    {error, {invalid_option, headers}} = anthropic_client:request(Client, Copy#{
        headers => [#{name => <<"Authorization">>, value => <<"Bearer override">>}]
    }),
    {error, {invalid_option, path}} = anthropic_client:request(Client, Copy#{
        path => <<"http://127.0.0.1:1/v1/messages">>
    }),
    {ok, #{
        value := #{<<"type">> := <<"message">>}, metadata := #{status := 200, headers := Headers}
    }} =
        anthropic_client:request(Client, Copy),
    [#{value := _}] = [Header || #{name := <<"request-id">>} = Header <- Headers],
    [<<"a=first">>, <<"b=second">>] = lists:sort(
        [Value || #{name := <<"set-cookie">>, value := Value} <- Headers]
    ),
    Server = proplists:get_value(server, Config),
    [#{uri := "/v1/messages?keep=1&q=one&q=two", headers := Sent}] =
        anthropic_https_fixture:requests(Server),
    "Bearer sk-ant-test" = proplists:get_value("authorization", Sent).

-doc "workspace and user profile ids are sent when set and left out when empty.".
optional_headers(Config) ->
    Server = proplists:get_value(server, Config),
    Client = client(Config),
    {ok, WithHeaders} = anthropic_client:with_options(Client, #{
        anthropic_workspace_id => "wrkspc_1", anthropic_user_profile_id => "uprof_1"
    }),
    {ok, WithoutHeaders} = anthropic_client:with_options(Client, #{
        anthropic_workspace_id => "", anthropic_user_profile_id => ""
    }),
    {ok, _} = anthropic_client_messages:create(
        WithHeaders,
        params()
    ),
    {ok, _} = anthropic_client_messages:create(
        WithoutHeaders,
        params()
    ),
    [#{headers := With}, #{headers := Without}] = anthropic_https_fixture:requests(Server),
    "wrkspc_1" = proplists:get_value("anthropic-workspace-id", With),
    "uprof_1" = proplists:get_value("anthropic-user-profile-id", With),
    undefined = proplists:get_value("anthropic-workspace-id", Without),
    undefined = proplists:get_value("anthropic-user-profile-id", Without).

%% The API refuses a plain `http://` request with a 400 that has no `request-id`.
%% The server here is TLS and only replays that canned answer, so this checks
%% how the 400 is decoded, not a real plaintext connection.
-doc "the 400 the API sends to a plain `http://` request gives `{http_error, ...}` with no `request_id` and the decoded body.".
http_400(Config) ->
    {error,
        {http_error, #{
            status := 400,
            body := #{
                <<"error">> := #{
                    <<"type">> := <<"invalid_request_error">>,
                    <<"message">> := <<
                        "This request was sent over HTTP. Only HTTPS is supported for API use. "
                        "Consider revoking your API key, as it was sent in plaintext over "
                        "the internet with this request."
                    >>
                }
            }
        }}} = anthropic_client_messages:create(client(Config), params()).

%% A JSON error body gives `{http_error, ...}` with status, `request-id` and the decoded body.
-doc "a 401 with a JSON body gives `{http_error, ...}` with status, `request-id` header and the decoded body.".
http_401(Config) ->
    {error,
        {http_error, #{
            status := 401,
            request_id := "req_011Cg7Y2euYt81wRFoQuwggU",
            body := #{<<"error">> := #{<<"type">> := <<"authentication_error">>}}
        }}} = anthropic_client_messages:create(client(Config), params()).

%% A non-JSON error body is kept as the raw binary.
-doc "a 500 with a plain text body keeps the raw binary.".
http_500(Config) ->
    {error, {http_error, #{status := 500, body := <<"upstream down">>}}} =
        anthropic_client_messages:create(client(Config), params()).

%% A 2xx body that is not a JSON object is an error that keeps the raw body.
-doc "a 200 with an HTML body is not a message.".
html_200(Config) ->
    {error, {invalid_response, <<"<html>proxy error</html>">>}} =
        anthropic_client_messages:create(client(Config), params()).

-doc "a 200 with truncated JSON is not a message.".
malformed_json_200(Config) ->
    {error, {invalid_response, <<"{\"id\": \"msg_01">>}} =
        anthropic_client_messages:create(client(Config), params()).

-doc "a 200 with a JSON array is not a message.".
array_200(Config) ->
    {error, {invalid_response, <<"[1, 2]">>}} =
        anthropic_client_messages:create(client(Config), params()).

-doc "a 200 with a JSON scalar is not a message.".
scalar_200(Config) ->
    {error, {invalid_response, <<"\"ok\"">>}} =
        anthropic_client_messages:create(client(Config), params()).

-doc "a 200 with no body is not a message.".
empty_200(Config) ->
    {error, {invalid_response, <<>>}} =
        anthropic_client_messages:create(client(Config), params()).

%% A redirect is returned as an error, never followed: the server in `Location`
%% (the one of the case) gets neither the API key nor the body.
-doc "a 301, 302, 303, 307 or 308 to another origin is not followed: it gives `{http_error, ...}` and the server it points to gets no request.".
redirect(Config) ->
    Target = proplists:get_value(server, Config),
    CertsDir = filename:join(filename:dirname(code:which(?MODULE)), "anthropic_https_SUITE_data"),
    Location = (maps:get(base_url, anthropic_client:config(client(Config)))) ++ "/v1/messages",
    lists:foreach(
        fun(Code) ->
            {ok, Redirector, Port} =
                anthropic_https_fixture:start_response(
                    CertsDir, {Code, [{"location", Location}], <<>>}
                ),
            {ok, Client} = anthropic_client:with_options(client(Config), #{
                base_url => "https://127.0.0.1:" ++ integer_to_list(Port)
            }),
            {error, {http_error, #{status := Code}}} = anthropic_client_messages:create(
                Client, params()
            ),
            ok = anthropic_https_fixture:stop(Redirector)
        end,
        [301, 302, 303, 307, 308]
    ),
    [] = anthropic_https_fixture:requests(Target).

%% Each required param, dropped in turn, fails before any request is sent.
-doc "`{error, _}` is returned and the server gets no request.".
missing_fields(Config) ->
    lists:foreach(
        fun(Field) ->
            {error, _} = anthropic_client_messages:create(
                client(Config), maps:remove(Field, params())
            ),
            ok
        end,
        [model, max_tokens, messages]
    ),
    [] = anthropic_https_fixture:requests(proplists:get_value(server, Config)).

%% With nothing listening, the connection failure comes back as `{error, _}`.
-doc "`{error, _}` from the transport when nothing listens.".
server_unreachable(Config) ->
    ok = anthropic_https_fixture:stop(proplists:get_value(server, Config)),
    {error, _} = anthropic_client_messages:create(client(Config), params()).

%% ===================
%% Helpers
%% ===================

client(Config) ->
    proplists:get_value(client, Config).

%% The one request the server got is `POST /v1/messages` with the headers of
%% the client and `Params` as JSON; returns it for further checks.
assert_request(Config, Params) ->
    [#{method := "POST", uri := "/v1/messages", headers := Headers, body := Body} = Request] =
        anthropic_https_fixture:requests(proplists:get_value(server, Config)),
    "application/json" = proplists:get_value("content-type", Headers),
    "Bearer sk-ant-test" = proplists:get_value("authorization", Headers),
    undefined = proplists:get_value("x-api-key", Headers),
    "2026-10-21" = proplists:get_value("anthropic-version", Headers),
    %% Decoded, so the order of the keys does not matter. Bound first, so a
    %% mismatch shows both sides in the badmatch.
    Expected = json:decode(json(Params)),
    Expected = json:decode(Body),
    [Request].

params() ->
    #{
        model => <<"claude-haiku-4-5-20251001">>,
        max_tokens => 1024,
        messages => [#{role => <<"user">>, content => <<"What is 2+2?">>}]
    }.

%% Canned answer {Code, Headers, Body} for each case. Cases that never reach
%% the server (`missing_fields`, `server_unreachable`) get a harmless empty object.
response(generic_dispatch) ->
    {Status, Headers, Body} = response(http_200),
    {Status, Headers ++ [{"set-cookie", "a=first"}, {"set-cookie", "b=second"}], Body};
response(http_200) ->
    {200,
        [
            {content_type, "application/json"},
            {"request-id", "req_011CgYEeCeEyCy68sAVLRBgf"}
            | api_headers()
        ],
        ok_body()};
response(http_400) ->
    {400, [{content_type, "application/json"}], http_only_body()};
response(http_401) ->
    {401,
        [
            {content_type, "application/json"},
            {"request-id", "req_011Cg7Y2euYt81wRFoQuwggU"}
            | auth_error_headers()
        ],
        error_body()};
response(http_500) ->
    {500, [{content_type, "text/plain"} | api_headers()], <<"upstream down">>};
response(html_200) ->
    {200, [{content_type, "text/html"}], <<"<html>proxy error</html>">>};
response(malformed_json_200) ->
    {200, [{content_type, "application/json"}], <<"{\"id\": \"msg_01">>};
response(array_200) ->
    {200, [{content_type, "application/json"}], <<"[1, 2]">>};
response(scalar_200) ->
    {200, [{content_type, "application/json"}], <<"\"ok\"">>};
response(empty_200) ->
    {200, [{content_type, "application/json"}], <<>>};
response(_) ->
    {200, [{content_type, "application/json"} | api_headers()], <<"{}">>}.

json(Term) ->
    iolist_to_binary(json:encode(Term)).

ok_body() ->
    json(#{
        <<"model">> => <<"claude-haiku-4-5-20251001">>,
        <<"id">> => <<"msg_011Cg7Y2g7E7nBAqVAqpNQau">>,
        <<"type">> => <<"message">>,
        <<"role">> => <<"assistant">>,
        <<"content">> => [#{<<"type">> => <<"text">>, <<"text">> => <<"2 + 2 = 4">>}],
        <<"container">> => null,
        <<"stop_reason">> => <<"end_turn">>,
        <<"stop_sequence">> => null,
        <<"stop_details">> => null,
        <<"usage">> => #{
            <<"input_tokens">> => 13,
            <<"cache_creation_input_tokens">> => 0,
            <<"cache_read_input_tokens">> => 0,
            <<"cache_creation">> => #{
                <<"ephemeral_5m_input_tokens">> => 0,
                <<"ephemeral_1h_input_tokens">> => 0
            },
            <<"output_tokens">> => 13,
            <<"service_tier">> => <<"standard">>,
            <<"inference_geo">> => <<"not_available">>,
            <<"speed">> => <<"standard">>
        },
        <<"diagnostics">> => null
    }).

error_body() ->
    json(#{
        <<"type">> => <<"error">>,
        <<"error">> => #{
            <<"type">> => <<"authentication_error">>,
            <<"message">> => <<"invalid x-api-key">>
        }
    }).

%% Body of the 400 the API sends to a plain `http://` request.
http_only_body() ->
    json(#{
        <<"error">> => #{
            <<"type">> => <<"invalid_request_error">>,
            <<"message">> => <<
                "This request was sent over HTTP. Only HTTPS is supported for API use. "
                "Consider revoking your API key, as it was sent in plaintext over "
                "the internet with this request."
            >>
        }
    }).

%% Headers of a real /v1/messages answer. `connection` and `content-length`
%% are left to httpd and the server; organization and workspace ids are dummies.
api_headers() ->
    [
        {"date", "Fri, 31 Dec 2029 10:07:12 GMT"},
        {"server", "cloudflare"},
        {"vary", "Accept-Encoding"},
        {"anthropic-ratelimit-input-tokens-limit", "500000"},
        {"anthropic-ratelimit-input-tokens-remaining", "500000"},
        {"anthropic-ratelimit-input-tokens-reset", "2029-12-31T10:07:12Z"},
        {"anthropic-ratelimit-output-tokens-limit", "80000"},
        {"anthropic-ratelimit-output-tokens-remaining", "80000"},
        {"anthropic-ratelimit-output-tokens-reset", "2026-10-30T10:07:12Z"},
        {"anthropic-ratelimit-requests-limit", "1000"},
        {"anthropic-ratelimit-requests-remaining", "999"},
        {"anthropic-ratelimit-requests-reset", "2029-12-31T10:07:11Z"},
        {"anthropic-ratelimit-tokens-limit", "580000"},
        {"anthropic-ratelimit-tokens-remaining", "580000"},
        {"anthropic-ratelimit-tokens-reset", "2026-10-30T10:07:12Z"},
        {"strict-transport-security", "max-age=31536000; includeSubDomains; preload"},
        {"traceresponse", "00-cefe5ba34324807f97230356fc6df42d-f7a81da48be4a0b8-01"},
        {"anthropic-organization-id", "00000000-0000-0000-0000-000000000000"},
        {"anthropic-workspace-id", "wrkspc_00000000000000000000000000"},
        {"server-timing", "x-originResponse;dur=704"},
        {"x-robots-tag", "none"},
        {"content-security-policy", "default-src 'none'; frame-ancestors 'none'"},
        {"cf-cache-status", "DYNAMIC"},
        {"cf-ray", "a5299c8ff8c4b7fb-SOF"}
    ].

%% Headers of a real 401 answer (invalid x-api-key): no rate limit or
%% organization headers, but `cache-control` and `x-should-retry`.
auth_error_headers() ->
    [
        {"cache-control", "no-store"},
        {"date", "Fri, 31 Dec 2029 10:10:21 GMT"},
        {"server", "cloudflare"},
        {"server-timing", "x-originResponse;dur="},
        {"x-should-retry", "false"},
        {"x-robots-tag", "none"},
        {"content-security-policy", "default-src 'none'; frame-ancestors 'none'"},
        {"cf-cache-status", "DYNAMIC"},
        {"cf-ray", "a529a1349baddc3a-SOF"}
    ].
