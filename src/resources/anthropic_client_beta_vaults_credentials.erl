%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_vaults_credentials).

-moduledoc "Manage the credential records of a beta vault.".

-export([
    archive/2, archive/3,
    create/2, create/3,
    delete/2, delete/3,
    list/2, list/3,
    mcp_oauth_validate/2, mcp_oauth_validate/3,
    retrieve/2, retrieve/3,
    update/2, update/3
]).
-export_type([id_params/0, create_params/0, list_params/0, update_params/0]).

-type id_params() :: #{vault_id := binary(), credential_id := binary(), betas => [binary()] | omit}.
-type location() :: #{body => boolean() | omit, header => boolean() | omit}.
-type networking() :: #{type := binary(), allowed_hosts => [binary()]}.
-type token_endpoint_auth() :: #{type := binary(), client_secret => binary()}.
-type token_endpoint_auth_update() :: #{type := binary(), client_secret => binary() | null | omit}.
-type refresh() :: #{
    client_id := binary(),
    refresh_token := binary(),
    token_endpoint := binary(),
    token_endpoint_auth := token_endpoint_auth(),
    resource => binary() | null | omit,
    scope => binary() | null | omit
}.
-type refresh_update() :: #{
    refresh_token => binary() | null | omit,
    scope => binary() | null | omit,
    token_endpoint_auth => token_endpoint_auth_update() | omit
}.
-type create_auth() ::
    #{
        type := binary(),
        access_token := binary(),
        mcp_server_url := binary(),
        expires_at => binary() | null | omit,
        refresh => refresh() | null | omit
    }
    | #{type := binary(), token := binary(), mcp_server_url := binary()}
    | #{
        type := binary(),
        secret_name := binary(),
        secret_value := binary(),
        networking := networking(),
        injection_location => location() | omit
    }.
-type update_auth() ::
    #{
        type := binary(),
        access_token => binary() | null | omit,
        expires_at => binary() | null | omit,
        refresh => refresh_update() | null | omit
    }
    | #{type := binary(), token => binary() | null | omit}
    | #{
        type := binary(),
        injection_location => location() | omit,
        networking => networking() | null | omit,
        secret_value => binary() | null | omit
    }.
-type create_params() :: #{
    vault_id := binary(),
    auth := create_auth(),
    display_name => binary() | null | omit,
    metadata => #{binary() => binary()} | omit,
    betas => [binary()] | omit
}.
-type update_params() :: #{
    vault_id := binary(),
    credential_id := binary(),
    auth => update_auth() | omit,
    display_name => binary() | null | omit,
    metadata => #{binary() => binary() | null} | null | omit,
    betas => [binary()] | omit
}.
-type list_params() :: #{
    vault_id := binary(),
    include_archived => boolean() | omit,
    limit => -2147483648..2147483647 | omit,
    page => binary() | omit,
    betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "Archive a vault credential record with default client options.".
-spec archive(anthropic_client:client(), id_params()) -> result().
archive(Client, Params) ->
    archive(Client, Params, #{}).

-doc "Archive a vault credential record and return the requested response representation.".
-spec archive(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
archive(Client, #{vault_id := VaultId, credential_id := CredentialId} = Params, Options) when
    is_map(Params)
->
    Target = #{
        response_descriptor => <<"BetaManagedAgentsCredential">>,
        required_beta => <<"managed-agents-2026-04-01">>,
        template => <<"/v1/vaults/{vault_id}/credentials/{credential_id}/archive">>,
        method => post
    },
    Input = #{
        bindings => #{vault_id => VaultId, credential_id => CredentialId},
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
archive(_, _, _) ->
    {error, {invalid_option, credential_id}}.

-doc "Create a vault credential from caller-supplied settings with default client options.".
-spec create(anthropic_client:client(), create_params()) -> result().
create(Client, Params) ->
    create(Client, Params, #{}).

-doc "Create a vault credential from caller-supplied settings and return the requested response representation.".
-spec create(
    anthropic_client:client(), create_params(), anthropic_resource_request:batch_id_options()
) -> result().
create(Client, #{vault_id := VaultId, auth := _} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaManagedAgentsCredential">>,
        required_beta => <<"managed-agents-2026-04-01">>,
        template => <<"/v1/vaults/{vault_id}/credentials">>,
        method => post,
        body_descriptor => <<"CredentialCreateParams">>
    },
    Input = #{
        bindings => #{vault_id => VaultId},
        body => maps:without([vault_id, betas], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
create(_, _, _) ->
    {error, {invalid_option, vault_id}}.

-doc "Delete a vault credential record with default client options.".
-spec delete(anthropic_client:client(), id_params()) -> result().
delete(Client, Params) ->
    delete(Client, Params, #{}).

-doc "Delete a vault credential record and return the requested response representation.".
-spec delete(anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()) ->
    result().
delete(Client, #{vault_id := VaultId, credential_id := CredentialId} = Params, Options) when
    is_map(Params)
->
    Target = #{
        response_descriptor => <<"BetaManagedAgentsDeletedCredential">>,
        required_beta => <<"managed-agents-2026-04-01">>,
        template => <<"/v1/vaults/{vault_id}/credentials/{credential_id}">>,
        method => delete
    },
    Input = #{
        bindings => #{vault_id => VaultId, credential_id => CredentialId},
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
delete(_, _, _) ->
    {error, {invalid_option, credential_id}}.

-doc "List credential records in the identified vault with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List credential records in the identified vault and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, #{vault_id := VaultId} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"Beta.Vaults.Credentials.Page">>,
        required_beta => <<"managed-agents-2026-04-01">>,
        template => <<"/v1/vaults/{vault_id}/credentials">>,
        method => get,
        query_descriptor => <<"CredentialListParams">>,
        page => page_cursor
    },
    Input = #{
        bindings => #{vault_id => VaultId},
        query_params => maps:with([include_archived, limit, page], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list(_, _, _) ->
    {error, {invalid_option, vault_id}}.

-doc "Ask the service to validate a stored MCP OAuth credential with default client options.".
-spec mcp_oauth_validate(anthropic_client:client(), id_params()) -> result().
mcp_oauth_validate(Client, Params) ->
    mcp_oauth_validate(Client, Params, #{}).

-doc "Ask the service to validate a stored MCP OAuth credential and return the requested response representation.".
-spec mcp_oauth_validate(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
mcp_oauth_validate(
    Client, #{vault_id := VaultId, credential_id := CredentialId} = Params, Options
) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaManagedAgentsCredentialValidation">>,
        required_beta => <<"managed-agents-2026-04-01">>,
        template => <<"/v1/vaults/{vault_id}/credentials/{credential_id}/mcp_oauth_validate">>,
        method => post
    },
    Input = #{
        bindings => #{vault_id => VaultId, credential_id => CredentialId},
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
mcp_oauth_validate(_, _, _) ->
    {error, {invalid_option, credential_id}}.

-doc "Retrieve a stored credential record with default client options.".
-spec retrieve(anthropic_client:client(), id_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve a stored credential record and return the requested response representation.".
-spec retrieve(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
retrieve(Client, #{vault_id := VaultId, credential_id := CredentialId} = Params, Options) when
    is_map(Params)
->
    Target = #{
        response_descriptor => <<"BetaManagedAgentsCredential">>,
        required_beta => <<"managed-agents-2026-04-01">>,
        template => <<"/v1/vaults/{vault_id}/credentials/{credential_id}">>,
        method => get
    },
    Input = #{
        bindings => #{vault_id => VaultId, credential_id => CredentialId},
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
retrieve(_, _, _) ->
    {error, {invalid_option, credential_id}}.

-doc "Update the supplied configuration of a vault credential with default client options.".
-spec update(anthropic_client:client(), update_params()) -> result().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Update the supplied configuration of a vault credential and return the requested response representation.".
-spec update(
    anthropic_client:client(), update_params(), anthropic_resource_request:batch_id_options()
) -> result().
update(Client, #{vault_id := VaultId, credential_id := CredentialId} = Params, Options) when
    is_map(Params)
->
    Target = #{
        response_descriptor => <<"BetaManagedAgentsCredential">>,
        required_beta => <<"managed-agents-2026-04-01">>,
        template => <<"/v1/vaults/{vault_id}/credentials/{credential_id}">>,
        method => post,
        body_descriptor => <<"CredentialUpdateParams">>
    },
    Input = #{
        bindings => #{vault_id => VaultId, credential_id => CredentialId},
        body => maps:without([vault_id, credential_id, betas], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
update(_, _, _) ->
    {error, {invalid_option, credential_id}}.
