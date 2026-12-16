%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_files_SUITE).

-moduledoc "Check Files wire behavior, multipart framing and binary representations on loopback.".

-export([all/0, files_wire_and_modes/1, beta_files_scope_and_headers/1]).

-doc "Return the public Files resource tests.".
-spec all() -> [files_wire_and_modes | beta_files_scope_and_headers, ...].
all() ->
    [files_wire_and_modes, beta_files_scope_and_headers].

-doc "Check beta filters and headers, strict metadata validation and binary download bytes.".
-spec beta_files_scope_and_headers(list()) -> ok.
beta_files_scope_and_headers(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Value = #{<<"data">> => [], <<"next_page">> => null},
    Step = json_step(<<"GET">>, <<"scope_id=scope_fixture">>, Value),
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        routes => #{
            <<"/v1/files">> => [
                Step#{
                    expect := #{
                        method => <<"GET">>,
                        query => <<"scope_id=scope_fixture">>,
                        headers => #{
                            <<"anthropic-beta">> => <<"override">>,
                            <<"anthropic-workspace-id">> => <<"wrk_fixture">>
                        }
                    }
                }
            ],
            <<"/v1/files/file_fixture/content">> => [binary_step(<<0, 255, 1, 2, 3>>)],
            <<"/v1/files/file_fixture">> => [
                json_step(<<"GET">>, <<>>, #{<<"id">> => <<"file_fixture">>}),
                json_step(<<"GET">>, <<>>, #{<<"id">> => <<"file_fixture">>})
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
            {ok, Value} = anthropic_client_beta_files:list(
                Client,
                #{scope_id => <<"scope_fixture">>, betas => [<<"first">>]},
                #{
                    workspace_id => <<"wrk_fixture">>,
                    headers => [#{name => <<"Anthropic-Beta">>, value => <<"override">>}]
                }
            ),
            {ok, <<0, 255, 1, 2, 3>>} = anthropic_client_beta_files:download(
                Client, #{file_id => <<"file_fixture">>}
            ),
            File = #{file_id => <<"file_fixture">>},
            {error, {response_validation, {model_error, #{descriptor := <<"FileMetadata">>}}}} =
                anthropic_client_files:retrieve_metadata(Client, File),
            {error, {response_validation, {model_error, #{descriptor := <<"BetaFileMetadata">>}}}} =
                anthropic_client_beta_files:retrieve_metadata(Client, File),
            anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Verify page, metadata, deletion, upload and download without a service account.".
-spec files_wire_and_modes(list()) -> ok.
files_wire_and_modes(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Metadata = #{<<"id">> => <<"file_fixture">>, <<"type">> => <<"file">>},
    Page = #{<<"data">> => [Metadata], <<"next_page">> => <<"page_second">>},
    Last = #{<<"data">> => [], <<"next_page">> => null},
    File = <<0, 255, 1, 2, 3>>,
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        observer => self(),
        routes => #{
            <<"/v1/files">> => [
                json_step(<<"GET">>, <<>>, Page),
                json_step(<<"GET">>, <<"page=page_second">>, Last),
                json_step(<<"POST">>, <<>>, Metadata)
            ],
            <<"/v1/files/file_fixture">> => [
                json_step(<<"GET">>, <<>>, Metadata), json_step(<<"DELETE">>, <<>>, Metadata)
            ],
            <<"/v1/files/file_fixture/content">> => [binary_step(File), binary_step(File)]
        }
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)),
            api_key => "fixture",
            max_retries => 0
        }),
        try
            assert_files(Client, Fixture, Metadata, File)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Assert the exact body bytes and inspect the actual upload captured by Cowboy.".
-spec assert_files(
    anthropic_client:client(), map(), #{binary() => json:decode_value()}, binary()
) -> ok.
assert_files(Client, Fixture, Metadata, File) ->
    Params = #{file_id => <<"file_fixture">>},
    {ok, FirstPage} = anthropic_client_files:list(Client, #{}, #{mode => page}),
    [Metadata] = anthropic_page:items(FirstPage),
    {ok, LastPage} = anthropic_page:next(FirstPage),
    [] = anthropic_page:items(LastPage),
    {ok, Metadata} = anthropic_client_files:retrieve_metadata(Client, Params),
    {ok, File} = anthropic_client_files:download(Client, Params),
    {ok, Raw} = anthropic_client_files:download(Client, Params, #{mode => raw}),
    File = anthropic_response:body(Raw),
    {ok, Metadata} = anthropic_client_files:upload(
        Client,
        #{
            file => #{filename => <<"fixture.bin">>, source => #{bytes => File}},
            expires_in_seconds => 7200
        },
        #{extra_json => #{<<"expires_in_seconds">> => 3600}}
    ),
    {ok, Metadata} = anthropic_client_files:delete(Client, Params),
    Body =
        receive
            {fixture_request, _, #{method := <<"POST">>, path := <<"/v1/files">>, body := Bytes}} ->
                Bytes
        after 1000 ->
            ct:fail(upload_capture_missing)
        end,
    {_, _} = binary:match(Body, <<"filename=\"fixture.bin\"">>),
    {_, _} = binary:match(Body, File),
    {_, _} = binary:match(Body, <<"name=\"expires_in_seconds\"">>),
    {_, _} = binary:match(Body, <<"\r\n\r\n3600\r\n">>),
    nomatch = binary:match(Body, <<"\r\n\r\n7200\r\n">>),
    anthropic_https_fixture:assert_complete(Fixture).

-type fixture_step() :: #{
    expect := #{method := binary(), query => binary(), headers => #{binary() => binary()}},
    response := #{status := 200, headers := #{binary() => binary()}, body := binary()}
}.

-doc "Describe one JSON response for the specified method and query.".
-spec json_step(binary(), binary(), #{binary() => json:decode_value()}) -> fixture_step().
json_step(Method, Query, Value) ->
    #{
        expect => #{method => Method, query => Query},
        response => #{
            status => 200,
            headers => #{<<"content-type">> => <<"application/json">>},
            body => iolist_to_binary(json:encode(Value))
        }
    }.

-doc "Capture the pinned binary Accept header and return bytes that are invalid UTF-8.".
-spec binary_step(<<_:40>>) ->
    #{
        expect := #{method := <<_:24>>, headers := #{<<_:48>> => <<_:144>>}},
        response := #{status := 200, headers := #{<<_:96>> => <<_:144>>}, body := <<_:40>>}
    }.
binary_step(Bytes) ->
    #{
        expect => #{method => <<"GET">>, headers => #{<<"accept">> => <<"application/binary">>}},
        response => #{
            status => 200,
            headers => #{<<"content-type">> => <<"application/binary">>},
            body => Bytes
        }
    }.
