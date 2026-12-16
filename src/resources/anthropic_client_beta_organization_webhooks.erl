%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_organization_webhooks).

-moduledoc "Manage webhook endpoints belonging to an organization.".

-export([
    create/2, create/3,
    delete/2, delete/3,
    list/2, list/3,
    regenerate_signing_secret/2, regenerate_signing_secret/3,
    retrieve/2, retrieve/3,
    update/2, update/3
]).
-export_type([create_params/0, id_params/0, list_params/0, update_params/0]).

-type id_params() :: #{webhook_endpoint_id := binary(), betas => [binary()] | omit}.
-type create_params() :: #{
    enabled_events := [binary()],
    url := binary(),
    description => binary() | omit,
    name => binary() | omit,
    betas => [binary()] | omit
}.
-type update_params() :: #{
    webhook_endpoint_id := binary(),
    description => binary() | omit,
    enabled_events => [binary()] | omit,
    name => binary() | omit,
    state => binary() | omit,
    url => binary() | omit,
    betas => [binary()] | omit
}.
-type list_params() :: #{
    after_id => binary() | null | omit,
    before_id => binary() | null | omit,
    limit => 1..1000 | omit,
    order => binary() | null | omit,
    betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "Create a webhook endpoint for the selected event types with default client options.".
-spec create(anthropic_client:client(), create_params()) -> result().
create(Client, Params) ->
    create(Client, Params, #{}).

-doc "Create a webhook endpoint for the selected event types and return the requested response representation.".
-spec create(
    anthropic_client:client(), create_params(), anthropic_resource_request:batch_id_options()
) -> result().
create(Client, #{enabled_events := _, url := _} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaNewOrganizationWebhookEndpoint">>,
        template => <<"/v1/organizations/webhooks">>,
        method => post,
        body_descriptor => <<"WebhookCreateParams">>,
        required_beta => <<"webhooks-2026-10-07">>
    },
    Input = #{body => maps:without([betas], Params), betas => maps:get(betas, Params, omit)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
create(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Delete an organization webhook endpoint with default client options.".
-spec delete(anthropic_client:client(), id_params()) -> result().
delete(Client, Params) ->
    delete(Client, Params, #{}).

-doc "Delete an organization webhook endpoint and return the requested response representation.".
-spec delete(anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()) ->
    result().
delete(Client, #{webhook_endpoint_id := WebhookEndpointId} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaDeletedOrganizationWebhookEndpoint">>,
        template => <<"/v1/organizations/webhooks/{webhook_endpoint_id}">>,
        method => delete,
        required_beta => <<"webhooks-2026-10-07">>
    },
    Input = #{
        bindings => #{webhook_endpoint_id => WebhookEndpointId},
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
delete(_, _, _) ->
    {error, {invalid_option, webhook_endpoint_id}}.

-doc "List webhook endpoints with forward or backward cursors with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List webhook endpoints with forward or backward cursors and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"Beta.Organization.Webhooks.Page">>,
        template => <<"/v1/organizations/webhooks">>,
        method => get,
        query_descriptor => <<"WebhookListParams">>,
        required_beta => <<"webhooks-2026-10-07">>,
        page => cursor
    },
    Input = #{
        query_params => maps:with([after_id, before_id, limit, order], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Request rotation of the signing secret for an endpoint with default client options.".
-spec regenerate_signing_secret(anthropic_client:client(), id_params()) -> result().
regenerate_signing_secret(Client, Params) ->
    regenerate_signing_secret(Client, Params, #{}).

-doc "Request rotation of the signing secret for an endpoint and return the requested response representation.".
-spec regenerate_signing_secret(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
regenerate_signing_secret(
    Client, #{webhook_endpoint_id := WebhookEndpointId} = Params, Options
) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaOrganizationWebhookEndpointSigningSecret">>,
        template =>
            <<"/v1/organizations/webhooks/{webhook_endpoint_id}/regenerate_signing_secret">>,
        method => post,
        required_beta => <<"webhooks-2026-10-07">>
    },
    Input = #{
        bindings => #{webhook_endpoint_id => WebhookEndpointId},
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
regenerate_signing_secret(_, _, _) ->
    {error, {invalid_option, webhook_endpoint_id}}.

-doc "Retrieve the settings of a webhook endpoint with default client options.".
-spec retrieve(anthropic_client:client(), id_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve the settings of a webhook endpoint and return the requested response representation.".
-spec retrieve(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
retrieve(Client, #{webhook_endpoint_id := WebhookEndpointId} = Params, Options) when
    is_map(Params)
->
    Target = #{
        response_descriptor => <<"BetaOrganizationWebhookEndpoint">>,
        template => <<"/v1/organizations/webhooks/{webhook_endpoint_id}">>,
        method => get,
        required_beta => <<"webhooks-2026-10-07">>
    },
    Input = #{
        bindings => #{webhook_endpoint_id => WebhookEndpointId},
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
retrieve(_, _, _) ->
    {error, {invalid_option, webhook_endpoint_id}}.

-doc "Update the supplied webhook endpoint settings with default client options.".
-spec update(anthropic_client:client(), update_params()) -> result().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Update the supplied webhook endpoint settings and return the requested response representation.".
-spec update(
    anthropic_client:client(), update_params(), anthropic_resource_request:batch_id_options()
) -> result().
update(Client, #{webhook_endpoint_id := WebhookEndpointId} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaOrganizationWebhookEndpoint">>,
        template => <<"/v1/organizations/webhooks/{webhook_endpoint_id}">>,
        method => post,
        body_descriptor => <<"WebhookUpdateParams">>,
        required_beta => <<"webhooks-2026-10-07">>
    },
    Input = #{
        bindings => #{webhook_endpoint_id => WebhookEndpointId},
        body => maps:without([webhook_endpoint_id, betas], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
update(_, _, _) ->
    {error, {invalid_option, webhook_endpoint_id}}.
