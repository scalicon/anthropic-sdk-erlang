%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_organization_workspaces_rate_limits).

-moduledoc "Read or update the rate limits of a workspace.".

-export([list/2, list/3, update/2, update/3]).
-export([list_resource/4, update_resource/4]).
-export_type([list_params/0, update_params/0]).

-type update_value() :: #{type := binary(), value := 0..9007199254740991 | null}.
-type list_params() :: #{
    workspace_id := binary(),
    group_type => binary() | null | omit,
    include_inherited => boolean() | omit,
    limit => 1..1000 | null | omit,
    page => binary() | null | omit
}.
-type update_params() :: #{
    workspace_id := binary(), rate_limit_id := binary(), limits := [update_value(), ...]
}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "List workspace rate limits with optional inherited settings with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List workspace rate limits with optional inherited settings and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, Params, Options) ->
    list_resource(Client, Params, Options, <<"Organization.Workspaces.RateLimits.Page">>).

-doc "Fetch a workspace rate-limit page with the caller's response model.".
-spec list_resource(
    anthropic_client:client(),
    list_params(),
    anthropic_resource_request:batch_list_options(),
    anthropic_schema:descriptor_id()
) -> list_result().
list_resource(Client, #{workspace_id := WorkspaceId} = Params, Options, Descriptor) ->
    Target = #{
        template => <<"/v1/organizations/workspaces/{workspace_id}/rate_limits">>,
        method => get,
        query_descriptor => <<"Organization.Workspaces.RateLimitListParams">>,
        response_descriptor => Descriptor,
        page => page_cursor
    },
    Input = #{
        bindings => #{workspace_id => WorkspaceId},
        query_params => maps:with([group_type, include_inherited, limit, page], Params)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list_resource(_, _, _, _) ->
    {error, {invalid_option, workspace_id}}.

-doc "Update the rate limit values of a workspace group with default client options.".
-spec update(anthropic_client:client(), update_params()) -> result().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Update the rate limit values of a workspace group and return the requested response representation.".
-spec update(
    anthropic_client:client(), update_params(), anthropic_resource_request:batch_id_options()
) -> result().
update(Client, Params, Options) ->
    update_resource(Client, Params, Options, <<"WorkspaceRateLimit">>).

-doc "Update rate limits using the response model of the calling namespace.".
-spec update_resource(
    anthropic_client:client(),
    update_params(),
    anthropic_resource_request:batch_id_options(),
    anthropic_schema:descriptor_id()
) -> result().
update_resource(
    Client,
    #{workspace_id := WorkspaceId, rate_limit_id := RateLimitId, limits := _} = Params,
    Options,
    Descriptor
) when is_map(Params) ->
    Target = #{
        template => <<"/v1/organizations/workspaces/{workspace_id}/rate_limits/{rate_limit_id}">>,
        method => post,
        body_descriptor => <<"Organization.Workspaces.RateLimitUpdateParams">>,
        response_descriptor => Descriptor
    },
    Input = #{
        bindings => #{workspace_id => WorkspaceId, rate_limit_id => RateLimitId},
        body => maps:without([workspace_id, rate_limit_id, betas], Params)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
update_resource(_, _, _, _) ->
    {error, {invalid_option, rate_limit_id}}.
