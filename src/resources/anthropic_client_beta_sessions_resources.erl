%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_sessions_resources).

-moduledoc "Attach, rotate credentials for and inspect resources of a managed session.".

-export([
    add/2, add/3, delete/2, delete/3, list/2, list/3, retrieve/2, retrieve/3, update/2, update/3
]).
-export_type([add_params/0, id_params/0, list_params/0, update_params/0]).

-type id_params() :: #{session_id := binary(), resource_id := binary(), betas => [binary()] | omit}.
-type add_params() :: #{
    session_id := binary(),
    type := binary(),
    file_id := binary(),
    mount_path => binary() | null | omit,
    betas => [binary()] | omit
}.
-type update_params() :: #{
    session_id := binary(),
    resource_id := binary(),
    authorization_token := binary(),
    betas => [binary()] | omit
}.
-type list_params() :: #{
    session_id := binary(),
    limit => -2147483648..2147483647 | omit,
    page => binary() | omit,
    betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "Attach a file resource to a managed session with default client options.".
-spec add(anthropic_client:client(), add_params()) -> result().
add(Client, Params) ->
    add(Client, Params, #{}).

-doc "Attach a file resource to a managed session and return the requested response representation.".
-spec add(anthropic_client:client(), add_params(), anthropic_resource_request:batch_id_options()) ->
    result().
add(Client, #{session_id := SessionId, type := _, file_id := _} = Params, Options) when
    is_map(Params)
->
    Target = #{
        required_beta => <<"managed-agents-2026-04-01">>,
        template => <<"/v1/sessions/{session_id}/resources">>,
        method => post,
        body_descriptor => <<"ResourceAddParams">>,
        response_descriptor => <<"BetaManagedAgentsFileResource">>
    },
    Input = #{
        bindings => #{session_id => SessionId},
        body => maps:without([session_id, betas], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
add(_, _, _) ->
    {error, {invalid_option, session_id}}.

-doc "Remove a resource from a managed session with default client options.".
-spec delete(anthropic_client:client(), id_params()) -> result().
delete(Client, Params) ->
    delete(Client, Params, #{}).

-doc "Remove a resource from a managed session and return the requested response representation.".
-spec delete(anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()) ->
    result().
delete(Client, #{session_id := SessionId, resource_id := ResourceId} = Params, Options) when
    is_map(Params)
->
    Target = #{
        required_beta => <<"managed-agents-2026-04-01">>,
        template => <<"/v1/sessions/{session_id}/resources/{resource_id}">>,
        method => delete,
        response_descriptor => <<"BetaManagedAgentsDeleteSessionResource">>
    },
    Input = #{
        bindings => #{session_id => SessionId, resource_id => ResourceId},
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
delete(_, _, _) ->
    {error, {invalid_option, resource_id}}.

-doc "List resources attached to a managed session with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List resources attached to a managed session and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, #{session_id := SessionId} = Params, Options) when is_map(Params) ->
    Target = #{
        required_beta => <<"managed-agents-2026-04-01">>,
        template => <<"/v1/sessions/{session_id}/resources">>,
        method => get,
        query_descriptor => <<"ResourceListParams">>,
        response_descriptor => <<"Wire.BetaManagedAgentsListSessionResources">>,
        page => page_cursor
    },
    Input = #{
        bindings => #{session_id => SessionId},
        query_params => maps:with([limit, page], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list(_, _, _) ->
    {error, {invalid_option, session_id}}.

-doc "Retrieve one attached resource with default client options.".
-spec retrieve(anthropic_client:client(), id_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve one attached resource and return the requested response representation.".
-spec retrieve(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
retrieve(Client, #{session_id := SessionId, resource_id := ResourceId} = Params, Options) when
    is_map(Params)
->
    Target = #{
        required_beta => <<"managed-agents-2026-04-01">>,
        template => <<"/v1/sessions/{session_id}/resources/{resource_id}">>,
        method => get,
        response_descriptor => <<"ResourceRetrieveResponse">>
    },
    Input = #{
        bindings => #{session_id => SessionId, resource_id => ResourceId},
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
retrieve(_, _, _) ->
    {error, {invalid_option, resource_id}}.

-doc "Update the authorization token of an attached resource with default client options.".
-spec update(anthropic_client:client(), update_params()) -> result().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Update the authorization token of an attached resource and return the requested response representation.".
-spec update(
    anthropic_client:client(), update_params(), anthropic_resource_request:batch_id_options()
) -> result().
update(
    Client,
    #{session_id := SessionId, resource_id := ResourceId, authorization_token := _} = Params,
    Options
) when is_map(Params) ->
    Target = #{
        required_beta => <<"managed-agents-2026-04-01">>,
        template => <<"/v1/sessions/{session_id}/resources/{resource_id}">>,
        method => post,
        body_descriptor => <<"ResourceUpdateParams">>,
        response_descriptor => <<"ResourceUpdateResponse">>
    },
    Input = #{
        bindings => #{session_id => SessionId, resource_id => ResourceId},
        body => maps:without([session_id, resource_id, betas], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
update(_, _, _) ->
    {error, {invalid_option, resource_id}}.
