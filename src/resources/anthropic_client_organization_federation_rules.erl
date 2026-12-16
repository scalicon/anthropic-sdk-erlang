%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_organization_federation_rules).

-export([archive_resource/4, list_resource/4, retrieve_resource/4]).

-moduledoc "Configure the organization's federated claims matching and target rules.".

-export([
    archive/2, archive/3,
    create/2, create/3,
    list/2, list/3,
    retrieve/2, retrieve/3,
    update/2, update/3
]).
-export_type([id_params/0, create_params/0, list_params/0, update_params/0]).

-type optional_string() :: binary() | null | omit.
-type match_rule() :: #{
    audience => optional_string(),
    claims => #{binary() => binary()} | null | omit,
    condition => optional_string(),
    subject_prefix => optional_string()
}.
-type service_account_target() :: #{
    type := binary(), service_account_id := binary(), service_account_name => optional_string()
}.
-type id_params() :: #{federation_rule_id := binary()}.
-type create_params() :: #{
    issuer_id := binary(),
    match := match_rule(),
    name := binary(),
    oauth_scope := binary(),
    target := service_account_target(),
    applies_to_all_workspaces => boolean() | omit,
    description => optional_string(),
    token_lifetime_seconds => 60..86400 | omit,
    workspace_id => optional_string()
}.
-type update_params() :: #{
    federation_rule_id := binary(),
    applies_to_all_workspaces => boolean() | null | omit,
    description => optional_string(),
    match => match_rule() | null | omit,
    name => optional_string(),
    oauth_scope => optional_string(),
    target => service_account_target() | null | omit,
    token_lifetime_seconds => 60..86400 | null | omit,
    workspace_id => optional_string()
}.
-type list_params() :: #{
    include_archived => boolean() | omit,
    issuer_id => optional_string(),
    limit => 1..100 | omit,
    page => binary() | null | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "Archive an organization federation rule with default client options.".
-spec archive(anthropic_client:client(), id_params()) -> result().
archive(Client, Params) ->
    archive(Client, Params, #{}).

-doc "Archive an organization federation rule and return the requested response representation.".
-spec archive(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
archive(Client, Params, Options) ->
    archive_resource(Client, Params, Options, <<"FederationRule">>).

-doc "Dispatch the Federation archive request with the caller's response model.".
-spec archive_resource(
    anthropic_client:client(),
    id_params(),
    anthropic_resource_request:batch_id_options(),
    anthropic_schema:descriptor_id()
) -> result().
archive_resource(
    Client, #{federation_rule_id := FederationRuleId} = Params, Options, Descriptor
) when is_map(Params) ->
    Target = #{
        response_descriptor => Descriptor,
        template => <<"/v1/organizations/federation_rules/{federation_rule_id}/archive">>,
        method => post
    },
    Input = #{bindings => #{federation_rule_id => FederationRuleId}},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
archive_resource(_, _, _, _) ->
    {error, {invalid_option, federation_rule_id}}.

-doc "Create a claims matching rule and service account target with default client options.".
-spec create(anthropic_client:client(), create_params()) -> result().
create(Client, Params) ->
    create(Client, Params, #{}).

-doc "Create a claims matching rule and service account target and return the requested response representation.".
-spec create(
    anthropic_client:client(), create_params(), anthropic_resource_request:batch_id_options()
) -> result().
create(
    Client,
    #{issuer_id := _, match := _, name := _, oauth_scope := _, target := _} = Params,
    Options
) when is_map(Params) ->
    Target = #{
        template => <<"/v1/organizations/federation_rules">>,
        method => post,
        body_descriptor => <<"Organization.Federation.RuleCreateParams">>,
        response_descriptor => <<"FederationRule">>
    },
    Input = #{body => maps:without([betas], Params)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
create(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "List federation rules with filters and cursor pagination with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List federation rules with filters and cursor pagination and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, Params, Options) ->
    list_resource(Client, Params, Options, <<"Organization.Federation.Rules.Page">>).

-doc "Dispatch the Federation list request with the caller's response model.".
-spec list_resource(
    anthropic_client:client(),
    list_params(),
    anthropic_resource_request:batch_list_options(),
    anthropic_schema:descriptor_id()
) -> list_result().
list_resource(Client, Params, Options, Descriptor) when is_map(Params) ->
    Target = #{
        response_descriptor => Descriptor,
        template => <<"/v1/organizations/federation_rules">>,
        method => get,
        query_descriptor => <<"Organization.Federation.RuleListParams">>,
        page => page_cursor
    },
    Input = #{query_params => maps:with([include_archived, issuer_id, limit, page], Params)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list_resource(_, _, _, _) ->
    {error, {invalid_option, params}}.

-doc "Retrieve an organization federation rule with default client options.".
-spec retrieve(anthropic_client:client(), id_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve an organization federation rule and return the requested response representation.".
-spec retrieve(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
retrieve(Client, Params, Options) ->
    retrieve_resource(Client, Params, Options, <<"FederationRule">>).

-doc "Dispatch the Federation retrieve request with the caller's response model.".
-spec retrieve_resource(
    anthropic_client:client(),
    id_params(),
    anthropic_resource_request:batch_id_options(),
    anthropic_schema:descriptor_id()
) -> result().
retrieve_resource(
    Client, #{federation_rule_id := FederationRuleId} = Params, Options, Descriptor
) when is_map(Params) ->
    Target = #{
        response_descriptor => Descriptor,
        template => <<"/v1/organizations/federation_rules/{federation_rule_id}">>,
        method => get
    },
    Input = #{bindings => #{federation_rule_id => FederationRuleId}},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
retrieve_resource(_, _, _, _) ->
    {error, {invalid_option, federation_rule_id}}.

-doc "Modify the supplied federation rule fields with default client options.".
-spec update(anthropic_client:client(), update_params()) -> result().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Modify the supplied federation rule fields and return the requested response representation.".
-spec update(
    anthropic_client:client(), update_params(), anthropic_resource_request:batch_id_options()
) -> result().
update(Client, #{federation_rule_id := FederationRuleId} = Params, Options) when is_map(Params) ->
    Target = #{
        template => <<"/v1/organizations/federation_rules/{federation_rule_id}">>,
        method => post,
        body_descriptor => <<"Organization.Federation.RuleUpdateParams">>,
        response_descriptor => <<"FederationRule">>
    },
    Input = #{
        bindings => #{federation_rule_id => FederationRuleId},
        body => maps:without([federation_rule_id, betas], Params)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
update(_, _, _) ->
    {error, {invalid_option, federation_rule_id}}.
