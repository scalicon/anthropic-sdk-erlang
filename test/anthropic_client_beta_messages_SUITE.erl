%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_messages_SUITE).

-moduledoc "Check beta-only payloads, header precedence and structured format conflicts.".

-export([all/0, beta_payloads/1, beta_batch_results_hops/1, beta_raw_parse/1]).

-doc "List the local beta Messages cases.".
-spec all() -> [beta_payloads | beta_batch_results_hops | beta_raw_parse, ...].
all() ->
    [beta_payloads, beta_batch_results_hops, beta_raw_parse].

-doc "Defer structured projection until requested, preserving raw bytes and the selected descriptor.".
-spec beta_raw_parse(list()) -> ok.
beta_raw_parse(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Text = <<"{\"type\":\"wrong\"}">>,
    Message = #{<<"content">> => [#{<<"type">> => <<"text">>, <<"text">> => Text}]},
    Body = iolist_to_binary(json:encode(Message)),
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        routes => #{
            <<"/v1/messages">> => [
                #{
                    expect => #{method => <<"POST">>},
                    response => #{
                        status => 200,
                        headers => #{<<"content-type">> => <<"application/json">>},
                        body => Body
                    }
                }
            ]
        }
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)), api_key => "fixture"
        }),
        try
            Params = #{model => <<"model-fixture">>, max_tokens => 12, messages => []},
            Format = #{descriptor => <<"DeletedSkill">>},
            {ok, Response} = anthropic_client_beta_messages:parse(Client, Params, #{
                mode => raw, output_format => Format
            }),
            Body = anthropic_response:body(Response),
            {ok, Message, _} = anthropic_response:parse(Response, json),
            {error, {structured_output_error, #{index := 0, partial := #{message := Message}}}} =
                anthropic_response:parse(Response, structured_output),
            ok = anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Keep the lookup and download distinct, including headers, overrides and returned metadata.".
-spec beta_batch_results_hops(list()) -> ok.
beta_batch_results_hops(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Workspace = #{<<"anthropic-workspace-id">> => <<"wrk_fixture">>},
    Lookup = <<"/v1/messages/batches/batch_fixture">>,
    Download = <<"/files/batch_fixture">>,
    Response = #{
        status => 200,
        headers => #{<<"content-type">> => <<"application/json">>, <<"request-id">> => <<"first">>},
        body => <<"{\"results_url\":\"/files/{message_batch_id}\"}">>
    },
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        observer => self(),
        routes => #{
            Lookup => [
                #{
                    expect => #{method => <<"GET">>, query => <<>>, headers => Workspace},
                    response => Response
                }
            ],
            Download => [
                #{
                    expect => #{
                        method => <<"GET">>,
                        query => <<"fixture=download">>,
                        headers => Workspace#{
                            <<"anthropic-beta">> => <<"fixture">>,
                            <<"accept">> => <<"application/binary">>
                        }
                    },
                    response => #{
                        status => 200,
                        headers => #{
                            <<"content-type">> => <<"application/binary">>,
                            <<"request-id">> => <<"second">>
                        },
                        body => <<"{\"custom_id\":\"record\"}\n">>
                    }
                }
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
            {ok, #{value := [#{<<"custom_id">> := <<"record">>}], metadata := Metadata}} =
                anthropic_client_beta_messages_batches:results(
                    Client,
                    #{message_batch_id => <<"batch_fixture">>, betas => [<<"fixture">>]},
                    #{
                        workspace_id => <<"wrk_fixture">>,
                        mode => with_metadata,
                        query => [#{name => <<"fixture">>, value => <<"download">>}]
                    }
                ),
            #{request_id := <<"second">>} = Metadata,
            receive
                {fixture_request, _, #{path := Lookup, headers := Headers}} ->
                    false = maps:is_key(<<"anthropic-beta">>, Headers)
            after 1000 ->
                ct:fail(missing_lookup)
            end,
            anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Capture the remote MCP definition and the explicitly false stream flag on the wire.".
-spec beta_payloads(list()) -> ok.
beta_payloads(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Server = #{type => url, name => <<"fixture">>, url => <<"https://fixture.invalid/mcp">>},
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        observer => self(),
        routes => #{
            <<"/v1/messages">> => [answer(create)],
            <<"/v1/messages/count_tokens">> => [answer(count)]
        }
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)),
            api_key => "fixture",
            max_retries => 0
        }),
        try
            Count = #{
                messages => [],
                model => <<"fixture">>,
                mcp_servers => [Server],
                betas => [<<"fixture">>]
            },
            Create = Count#{max_tokens => 20, stream => false},
            Options = #{
                validation => strict,
                headers => [#{name => <<"anthropic-beta">>, value => <<"override">>}]
            },
            {error, {invalid_option, output_format_conflict}} =
                anthropic_client_beta_messages:parse(
                    Client,
                    Create#{output_config => #{format => #{}}},
                    Options#{output_format => #{descriptor => <<"Message">>}}
                ),
            {ok, #{<<"content">> := []}} = anthropic_client_beta_messages:create(
                Client, Create, Options
            ),
            #{<<"stream">> := false, <<"mcp_servers">> := [Captured]} = capture(create),
            #{<<"type">> := <<"url">>, <<"name">> := <<"fixture">>} = Captured,
            {ok, #{<<"input_tokens">> := 4}} = anthropic_client_beta_messages:count_tokens(
                Client, Count, Options
            ),
            #{<<"mcp_servers">> := [Captured]} = capture(count),
            anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Require the explicit header to replace the named beta list on every request.".
-spec answer(create | count) ->
    #{
        expect := #{method := <<_:32>>, headers := #{<<_:112>> => <<_:64>>}},
        response := #{status := 200, headers := #{<<_:96>> => <<_:128>>}, body := <<_:112, _:_*32>>}
    }.
answer(Operation) ->
    Body =
        case Operation of
            create -> <<"{\"content\":[]}">>;
            count -> <<"{\"input_tokens\":4}">>
        end,
    #{
        expect => #{method => <<"POST">>, headers => #{<<"anthropic-beta">> => <<"override">>}},
        response => #{
            status => 200,
            headers => #{<<"content-type">> => <<"application/json">>},
            body => Body
        }
    }.

-doc "Read the actual fixture capture for the completed request.".
-spec capture(create | count) -> json:decode_value().
capture(Operation) ->
    Path =
        case Operation of
            create -> <<"/v1/messages">>;
            count -> <<"/v1/messages/count_tokens">>
        end,
    receive
        {fixture_request, _, #{path := Path, body := Bytes}} ->
            json:decode(Bytes)
    after 1000 ->
        ct:fail({missing_capture, Path})
    end.
