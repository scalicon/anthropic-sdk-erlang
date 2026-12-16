%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_organization_federation_rules).

-moduledoc "Configure the organization's federated claims matching and target rules. Beta flags are optional.".

-export([archive/2, archive/3, list/2, list/3, retrieve/2, retrieve/3]).
-export_type([id_params/0, list_params/0]).
-export([create/2, create/3, update/2, update/3]).
-export_type([create_params/0, update_params/0]).

-type match_rule() :: #{
    audience => optional_string(),
    claims => #{binary() => binary()} | null | omit,
    condition => optional_string(),
    subject_prefix => optional_string()
}.
-type service_account_target() :: #{
    service_account_id := binary(), type := binary(), service_account_name => optional_string()
}.
-type create_params() :: #{
    issuer_id := binary(),
    match := match_rule(),
    name := binary(),
    oauth_scope := binary(),
    target := service_account_target(),
    applies_to_all_workspaces => boolean() | omit,
    attributes => #{binary() => binary()} | null | omit,
    description => optional_string(),
    token_lifetime_seconds => 60..86400 | omit,
    workspace_id => optional_string(),
    betas => [binary()] | omit
}.
-type update_params() :: #{
    federation_rule_id := binary(),
    applies_to_all_workspaces => boolean() | null | omit,
    attributes => #{binary() => binary()} | null | omit,
    description => optional_string(),
    match => match_rule() | null | omit,
    name => optional_string(),
    oauth_scope => optional_string(),
    target => service_account_target() | null | omit,
    token_lifetime_seconds => 60..86400 | null | omit,
    workspace_id => optional_string(),
    betas => [binary()] | omit
}.

-type id_params() :: #{
    federation_rule_id := binary(),
    betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_params() :: #{
    include_archived => boolean() | omit,
    issuer_id => optional_string(),
    limit => 1..100 | omit,
    page => binary() | null | omit,
    betas => [binary()] | omit
}.
-type list_result() :: result() | {ok, anthropic_page:page()}.
-type optional_string() :: binary() | null | omit.

-doc "Archive the resource with default client options.".
-spec archive(anthropic_client:client(), id_params()) -> result().
archive(Client, Params) ->
    archive(Client, Params, #{}).

-doc "Archive the resource with the given representation and optional beta flags.".
-spec archive(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
archive(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_organization_federation_rules:archive_resource(
                Client, maps:remove(betas, Params), Resolved, <<"BetaFederationRule">>
            );
        {error, _} = Error ->
            Error
    end;
archive(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "List records with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List records with the given representation and optional beta flags.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_organization_federation_rules:list_resource(
                Client,
                maps:remove(betas, Params),
                Resolved,
                <<"Beta.Organization.Federation.Rules.Page">>
            );
        {error, _} = Error ->
            Error
    end;
list(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Retrieve the resource with default client options.".
-spec retrieve(anthropic_client:client(), id_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve the resource with the given representation and optional beta flags.".
-spec retrieve(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
retrieve(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_organization_federation_rules:retrieve_resource(
                Client, maps:remove(betas, Params), Resolved, <<"BetaFederationRule">>
            );
        {error, _} = Error ->
            Error
    end;
retrieve(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Create the beta resource with default request options.".
-spec create(anthropic_client:client(), create_params()) -> result().
create(Client, Params) ->
    create(Client, Params, #{}).

-doc "Create the resource using its beta request schema and the selected HTTP representation.".
-spec create(
    anthropic_client:client(), create_params(), anthropic_resource_request:batch_id_options()
) -> result().
create(
    Client,
    #{issuer_id := _, match := _, name := _, oauth_scope := _, target := _} = Params,
    Options
) ->
    Target = #{
        template => <<"/v1/organizations/federation_rules">>,
        method => post,
        body_descriptor => <<"Beta.Organization.Federation.RuleCreateParams">>,
        response_descriptor => <<"BetaFederationRule">>
    },
    Input = #{body => maps:without([betas], Params), betas => maps:get(betas, Params, omit)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
create(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Update the beta resource with default request options.".
-spec update(anthropic_client:client(), update_params()) -> result().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Update the resource using its beta request schema and the selected HTTP representation.".
-spec update(
    anthropic_client:client(), update_params(), anthropic_resource_request:batch_id_options()
) -> result().
update(Client, #{federation_rule_id := Id} = Params, Options) ->
    Target = #{
        template => <<"/v1/organizations/federation_rules/{federation_rule_id}">>,
        method => post,
        body_descriptor => <<"Beta.Organization.Federation.RuleUpdateParams">>,
        response_descriptor => <<"BetaFederationRule">>
    },
    Input = #{
        bindings => #{federation_rule_id => Id},
        body => maps:without([betas, federation_rule_id], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
update(_, _, _) ->
    {error, {invalid_option, federation_rule_id}}.
