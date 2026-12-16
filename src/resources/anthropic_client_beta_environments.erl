%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_environments).

-moduledoc "Manage cloud and self-hosted execution environment settings.".

-export([
    archive/2, archive/3,
    create/2, create/3,
    delete/2, delete/3,
    list/2, list/3,
    retrieve/2, retrieve/3,
    update/2, update/3
]).
-export_type([id_params/0, create_params/0, list_params/0, update_params/0]).

-type json_object() :: #{atom() | binary() => json:encode_value() | omit}.
-type config() :: #{
    type := binary(),
    networking => json_object() | null | omit,
    packages => json_object() | null | omit
}.
-type id_params() :: #{environment_id := binary(), betas => [binary()] | omit}.
-type create_params() :: #{
    name := binary(),
    config => config() | null | omit,
    description => binary() | null | omit,
    metadata => #{binary() => binary()} | omit,
    scope => binary() | null | omit,
    betas => [binary()] | omit
}.
-type update_params() :: #{
    environment_id := binary(),
    config => config() | null | omit,
    description => binary() | null | omit,
    metadata => #{binary() => binary() | null} | omit,
    name => binary() | null | omit,
    scope => binary() | null | omit,
    betas => [binary()] | omit
}.
-type list_params() :: #{
    include_archived => boolean() | omit,
    limit => -2147483648..2147483647 | omit,
    page => binary() | null | omit,
    betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "Archive an execution environment with default client options.".
-spec archive(anthropic_client:client(), id_params()) -> result().
archive(Client, Params) ->
    archive(Client, Params, #{}).

-doc "Archive an execution environment and return the requested response representation.".
-spec archive(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
archive(Client, #{environment_id := EnvironmentId} = Params, Options) when is_map(Params) ->
    Target = #{
        template => <<"/v1/environments/{environment_id}/archive">>,
        method => post,
        response_descriptor => <<"BetaEnvironment">>,
        required_beta => <<"managed-agents-2026-04-01">>
    },
    Input = #{
        bindings => #{environment_id => EnvironmentId}, betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
archive(_, _, _) ->
    {error, {invalid_option, environment_id}}.

-doc "Create a named execution environment with default client options.".
-spec create(anthropic_client:client(), create_params()) -> result().
create(Client, Params) ->
    create(Client, Params, #{}).

-doc "Create a named execution environment and return the requested response representation.".
-spec create(
    anthropic_client:client(), create_params(), anthropic_resource_request:batch_id_options()
) -> result().
create(Client, #{name := _} = Params, Options) when is_map(Params) ->
    Target = #{
        template => <<"/v1/environments">>,
        method => post,
        response_descriptor => <<"BetaEnvironment">>,
        required_beta => <<"managed-agents-2026-04-01">>,
        body_descriptor => <<"EnvironmentCreateParams">>
    },
    Input = #{body => maps:without([betas], Params), betas => maps:get(betas, Params, omit)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
create(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Delete an execution environment with default client options.".
-spec delete(anthropic_client:client(), id_params()) -> result().
delete(Client, Params) ->
    delete(Client, Params, #{}).

-doc "Delete an execution environment and return the requested response representation.".
-spec delete(anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()) ->
    result().
delete(Client, #{environment_id := EnvironmentId} = Params, Options) when is_map(Params) ->
    Target = #{
        template => <<"/v1/environments/{environment_id}">>,
        method => delete,
        response_descriptor => <<"BetaEnvironmentDeleteResponse">>,
        required_beta => <<"managed-agents-2026-04-01">>
    },
    Input = #{
        bindings => #{environment_id => EnvironmentId}, betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
delete(_, _, _) ->
    {error, {invalid_option, environment_id}}.

-doc "List execution environments with cursor pagination with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List execution environments with cursor pagination and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, Params, Options) when is_map(Params) ->
    Target = #{
        template => <<"/v1/environments">>,
        method => get,
        required_beta => <<"managed-agents-2026-04-01">>,
        query_descriptor => <<"EnvironmentListParams">>,
        response_descriptor => <<"Wire.BetaEnvironmentListResponse">>,
        page => page_cursor
    },
    Input = #{
        query_params => maps:with([include_archived, limit, page], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Retrieve the configuration of an execution environment with default client options.".
-spec retrieve(anthropic_client:client(), id_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve the configuration of an execution environment and return the requested response representation.".
-spec retrieve(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
retrieve(Client, #{environment_id := EnvironmentId} = Params, Options) when is_map(Params) ->
    Target = #{
        template => <<"/v1/environments/{environment_id}">>,
        method => get,
        response_descriptor => <<"BetaEnvironment">>,
        required_beta => <<"managed-agents-2026-04-01">>
    },
    Input = #{
        bindings => #{environment_id => EnvironmentId}, betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
retrieve(_, _, _) ->
    {error, {invalid_option, environment_id}}.

-doc "Update the supplied environment settings with default client options.".
-spec update(anthropic_client:client(), update_params()) -> result().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Update the supplied environment settings and return the requested response representation.".
-spec update(
    anthropic_client:client(), update_params(), anthropic_resource_request:batch_id_options()
) -> result().
update(Client, #{environment_id := EnvironmentId} = Params, Options) when is_map(Params) ->
    Target = #{
        template => <<"/v1/environments/{environment_id}">>,
        method => post,
        response_descriptor => <<"BetaEnvironment">>,
        required_beta => <<"managed-agents-2026-04-01">>,
        body_descriptor => <<"EnvironmentUpdateParams">>
    },
    Input = #{
        bindings => #{environment_id => EnvironmentId},
        body => maps:without([environment_id, betas], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
update(_, _, _) ->
    {error, {invalid_option, environment_id}}.
