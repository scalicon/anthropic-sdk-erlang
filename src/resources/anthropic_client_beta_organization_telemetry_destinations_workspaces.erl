%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_organization_telemetry_destinations_workspaces).

-moduledoc "Manage workspace associations for telemetry destinations.".

-export([add/2, add/3, list/2, list/3, remove/2, remove/3]).
-export_type([id_params/0, list_params/0]).

-type id_params() :: #{
    destination_id := binary(), workspace_id := binary(), betas => [binary()] | omit
}.
-type list_params() :: #{
    destination_id := binary(),
    limit => 1..1000 | omit,
    page => binary() | omit,
    betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "Add a workspace to a telemetry destination with default client options.".
-spec add(anthropic_client:client(), id_params()) -> result().
add(Client, Params) ->
    add(Client, Params, #{}).

-doc "Add a workspace to a telemetry destination and return the requested response representation.".
-spec add(anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()) ->
    result().
add(Client, #{destination_id := DestinationId, workspace_id := WorkspaceId} = Params, Options) when
    is_map(Params)
->
    Target = #{
        response_descriptor => <<"BetaTelemetryDestinationWorkspace">>,
        template =>
            <<"/v1/organizations/telemetry_destinations/{destination_id}/workspaces/{workspace_id}">>,
        method => post,
        required_beta => <<"telemetry-destinations-2026-08-11">>
    },
    Input = #{
        bindings => #{destination_id => DestinationId, workspace_id => WorkspaceId},
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
add(_, _, _) ->
    {error, {invalid_option, workspace_id}}.

-doc "List workspaces associated with the destination with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List workspaces associated with the destination and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, #{destination_id := DestinationId} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"Beta.Organization.TelemetryDestinations.Workspaces.Page">>,
        template => <<"/v1/organizations/telemetry_destinations/{destination_id}/workspaces">>,
        method => get,
        query_descriptor => <<"Beta.Organization.TelemetryDestinations.WorkspaceListParams">>,
        required_beta => <<"telemetry-destinations-2026-08-11">>,
        page => page_cursor
    },
    Input = #{
        bindings => #{destination_id => DestinationId},
        query_params => maps:with([limit, page], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list(_, _, _) ->
    {error, {invalid_option, destination_id}}.

-doc "Remove a workspace from a telemetry destination with default client options.".
-spec remove(anthropic_client:client(), id_params()) -> result().
remove(Client, Params) ->
    remove(Client, Params, #{}).

-doc "Remove a workspace from a telemetry destination and return the requested response representation.".
-spec remove(anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()) ->
    result().
remove(
    Client, #{destination_id := DestinationId, workspace_id := WorkspaceId} = Params, Options
) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaDeletedTelemetryDestinationWorkspace">>,
        template =>
            <<"/v1/organizations/telemetry_destinations/{destination_id}/workspaces/{workspace_id}">>,
        method => delete,
        required_beta => <<"telemetry-destinations-2026-08-11">>
    },
    Input = #{
        bindings => #{destination_id => DestinationId, workspace_id => WorkspaceId},
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
remove(_, _, _) ->
    {error, {invalid_option, workspace_id}}.
