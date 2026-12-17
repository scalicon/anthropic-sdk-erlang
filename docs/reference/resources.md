# Resource directory

Find catalog, organization and managed resources. The [Python mapping](../PYTHON-ERLANG-API-MAPPING.md) lists operation-level bindings.

## Models

`anthropic_client_models:list/2,3` lists models in service order. Its parameter map accepts `after_id`, `before_id`, `limit` (1–1000), and an ordered `lifecycle` list of up to three binary values from `<<"active">>`, `<<"deprecated">>` and `<<"retired">>`. Omit any key to use the service default. The optional `query` option overrides named query entries while preserving repeated entries in the override. Ordered query options take literal wire names. To reproduce a Python `extra_query={"tag": ["one", "two"]}`, pass two entries named `<<"tag[]">>` with values `<<"one">>` and `<<"two">>`.

`anthropic_client_models:retrieve/2,3` takes `#{model_id := ModelId}`, where `ModelId` is a nonempty UTF-8 binary. The SDK encodes it as one URI segment. Invalid identifiers return a path error before network I/O.

Both methods return `{ok, Value}` for the decoded binary-key JSON map by default. Use `mode => with_metadata` for observed response metadata, `mode => raw` for a buffered Response, or `mode => lazy` for an owner-bound Body. Lists also support `mode => page` for cursor continuations. Close an unconsumed lazy Body with `anthropic_body:close/1`. The `workspace_id` option sets the workspace header and explicit `headers` take precedence. The GET requests carry no body, including when `extra_json` is provided.

`anthropic_client_beta_models:list/2,3` and `retrieve/2,3` expose the same native representations for beta models. Their parameter maps accept `betas => [binary()]`, which sets the comma-separated beta header. An explicit beta header in `headers` overrides the named flags.

## User Profiles

`anthropic_client_user_profiles:create/2,3` accepts optional profile fields. `retrieve/2,3` and `delete/2,3` take `#{user_profile_id := ProfileId}`. `update/2,3` also accepts changed profile fields; a provided `null` stays null and an omitted field stays absent. Use `list/2,3` to filter and page through profiles. `anthropic_client_user_profiles_action_urls:create/2,3` takes the same ID plus `action => #{type => <<"enroll_end_user">>}` to obtain a verification portal URL.

Beta User Profiles adds `policy_attestations` to create and update, and `create_enrollment_url/2,3` for the enrollment URL associated with an ID. The [Beta User Profiles mapping](../PYTHON-ERLANG-API-MAPPING.md#beta-user-profiles) also covers action URLs, eligibility list metadata and downloads, and Google-managed data controls. The application still supplies authorization for these service operations.

Google data-control retrieve and update append the required `user-profiles-2026-09-04` and `google-managed-data-controls-2026-09-01` flags to any named `betas`. An explicit `anthropic-beta` request header overrides the combined value.

## Organization

`anthropic_client_organization:retrieve/2,3` takes an empty parameters map and returns the organization associated with the credentials supplied to the client. Organization users and API key records are exposed through `anthropic_client_organization_users` and `anthropic_client_organization_api_keys`. These calls use the existing client credentials. Required administrative privileges are enforced by the service.

Organization analytics reports use `list(Client, Params)` or `list(Client, Params, Options)`. The [Python mapping](../PYTHON-ERLANG-API-MAPPING.md#organization-analytics) lists the report modules. Supply dates as ISO 8601 binaries. Artifacts requires `date`, and summaries requires `starting_date`. With `mode => page`, the SDK keeps the filters and options when following the service's opaque page cursor.

`anthropic_client_beta_organization_external_storage:list/2,3` accepts `user_profile_ids => [ProfileId]` in Params. It sends one query entry per ID, in order, with a maximum of ten entries. An empty binary in the list matches storage without a profile. An omitted filter or `null` sends no profile filter.

`anthropic_client_organization_workspaces` exposes `create`, `retrieve`, `update`, `archive` and `list` in arities 2 and 3. Member calls take `workspace_id` in Params. List accepts `after_id` or `before_id` and preserves the corresponding direction when following a Page.

## Beta managed resources

Use the beta resource modules with the same Client and response modes as stable resources. Their request maps accept `betas` where supported by the operation. Filters with timestamp bounds accept ISO 8601 binaries, and cursor lists can return an immutable Page.

- [Agents and versions](../PYTHON-ERLANG-API-MAPPING.md#beta-agents)
- [Deployments and deployment runs](../PYTHON-ERLANG-API-MAPPING.md#beta-deployments-and-runs)
- [Dreams](../PYTHON-ERLANG-API-MAPPING.md#beta-dreams)
- [Memory stores, records and history](../PYTHON-ERLANG-API-MAPPING.md#beta-memory-stores)
- [Vaults](../PYTHON-ERLANG-API-MAPPING.md#beta-vaults)

Memory paths are fields sent to the service. For conditional updates use `precondition => #{type => <<"content_sha256">>, content_sha256 => Digest}`. For conditional deletion use `expected_content_sha256` in Params. Both methods leave failures reported by the service as HTTP errors.

See [Managed Agents](../managed-agents/overview.md) for Sessions and environment work.

## Look up a model or organization

Call `anthropic_client_models:retrieve/2,3` with a binary model identifier or `anthropic_client_organization:retrieve/2,3` with an empty Params map. Organization calls require the applicable administrative credential.

```erlang
-module(resource_catalog_guide).
-export([run/2, organization/1]).

run(Client, Id) ->
    anthropic_client_models:retrieve(Client, #{model_id => Id}).

organization(AdminClient) ->
    anthropic_client_organization:retrieve(AdminClient, #{}).
```

## Related documentation

- [Claude API reference](https://platform.claude.com/docs/en/api/messages)
- [Erlang documentation index](../README.md)
- [Pinned API mapping](../PYTHON-ERLANG-API-MAPPING.md)
