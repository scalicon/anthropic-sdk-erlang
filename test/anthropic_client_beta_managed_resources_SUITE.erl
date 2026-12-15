%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT

-module(anthropic_client_beta_managed_resources_SUITE).

-moduledoc "Verify selected managed resource bindings with loopback wire observations.".

-export([all/0, managed_resource_routes/1, memory_record_locations/1, plugin_download_query/1]).

-doc "Return the loopback managed resources case.".
-spec all() -> [managed_resource_routes | memory_record_locations | plugin_download_query, ...].
all() ->
    [managed_resource_routes, memory_record_locations, plugin_download_query].

-doc "Plugin version download binds the plugin ID in the path and keeps only the optional organization in the query.".
-spec plugin_download_query(list()) -> ok.
plugin_download_query(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Bytes = <<0, 255, 1>>,
    Reply = #{
        status => 200,
        headers => #{<<"content-type">> => <<"application/octet-stream">>},
        body => Bytes
    },
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        routes => #{
            <<"/v1/organizations/plugins/plugin_fixture/versions/1.0.0/content">> => [
                #{expect => #{method => <<"GET">>, query => <<>>}, response => Reply},
                #{
                    expect => #{method => <<"GET">>, query => <<"organization_id=org_fixture">>},
                    response => Reply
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
            Params = #{plugin_id => <<"plugin_fixture">>, version => <<"1.0.0">>},
            Resource = anthropic_client_beta_organization_plugins_versions,
            {ok, Bytes} = Resource:download(Client, Params),
            {ok, Raw} = Resource:download(
                Client, Params#{organization_id => <<"org_fixture">>}, #{mode => raw}
            ),
            Bytes = anthropic_response:body(Raw),
            anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Verify that record paths are JSON values and view and precondition fields use their declared locations.".
-spec memory_record_locations(list()) -> ok.
memory_record_locations(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Value = #{<<"id">> => <<"record_fixture">>},
    Response = #{
        status => 200,
        headers => #{<<"content-type">> => <<"application/json">>},
        body => iolist_to_binary(json:encode(Value))
    },
    Digest = binary:copy(<<"a">>, 64),
    Collection = <<"/v1/memory_stores/store_fixture/memories">>,
    Member = <<"/v1/memory_stores/store_fixture/memories/record_fixture">>,
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        observer => self(),
        routes => #{
            Collection => [
                #{
                    expect => #{
                        method => <<"POST">>,
                        query => <<"view=basic">>,
                        headers => #{<<"anthropic-beta">> => <<"agent-memory-2026-07-22">>}
                    },
                    response => Response
                }
            ],
            Member => [
                #{
                    expect => #{
                        method => <<"DELETE">>,
                        query => <<"expected_content_sha256=", Digest/binary>>,
                        body => <<>>
                    },
                    response => Response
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
            Params = #{
                memory_store_id => <<"store_fixture">>,
                path => <<"/test/file.md">>,
                content => null,
                view => <<"basic">>
            },
            lists:foreach(
                fun(Path) ->
                    {error, {model_error, #{reason := invalid_type, path := [<<"path">>]}}} =
                        anthropic_client_beta_memory_stores_memories:create(
                            Client, Params#{path := Path}, #{validation => strict}
                        )
                end,
                [<<"/test", 0, "/file.md">>, <<"/test//file.md">>]
            ),
            {error, {model_error, #{reason := invalid_json, path := []}}} =
                anthropic_client_beta_memory_stores_memories:create(
                    Client, Params#{path := <<"/test/", 255>>}, #{validation => strict}
                ),
            {ok, Value} = anthropic_client_beta_memory_stores_memories:create(Client, Params, #{
                validation => strict
            }),
            receive
                {fixture_request, _, #{path := Collection, body := Body}} ->
                    #{<<"path">> := <<"/test/file.md">>, <<"content">> := null} =
                        Fields = json:decode(Body),
                    2 = map_size(Fields)
            after 1000 ->
                ct:fail(memory_capture_missing)
            end,
            {ok, Value} = anthropic_client_beta_memory_stores_memories:delete(Client, #{
                memory_store_id => <<"store_fixture">>,
                memory_id => <<"record_fixture">>,
                expected_content_sha256 => Digest
            }),
            anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Check agent versions, deployment triggers, run filters and Dream JSON payloads.".
-spec managed_resource_routes(list()) -> ok.
managed_resource_routes(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Agent = #{<<"id">> => <<"agent_fixture">>, <<"version">> => 2},
    Run = #{<<"id">> => <<"run_fixture">>},
    Dream = #{<<"id">> => <<"dream_fixture">>},
    Empty = #{<<"data">> => [], <<"next_page">> => null},
    Foundation = #{
        <<"inputs">> => [
            #{<<"type">> => <<"sessions">>, <<"session_ids">> => [<<"session_fixture">>]}
        ],
        <<"model">> => <<"fixture">>
    },
    Routes = [
        #{
            path => <<"/v1/agents/agent_fixture">>,
            expect => #{
                method => <<"GET">>,
                query => <<"version=2">>,
                headers => #{<<"anthropic-beta">> => <<"fixture,managed-agents-2026-04-01">>}
            },
            value => Agent
        },
        #{
            path => <<"/v1/agents/agent_fixture/versions">>,
            expect => #{method => <<"GET">>, query => <<"limit=2">>},
            value => Empty
        },
        #{
            path => <<"/v1/deployments/deployment_fixture/run">>,
            expect => #{
                method => <<"POST">>,
                headers => #{<<"anthropic-beta">> => <<"managed-agents-2026-04-01">>}
            },
            value => Run
        },
        #{
            path => <<"/v1/deployment_runs">>,
            expect => #{
                method => <<"GET">>, query => <<"created_at%5Bgte%5D=2026-12-01&has_error=false">>
            },
            value => Empty
        },
        #{
            path => <<"/v1/dreams">>,
            expect => #{
                method => <<"POST">>,
                body => iolist_to_binary(json:encode(Foundation)),
                headers => #{<<"anthropic-beta">> => <<"explicit-fixture">>}
            },
            value => Dream
        },
        #{
            path => <<"/v1/organizations/external_storage">>,
            expect => #{
                method => <<"GET">>,
                query => <<"user_profile_ids%5B%5D=profile_a&user_profile_ids%5B%5D=profile_b">>,
                headers => #{<<"anthropic-beta">> => <<"efs-2026-10-01">>}
            },
            value => Empty
        }
    ],
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        routes => maps:from_list([
            {Path, [
                #{
                    expect => Expect,
                    response => #{
                        status => 200,
                        headers => #{<<"content-type">> => <<"application/json">>},
                        body => iolist_to_binary(json:encode(Value))
                    }
                }
            ]}
         || #{path := Path, expect := Expect, value := Value} <- Routes
        ])
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)),
            api_key => "fixture",
            max_retries => 0
        }),
        try
            {ok, Agent} = anthropic_client_beta_agents:retrieve(Client, #{
                agent_id => <<"agent_fixture">>, version => 2, betas => [<<"fixture">>]
            }),
            {ok, Empty} = anthropic_client_beta_agents_versions:list(Client, #{
                agent_id => <<"agent_fixture">>, limit => 2
            }),
            {ok, Run} = anthropic_client_beta_deployments:run(Client, #{
                deployment_id => <<"deployment_fixture">>
            }),
            {ok, Empty} = anthropic_client_beta_deployment_runs:list(Client, #{
                created_at_gte => <<"2026-12-01">>, has_error => false
            }),
            {ok, Dream} = anthropic_client_beta_dreams:create(
                Client,
                #{
                    inputs => [#{type => <<"sessions">>, session_ids => [<<"session_fixture">>]}],
                    model => <<"fixture">>
                },
                #{
                    validation => strict,
                    headers => [#{name => <<"anthropic-beta">>, value => <<"explicit-fixture">>}]
                }
            ),
            Storage = anthropic_client_beta_organization_external_storage,
            {error, {model_error, #{path := [<<"user_profile_ids">>]}}} = Storage:list(Client, #{
                user_profile_ids => lists:duplicate(11, <<"profile_a">>)
            }),
            {ok, Empty} = Storage:list(Client, #{
                user_profile_ids => [<<"profile_a">>, <<"profile_b">>]
            }),
            anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.
