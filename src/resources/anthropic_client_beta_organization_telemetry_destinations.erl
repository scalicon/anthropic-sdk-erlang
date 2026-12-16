%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_organization_telemetry_destinations).

-moduledoc "Manage organization telemetry destinations and their configuration.".

-export([
    create/2, create/3,
    delete/2, delete/3,
    list/2, list/3,
    retrieve/2, retrieve/3,
    test/2, test/3,
    update/2, update/3
]).
-export_type([create_params/0, id_params/0, list_params/0, update_params/0]).

-type workspace_filter() :: #{type := binary(), workspace_ids => [binary()] | omit}.
-type signal() :: #{
    enabled => boolean() | omit,
    content_mode => binary() | null | omit,
    endpoint_url => binary() | null | omit,
    max_content_bytes => -2147483648..2147483647 | null | omit
}.
-type state() :: #{type := binary()}.
-type id_params() :: #{destination_id := binary(), betas => [binary()] | omit}.
-type create_params() :: #{
    endpoint_url := binary(),
    workspaces := workspace_filter(),
    display_name => binary() | null | omit,
    headers => #{binary() => binary()} | omit,
    traces => signal() | omit,
    betas => [binary()] | omit
}.
-type update_params() :: #{
    destination_id := binary(),
    display_name => binary() | null | omit,
    endpoint_url => binary() | omit,
    headers => #{binary() => binary() | null} | null | omit,
    state => state() | omit,
    traces => signal() | null | omit,
    workspaces => workspace_filter() | omit,
    betas => [binary()] | omit
}.
-type list_params() :: #{
    limit => 1..1000 | omit,
    page => binary() | omit,
    workspace_ids => [binary()] | omit,
    betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "Create a telemetry destination with a workspace selection with default client options.".
-spec create(anthropic_client:client(), create_params()) -> result().
create(Client, Params) ->
    create(Client, Params, #{}).

-doc "Create a telemetry destination with a workspace selection and return the requested response representation.".
-spec create(
    anthropic_client:client(), create_params(), anthropic_resource_request:batch_id_options()
) -> result().
create(Client, #{endpoint_url := _, workspaces := _} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaTelemetryDestination">>,
        template => <<"/v1/organizations/telemetry_destinations">>,
        method => post,
        body_descriptor => <<"TelemetryDestinationCreateParams">>,
        required_beta => <<"telemetry-destinations-2026-08-11">>
    },
    Input = #{body => maps:without([betas], Params), betas => maps:get(betas, Params, omit)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
create(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Delete a telemetry destination with default client options.".
-spec delete(anthropic_client:client(), id_params()) -> result().
delete(Client, Params) ->
    delete(Client, Params, #{}).

-doc "Delete a telemetry destination and return the requested response representation.".
-spec delete(anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()) ->
    result().
delete(Client, #{destination_id := DestinationId} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaDeletedTelemetryDestination">>,
        template => <<"/v1/organizations/telemetry_destinations/{destination_id}">>,
        method => delete,
        required_beta => <<"telemetry-destinations-2026-08-11">>
    },
    Input = #{
        bindings => #{destination_id => DestinationId}, betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
delete(_, _, _) ->
    {error, {invalid_option, destination_id}}.

-doc "List telemetry destinations with an optional workspace filter with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List telemetry destinations with an optional workspace filter and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"Beta.Organization.TelemetryDestinations.Page">>,
        template => <<"/v1/organizations/telemetry_destinations">>,
        method => get,
        query_descriptor => <<"TelemetryDestinationListParams">>,
        required_beta => <<"telemetry-destinations-2026-08-11">>,
        page => page_cursor
    },
    Input = #{
        query_params => maps:with([limit, page, workspace_ids], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Retrieve a telemetry destination with default client options.".
-spec retrieve(anthropic_client:client(), id_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve a telemetry destination and return the requested response representation.".
-spec retrieve(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
retrieve(Client, #{destination_id := DestinationId} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaTelemetryDestination">>,
        template => <<"/v1/organizations/telemetry_destinations/{destination_id}">>,
        method => get,
        required_beta => <<"telemetry-destinations-2026-08-11">>
    },
    Input = #{
        bindings => #{destination_id => DestinationId}, betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
retrieve(_, _, _) ->
    {error, {invalid_option, destination_id}}.

-doc "Ask the service to send a telemetry test event with default client options.".
-spec test(anthropic_client:client(), id_params()) -> result().
test(Client, Params) ->
    test(Client, Params, #{}).

-doc "Ask the service to send a telemetry test event and return the requested response representation.".
-spec test(anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()) ->
    result().
test(Client, #{destination_id := DestinationId} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaTelemetryDestinationTestResponse">>,
        template => <<"/v1/organizations/telemetry_destinations/{destination_id}/test">>,
        method => post,
        required_beta => <<"telemetry-destinations-2026-08-11">>
    },
    Input = #{
        bindings => #{destination_id => DestinationId}, betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
test(_, _, _) ->
    {error, {invalid_option, destination_id}}.

-doc "Update the supplied telemetry destination settings with default client options.".
-spec update(anthropic_client:client(), update_params()) -> result().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Update the supplied telemetry destination settings and return the requested response representation.".
-spec update(
    anthropic_client:client(), update_params(), anthropic_resource_request:batch_id_options()
) -> result().
update(Client, #{destination_id := DestinationId} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaTelemetryDestination">>,
        template => <<"/v1/organizations/telemetry_destinations/{destination_id}">>,
        method => post,
        body_descriptor => <<"TelemetryDestinationUpdateParams">>,
        required_beta => <<"telemetry-destinations-2026-08-11">>
    },
    Input = #{
        bindings => #{destination_id => DestinationId},
        body => maps:without([destination_id, betas], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
update(_, _, _) ->
    {error, {invalid_option, destination_id}}.
