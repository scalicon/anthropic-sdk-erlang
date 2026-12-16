%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_deployments).

-moduledoc "Manage beta deployment configurations and trigger individual runs.".

-export([
    archive/2, archive/3,
    pause/2, pause/3,
    retrieve/2, retrieve/3,
    run/2, run/3,
    unpause/2, unpause/3,
    create/2, create/3,
    list/2, list/3,
    update/2, update/3
]).
-export_type([id_params/0, create_params/0, list_params/0, update_params/0]).

-type int32() :: -2147483648..2147483647.
-type json_object() :: #{atom() | binary() => json:encode_value() | omit}.
-type id_params() :: #{deployment_id := binary(), betas => [binary()] | omit}.
-type create_params() :: #{
    agent := json_object(),
    environment_id := binary(),
    initial_events := [json_object()],
    name := binary(),
    budget => json_object() | null | omit,
    description => binary() | null | omit,
    metadata => #{binary() => binary()} | omit,
    resources => [json_object()] | omit,
    schedule => json_object() | null | omit,
    vault_ids => [binary()] | omit,
    betas => [binary()] | omit
}.
-type update_params() :: #{
    deployment_id := binary(),
    agent => json_object() | omit,
    environment_id => binary() | omit,
    initial_events => [json_object()] | omit,
    name => binary() | omit,
    budget => json_object() | null | omit,
    description => binary() | null | omit,
    metadata => #{binary() => binary() | null} | null | omit,
    resources => [json_object()] | null | omit,
    schedule => json_object() | null | omit,
    vault_ids => [binary()] | null | omit,
    betas => [binary()] | omit
}.
-type list_params() :: #{
    agent_id => binary() | omit,
    created_at_gte => binary() | omit,
    created_at_lte => binary() | omit,
    include_archived => boolean() | omit,
    limit => int32() | omit,
    page => binary() | omit,
    status => binary() | omit,
    betas => [binary()] | omit
}.
-type options() :: anthropic_resource_request:batch_id_options().
-type list_options() :: anthropic_resource_request:batch_list_options().
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.
-type member_target() :: #{
    method := get | post,
    template := binary(),
    descriptor => anthropic_schema:descriptor_id(),
    response_descriptor => anthropic_schema:descriptor_id()
}.

-define(COLLECTION, <<"/v1/deployments">>).
-define(MEMBER, "/v1/deployments/{deployment_id}").

-doc "Archive a deployment with default request options.".
-spec archive(anthropic_client:client(), id_params()) -> result().
archive(Client, Params) ->
    archive(Client, Params, #{}).

-doc "Archive a deployment and return the selected representation.".
-spec archive(anthropic_client:client(), id_params(), options()) -> result().
archive(Client, Params, Options) ->
    Target = #{method => post, template => <<?MEMBER, "/archive">>},
    member(Client, Target, Params, none, Options).

-doc "Pause scheduled triggers with default request options.".
-spec pause(anthropic_client:client(), id_params()) -> result().
pause(Client, Params) ->
    pause(Client, Params, #{}).

-doc "Pause scheduled triggers and return the selected representation.".
-spec pause(anthropic_client:client(), id_params(), options()) -> result().
pause(Client, Params, Options) ->
    Target = #{method => post, template => <<?MEMBER, "/pause">>},
    member(Client, Target, Params, none, Options).

-doc "Retrieve deployment configuration with default request options.".
-spec retrieve(anthropic_client:client(), id_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve deployment configuration and return the selected representation.".
-spec retrieve(anthropic_client:client(), id_params(), options()) -> result().
retrieve(Client, Params, Options) ->
    Target = #{method => get, template => <<?MEMBER>>},
    member(Client, Target, Params, none, Options).

-doc "Start a deployment run with default request options.".
-spec run(anthropic_client:client(), id_params()) -> result().
run(Client, Params) ->
    run(Client, Params, #{}).

-doc "Start a deployment run and return the selected representation.".
-spec run(anthropic_client:client(), id_params(), options()) -> result().
run(Client, Params, Options) ->
    Target = #{
        method => post,
        template => <<?MEMBER, "/run">>,
        response_descriptor => <<"BetaManagedAgentsDeploymentRun">>
    },
    member(Client, Target, Params, none, Options).

-doc "Resume scheduled triggers with default request options.".
-spec unpause(anthropic_client:client(), id_params()) -> result().
unpause(Client, Params) ->
    unpause(Client, Params, #{}).

-doc "Resume scheduled triggers and return the selected representation.".
-spec unpause(anthropic_client:client(), id_params(), options()) -> result().
unpause(Client, Params, Options) ->
    Target = #{method => post, template => <<?MEMBER, "/unpause">>},
    member(Client, Target, Params, none, Options).

-doc "Create a deployment for an agent and environment with default request options.".
-spec create(anthropic_client:client(), create_params()) -> result().
create(Client, Params) ->
    create(Client, Params, #{}).

-doc "Create a deployment for an agent and environment and return the selected representation.".
-spec create(anthropic_client:client(), create_params(), options()) -> result().
create(
    Client, #{agent := _, environment_id := _, initial_events := _, name := _} = Params, Options
) ->
    Endpoint = #{
        required_beta => <<"managed-agents-2026-04-01">>,
        template => ?COLLECTION,
        betas => maps:get(betas, Params, omit)
    },
    Body = maps:remove(betas, Params),
    Prepare = fun(View, Path, Resolved) ->
        Target = #{
            method => post,
            path => Path,
            mode => parsed,
            descriptor => <<"DeploymentCreateParams">>,
            response_descriptor => <<"BetaManagedAgentsDeployment">>
        },
        anthropic_resource_request:dispatch(View, Target, Body, Resolved, none)
    end,
    anthropic_resource_request:with_endpoint(Client, Endpoint, Options, Prepare);
create(_, _, _) ->
    {error, {invalid_option, deployment_params}}.

-doc "List deployments with optional status and date filters with default request options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List deployments with optional status and date filters and return the selected representation.".
-spec list(anthropic_client:client(), list_params(), list_options()) -> list_result().
list(Client, Params, Options) when is_map(Params) ->
    Endpoint = #{
        required_beta => <<"managed-agents-2026-04-01">>,
        template => ?COLLECTION,
        betas => maps:get(betas, Params, omit)
    },
    Fields = maps:remove(betas, Params),
    Prepare = fun(View, Path, Resolved) ->
        Target = #{
            path => Path,
            query_descriptor => <<"DeploymentListParams">>,
            page => page_cursor,
            response_descriptor => <<"Beta.Deployments.Page">>
        },
        anthropic_resource_request:list_endpoint(View, Target, Fields, Resolved)
    end,
    anthropic_resource_request:with_endpoint(Client, Endpoint, Options, Prepare);
list(_, _, _) ->
    {error, {invalid_option, query}}.

-doc "Update the supplied deployment fields with default request options.".
-spec update(anthropic_client:client(), update_params()) -> result().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Update the supplied deployment fields and return the selected representation.".
-spec update(anthropic_client:client(), update_params(), options()) -> result().
update(Client, Params, Options) when is_map(Params) ->
    Target = #{method => post, template => <<?MEMBER>>, descriptor => <<"DeploymentUpdateParams">>},
    member(Client, Target, Params, maps:without([deployment_id, betas], Params), Options);
update(_, _, _) ->
    {error, {invalid_option, deployment_id}}.

-doc "Send the member request with its path ID and beta headers resolved.".
-spec member(
    anthropic_client:client(), member_target(), id_params(), none | json_object(), options()
) -> result().
member(Client, Target, #{deployment_id := Id} = Params, Body, Options) ->
    case
        anthropic_resource_request:with_betas(
            maps:get(betas, Params, omit), <<"managed-agents-2026-04-01">>, Options
        )
    of
        {ok, Resolved} ->
            Binding = maps:merge(
                #{response_descriptor => <<"BetaManagedAgentsDeployment">>}, Target
            ),
            anthropic_resource_request:member(
                Client, Binding, #{deployment_id => Id}, Body, Resolved
            );
        {error, _} = Error ->
            Error
    end;
member(_, _, _, _, _) ->
    {error, {invalid_option, deployment_id}}.
