%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_managed_resources_SUITE).

-moduledoc "Verify selected managed resource bindings with loopback wire observations.".

-export([all/0, managed_resource_routes/1, memory_record_locations/1, plugin_download_query/1]).
-export([strict_agent_responses/1]).

-doc "Return the loopback managed resources case.".
-spec all() ->
    [
        managed_resource_routes
        | memory_record_locations
        | plugin_download_query
        | strict_agent_responses,
        ...
    ].
all() ->
    [
        managed_resource_routes,
        memory_record_locations,
        plugin_download_query,
        strict_agent_responses
    ].

-doc "Reject malformed agent metadata and version-list items using the appropriate response models.".
-spec strict_agent_responses(list()) -> ok.
strict_agent_responses(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Path = <<"/v1/agents/agent_fixture">>,
    Agent = #{<<"id">> => <<"agent_fixture">>},
    Run = agent_reply(#{<<"id">> => <<"run_fixture">>}),
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        routes => #{
            Path => lists:duplicate(2, agent_reply(Agent)),
            <<Path/binary, "/versions">> => lists:duplicate(
                2, agent_reply(#{<<"data">> => [Agent]})
            ),
            <<"/v1/deployments/deployment_fixture/run">> => [
                Run#{expect := #{method => <<"POST">>}}
            ],
            <<"/v1/deployment_runs/run_fixture">> => [Run],
            <<"/v1/dreams/dream_fixture">> => [agent_reply(#{<<"id">> => <<"dream_fixture">>})],
            <<"/v1/vaults/vault_fixture/credentials/credential_fixture/mcp_oauth_validate">> => [
                Run#{expect := #{method => <<"POST">>}}
            ],
            <<"/v1/organizations/webhooks/webhook_fixture/regenerate_signing_secret">> => [
                Run#{expect := #{method => <<"POST">>}}
            ],
            <<"/v1/compliance/review/cases/case_fixture">> => [Run],
            <<"/v1/tunnels/tunnel_fixture/reveal_token">> => [
                Run#{expect := #{method => <<"POST">>}}
            ],
            <<"/v1/organizations/compliance_settings">> => [Run, Run],
            <<"/v1/organizations/api_keys/key_fixture">> => [Run, Run],
            <<"/v1/organizations/invites/invite_fixture">> => [
                Run, Run#{expect := #{method => <<"DELETE">>}}
            ],
            <<"/v1/organizations/workspaces/workspace_fixture">> => [Run, Run],
            <<"/v1/organizations/workspaces/workspace_fixture/members/user_fixture">> => [Run],
            <<"/v1/organizations/workspaces/workspace_fixture/service_accounts/service_fixture">> => [
                Run#{expect := #{method => <<"DELETE">>}}
            ],
            <<"/v1/organizations/rate_limits">> => [Run],
            <<"/v1/organizations/workspaces/workspace_fixture/rate_limits">> => [Run],
            <<"/v1/organizations/external_storage">> => [Run],
            <<"/v1/organizations/me">> => [Run, Run],
            <<"/v1/organizations/spend_limits/effective">> => [Run, Run],
            <<"/v1/organizations/spend_limit_increase_requests/request_fixture">> => [Run],
            <<"/v1/organizations/plugin_marketplaces">> => [Run],
            <<"/v1/user_profiles/profile_fixture">> => [Run, Run],
            <<"/v1/organizations/federation_issuers/issuer_fixture">> => [Run, Run],
            <<"/v1/organizations/rbac_groups/group_fixture">> => [Run, Run],
            <<"/v1/organizations/rbac_roles/role_fixture/permissions">> => [Run],
            <<"/v1/organizations/service_accounts/service_fixture">> => [Run, Run],
            <<"/v1/organizations/service_accounts/service_fixture/workspaces">> => [Run],
            <<"/v1/organizations/claude_tag/bundles/bundle_fixture/targets/target_fixture">> => [
                Run
            ],
            <<"/v1/organizations/claude_code/managed_settings/configuration">> => [Run],
            <<"/v1/organizations/federation_rules/rule_fixture/workspaces">> => [Run],
            <<"/v1/organizations/external_keys/external_fixture/validate">> =>
                lists:duplicate(2, Run#{expect := #{method => <<"POST">>}}),
            <<"/v1/organizations/telemetry_destinations/destination_fixture/test">> => [
                Run#{expect := #{method => <<"POST">>}}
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
            Params = #{agent_id => <<"agent_fixture">>},
            {error,
                {response_validation, {model_error, #{descriptor := <<"BetaManagedAgentsAgent">>}}}} =
                anthropic_client_beta_agents:retrieve(Client, Params),
            {error, {response_validation, {model_error, #{descriptor := <<"Beta.Agents.Page">>}}}} =
                anthropic_client_beta_agents_versions:list(Client, Params),
            {error,
                {response_validation,
                    {model_error, #{descriptor := <<"BetaManagedAgentsBedrockAgent">>}}}} =
                anthropic_client_beta_bedrock_agents:retrieve(Client, Params),
            {error,
                {response_validation,
                    {model_error, #{descriptor := <<"Beta.Bedrock.Agents.Page">>}}}} =
                anthropic_client_beta_bedrock_agents_versions:list(Client, Params),
            ok = assert_strict_workflow_responses(Client),
            ok = assert_strict_compliance_and_tunnel(Client),
            ok = assert_strict_organization_models(Client),
            {error, {response_validation, {model_error, #{descriptor := <<"OrganizationInfo">>}}}} =
                anthropic_client_organization:retrieve(Client, #{}),
            {error, {response_validation, {model_error, #{descriptor := <<"BetaOrganization">>}}}} =
                anthropic_client_beta_organization:retrieve(Client, #{}),
            ok = assert_strict_rate_limits(Client),
            ok = assert_strict_spend_limits(Client),
            ok = assert_strict_integrations(Client),
            ok = assert_strict_marketplaces_and_profiles(Client),
            ok = assert_strict_federation(Client),
            ok = assert_strict_rbac(Client),
            ok = assert_strict_service_accounts(Client),
            ok = assert_strict_claude_settings(Client),
            anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Check the separate models selected by deployment launch, run lookup and Dream lookup.".
-spec assert_strict_workflow_responses(anthropic_client:client()) -> ok.
assert_strict_workflow_responses(Client) ->
    {error,
        {response_validation, {model_error, #{descriptor := <<"BetaManagedAgentsDeploymentRun">>}}}} =
        anthropic_client_beta_deployments:run(Client, #{deployment_id => <<"deployment_fixture">>}),
    {error,
        {response_validation, {model_error, #{descriptor := <<"BetaManagedAgentsDeploymentRun">>}}}} =
        anthropic_client_beta_deployment_runs:retrieve(Client, #{
            deployment_run_id => <<"run_fixture">>
        }),
    {error, {response_validation, {model_error, #{descriptor := <<"BetaDream">>}}}} =
        anthropic_client_beta_dreams:retrieve(Client, #{dream_id => <<"dream_fixture">>}),
    {error,
        {response_validation,
            {model_error, #{descriptor := <<"BetaManagedAgentsCredentialValidation">>}}}} =
        anthropic_client_beta_vaults_credentials:mcp_oauth_validate(Client, #{
            vault_id => <<"vault_fixture">>, credential_id => <<"credential_fixture">>
        }),
    {error,
        {response_validation,
            {model_error, #{descriptor := <<"BetaOrganizationWebhookEndpointSigningSecret">>}}}} =
        anthropic_client_beta_organization_webhooks:regenerate_signing_secret(Client, #{
            webhook_endpoint_id => <<"webhook_fixture">>
        }),
    ok.

-doc "Reject malformed compliance cases and tunnel-token replies using their own descriptors.".
-spec assert_strict_compliance_and_tunnel(anthropic_client:client()) -> ok.
assert_strict_compliance_and_tunnel(Client) ->
    {error, {response_validation, {model_error, #{descriptor := <<"BetaComplianceReviewCase">>}}}} =
        anthropic_client_beta_compliance_review_cases:retrieve(Client, #{
            case_id => <<"case_fixture">>
        }),
    {error, {response_validation, {model_error, #{descriptor := <<"BetaTunnelToken">>}}}} =
        anthropic_client_beta_tunnels:reveal_token(Client, #{tunnel_id => <<"tunnel_fixture">>}),
    ok.

-doc "Check that stable and beta administration calls use distinct response models.".
-spec assert_strict_organization_models(anthropic_client:client()) -> ok.
assert_strict_organization_models(Client) ->
    {error,
        {response_validation, {model_error, #{descriptor := <<"OrganizationComplianceSettings">>}}}} =
        anthropic_client_organization_compliance_settings:retrieve(Client, #{}),
    {error, {response_validation, {model_error, #{descriptor := <<"BetaComplianceSettings">>}}}} =
        anthropic_client_beta_organization_compliance_settings:retrieve(Client, #{}),
    Params = #{api_key_id => <<"key_fixture">>},
    {error, {response_validation, {model_error, #{descriptor := <<"APIKey">>}}}} =
        anthropic_client_organization_api_keys:retrieve(Client, Params),
    {error, {response_validation, {model_error, #{descriptor := <<"BetaAPIKey">>}}}} =
        anthropic_client_beta_organization_api_keys:retrieve(Client, Params),
    Invite = #{invite_id => <<"invite_fixture">>},
    {error, {response_validation, {model_error, #{descriptor := <<"OrganizationInvite">>}}}} =
        anthropic_client_organization_invites:retrieve(Client, Invite),
    {error,
        {response_validation,
            {model_error, #{descriptor := <<"Beta.Organization.InviteDeleteResponse">>}}}} =
        anthropic_client_beta_organization_invites:delete(Client, Invite),
    Workspace = #{workspace_id => <<"workspace_fixture">>},
    {error, {response_validation, {model_error, #{descriptor := <<"Workspace">>}}}} =
        anthropic_client_organization_workspaces:retrieve(Client, Workspace),
    {error, {response_validation, {model_error, #{descriptor := <<"BetaWorkspace">>}}}} =
        anthropic_client_beta_organization_workspaces:retrieve(Client, Workspace),
    {error, {response_validation, {model_error, #{descriptor := <<"BetaWorkspaceMember">>}}}} =
        anthropic_client_beta_organization_workspaces_members:retrieve(
            Client, Workspace#{user_id => <<"user_fixture">>}
        ),
    {error,
        {response_validation,
            {model_error, #{
                descriptor := <<"Beta.Organization.Workspaces.ServiceAccountRemoveResponse">>
            }}}} =
        anthropic_client_beta_organization_workspaces_service_accounts:remove(
            Client, Workspace#{service_account_id => <<"service_fixture">>}
        ),
    ok.

-doc "Reject invalid rate-limit envelopes for the organization and workspace resource paths.".
-spec assert_strict_rate_limits(anthropic_client:client()) -> ok.
assert_strict_rate_limits(Client) ->
    {error,
        {response_validation, {model_error, #{descriptor := <<"Organization.RateLimits.Page">>}}}} =
        anthropic_client_organization_rate_limits:list(Client, #{}),
    {error,
        {response_validation,
            {model_error, #{descriptor := <<"Beta.Organization.Workspaces.RateLimits.Page">>}}}} =
        anthropic_client_beta_organization_workspaces_rate_limits:list(
            Client, #{workspace_id => <<"workspace_fixture">>}
        ),
    ok.

-doc "Use distinct strict models for storage pages and telemetry destination test responses.".
-spec assert_strict_integrations(anthropic_client:client()) -> ok.
assert_strict_integrations(Client) ->
    {error,
        {response_validation,
            {model_error, #{descriptor := <<"Beta.Organization.ExternalStorage.Page">>}}}} =
        anthropic_client_beta_organization_external_storage:list(Client, #{}),
    {error,
        {response_validation,
            {model_error, #{descriptor := <<"BetaTelemetryDestinationTestResponse">>}}}} =
        anthropic_client_beta_organization_telemetry_destinations:test(
            Client, #{destination_id => <<"destination_fixture">>}
        ),
    Key = #{external_key_id => <<"external_fixture">>},
    {error,
        {response_validation,
            {model_error, #{descriptor := <<"Organization.ExternalKeyValidateResponse">>}}}} =
        anthropic_client_organization_external_keys:validate(Client, Key),
    {error,
        {response_validation,
            {model_error, #{descriptor := <<"Beta.Organization.ExternalKeyValidateResponse">>}}}} =
        anthropic_client_beta_organization_external_keys:validate(Client, Key),
    ok.

-doc "Select separate issuer models and reject a malformed Federation workspace page.".
-spec assert_strict_federation(anthropic_client:client()) -> ok.
assert_strict_federation(Client) ->
    Issuer = #{federation_issuer_id => <<"issuer_fixture">>},
    {error, {response_validation, {model_error, #{descriptor := <<"FederationIssuer">>}}}} =
        anthropic_client_organization_federation_issuers:retrieve(Client, Issuer),
    {error, {response_validation, {model_error, #{descriptor := <<"BetaFederationIssuer">>}}}} =
        anthropic_client_beta_organization_federation_issuers:retrieve(Client, Issuer),
    {error,
        {response_validation,
            {model_error, #{descriptor := <<"Beta.Organization.Federation.Rules.Workspaces.Page">>}}}} =
        anthropic_client_beta_organization_federation_rules_workspaces:list(
            Client, #{federation_rule_id => <<"rule_fixture">>}
        ),
    ok.

-doc "Verify separate strict RBAC group models and the beta role-permissions page binding.".
-spec assert_strict_rbac(anthropic_client:client()) -> ok.
assert_strict_rbac(Client) ->
    Group = #{rbac_group_id => <<"group_fixture">>},
    {error, {response_validation, {model_error, #{descriptor := <<"RBACGroup">>}}}} =
        anthropic_client_organization_rbac_groups:retrieve(Client, Group),
    {error, {response_validation, {model_error, #{descriptor := <<"BetaRBACGroup">>}}}} =
        anthropic_client_beta_organization_rbac_groups:retrieve(Client, Group),
    {error,
        {response_validation,
            {model_error, #{descriptor := <<"Beta.Organization.RBAC.Roles.Permissions.Page">>}}}} =
        anthropic_client_beta_organization_rbac_roles_permissions:list(
            Client, #{rbac_role_id => <<"role_fixture">>}
        ),
    ok.

-doc "Use separate service-account response models and a workspace membership page model.".
-spec assert_strict_service_accounts(anthropic_client:client()) -> ok.
assert_strict_service_accounts(Client) ->
    Params = #{service_account_id => <<"service_fixture">>},
    {error, {response_validation, {model_error, #{descriptor := <<"ServiceAccount">>}}}} =
        anthropic_client_organization_service_accounts:retrieve(Client, Params),
    {error, {response_validation, {model_error, #{descriptor := <<"BetaServiceAccount">>}}}} =
        anthropic_client_beta_organization_service_accounts:retrieve(Client, Params),
    {error,
        {response_validation,
            {model_error, #{descriptor := <<"Beta.Organization.ServiceAccounts.Workspaces.Page">>}}}} =
        anthropic_client_beta_organization_service_accounts_workspaces:list(Client, Params),
    ok.

-doc "Validate the discriminated tag target and the managed configuration with their own models.".
-spec assert_strict_claude_settings(anthropic_client:client()) -> ok.
assert_strict_claude_settings(Client) ->
    {error, {response_validation, {model_error, #{descriptor := <<"BetaClaudeTagBundleTarget">>}}}} =
        anthropic_client_beta_organization_claude_tag_bundles_targets:retrieve(
            Client, #{bundle_id => <<"bundle_fixture">>, target_id => <<"target_fixture">>}
        ),
    {error,
        {response_validation,
            {model_error, #{descriptor := <<"BetaClaudeCodeManagedSettingsConfiguration">>}}}} =
        anthropic_client_beta_organization_claude_code_managed_settings_configuration:retrieve(
            Client, #{}
        ),
    ok.

-doc "Check strict marketplace pagination and both response models for the shared profile route.".
-spec assert_strict_marketplaces_and_profiles(anthropic_client:client()) -> ok.
assert_strict_marketplaces_and_profiles(Client) ->
    {error,
        {response_validation,
            {model_error, #{descriptor := <<"Beta.Organization.PluginMarketplaces.Page">>}}}} =
        anthropic_client_beta_organization_plugin_marketplaces:list(Client, #{}),
    Params = #{user_profile_id => <<"profile_fixture">>},
    {error, {response_validation, {model_error, #{descriptor := <<"UserProfile">>}}}} =
        anthropic_client_user_profiles:retrieve(Client, Params),
    {error, {response_validation, {model_error, #{descriptor := <<"BetaUserProfile">>}}}} =
        anthropic_client_beta_user_profiles:retrieve(Client, Params),
    ok.

-doc "Check strict spend-summary pages and the beta increase request lookup model.".
-spec assert_strict_spend_limits(anthropic_client:client()) -> ok.
assert_strict_spend_limits(Client) ->
    {error,
        {response_validation,
            {model_error, #{descriptor := <<"Organization.SpendLimits.Effective.Page">>}}}} =
        anthropic_client_organization_spend_limits_effective:list(Client, #{}),
    {error,
        {response_validation,
            {model_error, #{descriptor := <<"Beta.Organization.SpendLimits.Effective.Page">>}}}} =
        anthropic_client_beta_organization_spend_limits_effective:list(Client, #{}),
    {error,
        {response_validation, {model_error, #{descriptor := <<"BetaSpendLimitIncreaseRequest">>}}}} =
        anthropic_client_beta_organization_spend_limits_increase_requests:retrieve(
            Client, #{spend_limit_increase_request_id => <<"request_fixture">>}
        ),
    ok.

-doc "Return a fixture JSON response to a managed resource GET.".
-spec agent_reply(#{binary() => json:decode_value()}) ->
    #{
        expect := #{method := binary()},
        response := #{status := 200, headers := #{binary() => binary()}, body := binary()}
    }.
agent_reply(Value) ->
    #{
        expect => #{method => <<"GET">>},
        response => #{
            status => 200,
            headers => #{<<"content-type">> => <<"application/json">>},
            body => iolist_to_binary(json:encode(Value))
        }
    }.

-doc "Plugin version download binds the plugin ID in the path and keeps only the optional organization in the query.".
-spec plugin_download_query(list()) -> ok.
plugin_download_query(_) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Bytes = <<0, 255, 1>>,
    Version = <<"/v1/organizations/plugins/plugin_fixture/versions/1.0.0">>,
    Reply = #{
        status => 200,
        headers => #{<<"content-type">> => <<"application/octet-stream">>},
        body => Bytes
    },
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        routes => #{
            Version => [agent_reply(#{<<"id">> => <<"incomplete_version">>})],
            <<"/v1/organizations/plugins/plugin_fixture/versions">> => [
                agent_reply(#{<<"data">> => [#{}]})
            ],
            <<Version/binary, "/content">> => [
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
            max_retries => 0,
            strict_response_validation => true
        }),
        try
            Params = #{plugin_id => <<"plugin_fixture">>, version => <<"1.0.0">>},
            Resource = anthropic_client_beta_organization_plugins_versions,
            {ok, Bytes} = Resource:download(Client, Params),
            {ok, Raw} = Resource:download(
                Client, Params#{organization_id => <<"org_fixture">>}, #{mode => raw}
            ),
            Bytes = anthropic_response:body(Raw),
            {error, {response_validation, {model_error, #{descriptor := <<"BetaPluginVersion">>}}}} =
                Resource:retrieve(Client, Params),
            {error,
                {response_validation,
                    {model_error, #{descriptor := <<"Beta.Organization.Plugins.Versions.Page">>}}}} =
                Resource:list(Client, maps:remove(version, Params)),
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
    Version = <<"/v1/memory_stores/store_fixture/memory_versions/version_fixture">>,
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
                },
                agent_reply(Value),
                agent_reply(Value)
            ],
            Version => [agent_reply(Value), agent_reply(Value)]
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
            {ok, Strict} = anthropic_client:copy(Client, #{strict_response_validation => true}),
            ok = assert_strict_memory_models(Strict),
            anthropic_https_fixture:assert_complete(Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Both providers share the memory model and validate versions against provider-specific models.".
-spec assert_strict_memory_models(anthropic_client:client()) -> ok.
assert_strict_memory_models(Client) ->
    Store = #{memory_store_id => <<"store_fixture">>},
    Record = Store#{memory_id => <<"record_fixture">>},
    Version = Store#{memory_version_id => <<"version_fixture">>},
    {error, {response_validation, {model_error, #{descriptor := <<"BetaManagedAgentsMemory">>}}}} =
        anthropic_client_beta_memory_stores_memories:retrieve(Client, Record),
    {error, {response_validation, {model_error, #{descriptor := <<"BetaManagedAgentsMemory">>}}}} =
        anthropic_client_beta_bedrock_memory_stores_memories:retrieve(Client, Record),
    {error,
        {response_validation, {model_error, #{descriptor := <<"BetaManagedAgentsMemoryVersion">>}}}} =
        anthropic_client_beta_memory_stores_memory_versions:retrieve(Client, Version),
    {error,
        {response_validation,
            {model_error, #{descriptor := <<"BetaManagedAgentsBedrockMemoryVersion">>}}}} =
        anthropic_client_beta_bedrock_memory_stores_memory_versions:retrieve(Client, Version),
    ok.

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
