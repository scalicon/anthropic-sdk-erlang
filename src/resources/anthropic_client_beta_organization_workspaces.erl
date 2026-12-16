%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_organization_workspaces).

-moduledoc "Manage workspaces through the organization API with the supplied client credentials. Beta flags are optional.".

-export([archive/2, archive/3, list/2, list/3, retrieve/2, retrieve/3]).
-export_type([id_params/0, list_params/0]).
-export([create/2, create/3, update/2, update/3]).
-export_type([create_params/0, update_params/0]).

-type optional_string() :: binary() | null | omit.
-type create_residency() :: #{
    allowed_inference_geos => [binary()] | binary() | null | omit,
    default_inference_geo => optional_string(),
    workspace_geo => optional_string()
}.
-type update_residency() :: #{
    allowed_inference_geos => [binary()] | binary() | null | omit,
    default_inference_geo => optional_string()
}.
-type privacy_storage() :: #{type := binary(), external_storage_id => binary()}.
-type privacy() :: #{
    human_review => #{type := binary()} | omit,
    safeguards_storage => privacy_storage() | omit,
    transcripts_storage => privacy_storage() | omit
}.
-type create_params() :: #{
    name := binary(),
    data_residency => create_residency() | null | omit,
    display_color => optional_string(),
    external_key_id => optional_string(),
    inference_data_privacy => privacy() | null | omit,
    tags => #{binary() => binary()} | null | omit,
    user_profile_id => optional_string(),
    betas => [binary()] | omit
}.
-type update_params() :: #{
    workspace_id := binary(),
    data_residency => update_residency() | null | omit,
    display_color => binary() | omit,
    external_key_id => binary() | omit,
    inference_data_privacy => privacy() | null | omit,
    name => binary() | omit,
    tags => #{binary() => binary() | null} | null | omit,
    user_profile_id => binary() | omit,
    betas => [binary()] | omit
}.

-type id_params() :: #{
    workspace_id := binary(),
    betas => [binary()] | omit
}.
-type options() :: anthropic_resource_request:batch_id_options().
-type response() :: anthropic_http:dispatch_result().
-type list_params() :: #{
    after_id => binary() | omit,
    before_id => binary() | omit,
    ids => [binary()] | omit,
    include_archived => boolean() | omit,
    include_default => boolean() | omit,
    limit => 1..1000 | omit,
    user_profile_ids => [binary()] | omit,
    betas => [binary()] | omit
}.
-type list_options() :: anthropic_resource_request:batch_list_options().
-type list_result() :: response() | {ok, anthropic_page:page()}.

-doc "Archive the resource with default client options.".
-spec archive(anthropic_client:client(), id_params()) -> response().
archive(Client, Params) ->
    archive(Client, Params, #{}).

-doc "Archive the resource with the given representation and optional beta flags.".
-spec archive(anthropic_client:client(), id_params(), options()) -> response().
archive(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_organization_workspaces:lookup_resource(
                Client, maps:remove(betas, Params), Resolved, #{
                    method => post,
                    template => <<"/v1/organizations/workspaces/{workspace_id}/archive">>,
                    response_descriptor => <<"BetaWorkspace">>
                }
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
-spec list(anthropic_client:client(), list_params(), list_options()) -> list_result().
list(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_organization_workspaces:list_resource(
                Client,
                maps:remove(betas, Params),
                Resolved,
                <<"Beta.Organization.Workspaces.Page">>
            );
        {error, _} = Error ->
            Error
    end;
list(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Retrieve the resource with default client options.".
-spec retrieve(anthropic_client:client(), id_params()) -> response().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve the resource with the given representation and optional beta flags.".
-spec retrieve(anthropic_client:client(), id_params(), options()) -> response().
retrieve(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_organization_workspaces:lookup_resource(
                Client, maps:remove(betas, Params), Resolved, #{
                    method => get,
                    template => <<"/v1/organizations/workspaces/{workspace_id}">>,
                    response_descriptor => <<"BetaWorkspace">>
                }
            );
        {error, _} = Error ->
            Error
    end;
retrieve(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Create the beta resource with default request options.".
-spec create(anthropic_client:client(), create_params()) -> response().
create(Client, Params) ->
    create(Client, Params, #{}).

-doc "Create the resource using its beta request schema and the selected HTTP representation.".
-spec create(
    anthropic_client:client(), create_params(), anthropic_resource_request:batch_id_options()
) -> response().
create(Client, #{name := _} = Params, Options) ->
    Target = #{
        template => <<"/v1/organizations/workspaces">>,
        method => post,
        body_descriptor => <<"Beta.Organization.WorkspaceCreateParams">>,
        response_descriptor => <<"BetaWorkspace">>
    },
    Input = #{body => maps:without([betas], Params), betas => maps:get(betas, Params, omit)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
create(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Update the beta resource with default request options.".
-spec update(anthropic_client:client(), update_params()) -> response().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Update the resource using its beta request schema and the selected HTTP representation.".
-spec update(
    anthropic_client:client(), update_params(), anthropic_resource_request:batch_id_options()
) -> response().
update(Client, #{workspace_id := Id} = Params, Options) ->
    Target = #{
        template => <<"/v1/organizations/workspaces/{workspace_id}">>,
        method => post,
        body_descriptor => <<"Beta.Organization.WorkspaceUpdateParams">>,
        response_descriptor => <<"BetaWorkspace">>
    },
    Input = #{
        bindings => #{workspace_id => Id},
        body => maps:without([betas, workspace_id], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
update(_, _, _) ->
    {error, {invalid_option, workspace_id}}.
