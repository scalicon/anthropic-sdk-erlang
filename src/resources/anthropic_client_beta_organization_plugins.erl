%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_organization_plugins).

-moduledoc "Manage the plugin versions served by a Claude Code organization.".

-export([delete/2, delete/3, list/2, list/3, retrieve/2, retrieve/3, update/2, update/3]).
-export_type([id_params/0, list_params/0, retrieve_params/0, update_params/0]).
-export([create/2, create/3]).
-export_type([create_params/0]).

-type create_params() :: #{
    files := [anthropic_client_skills:skill_file(), ...],
    marketplace_id => binary() | omit,
    release_notes => binary() | omit,
    betas => [binary()] | omit
}.

-type id_params() :: #{plugin_id := binary(), betas => [binary()] | omit}.
-type retrieve_params() :: #{
    plugin_id := binary(), organization_id => binary() | null | omit, betas => [binary()] | omit
}.
-type update_params() :: #{
    plugin_id := binary(), served_version_id := binary(), betas => [binary()] | omit
}.
-type list_params() :: #{
    created_at_gt => binary() | null | omit,
    created_at_gte => binary() | null | omit,
    created_at_lt => binary() | null | omit,
    created_at_lte => binary() | null | omit,
    limit => 1..1000 | omit,
    page => binary() | null | omit,
    marketplace_id => binary() | null | omit,
    organization_id => binary() | null | omit,
    owner_type => binary() | null | omit,
    owner_user_id => binary() | null | omit,
    betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "Create a plugin with default request options.".
-spec create(anthropic_client:client(), create_params()) -> result().
create(Client, Params) ->
    create(Client, Params, #{}).

-doc "Upload ordered plugin files and optional marketplace and release metadata.".
-spec create(
    anthropic_client:client(), create_params(), anthropic_resource_request:batch_id_options()
) -> result().
create(Client, #{files := Files} = Params, Options) ->
    case
        anthropic_resource_request:with_betas(
            maps:get(betas, Params, omit), <<"ce-plugins-2026-09-01">>, Options
        )
    of
        {ok, Resolved} ->
            Fields = #{
                <<"marketplace_id">> => maps:get(marketplace_id, Params, omit),
                <<"release_notes">> => maps:get(release_notes, Params, omit)
            },
            anthropic_client_skills:upload_skill(
                Client,
                #{path => <<"/v1/organizations/plugins">>, response_descriptor => <<"BetaPlugin">>},
                Files,
                Fields,
                Resolved
            );
        {error, _} = Error ->
            Error
    end;
create(_, _, _) ->
    {error, {invalid_option, files}}.

-doc "Delete a plugin with default client options.".
-spec delete(anthropic_client:client(), id_params()) -> result().
delete(Client, Params) ->
    delete(Client, Params, #{}).

-doc "Delete a plugin and return the requested response representation.".
-spec delete(anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()) ->
    result().
delete(Client, #{plugin_id := PluginId} = Params, Options) when is_map(Params) ->
    Target = #{
        template => <<"/v1/organizations/plugins/{plugin_id}">>,
        method => delete,
        response_descriptor => <<"BetaDeletedPlugin">>,
        required_beta => <<"ce-plugins-2026-09-01">>
    },
    Input = #{bindings => #{plugin_id => PluginId}, betas => maps:get(betas, Params, omit)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
delete(_, _, _) ->
    {error, {invalid_option, plugin_id}}.

-doc "List the plugins visible under the supplied filters with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List the plugins visible under the supplied filters and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, Params, Options) when is_map(Params) ->
    Target = #{
        template => <<"/v1/organizations/plugins">>,
        method => get,
        query_descriptor => <<"Beta.Organization.PluginListParams">>,
        response_descriptor => <<"Beta.Organization.Plugins.Page">>,
        required_beta => <<"ce-plugins-2026-09-01">>,
        page => page_cursor
    },
    Input = #{
        query_params => maps:with(
            [
                created_at_gt,
                created_at_gte,
                created_at_lt,
                created_at_lte,
                limit,
                page,
                marketplace_id,
                organization_id,
                owner_type,
                owner_user_id
            ],
            Params
        ),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Read the metadata of one plugin with default client options.".
-spec retrieve(anthropic_client:client(), retrieve_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Read the metadata of one plugin and return the requested response representation.".
-spec retrieve(
    anthropic_client:client(), retrieve_params(), anthropic_resource_request:batch_id_options()
) -> result().
retrieve(Client, #{plugin_id := PluginId} = Params, Options) when is_map(Params) ->
    Target = #{
        template => <<"/v1/organizations/plugins/{plugin_id}">>,
        method => get,
        query_descriptor => <<"PluginRetrieveParams">>,
        response_descriptor => <<"BetaPlugin">>,
        required_beta => <<"ce-plugins-2026-09-01">>
    },
    Input = #{
        bindings => #{plugin_id => PluginId},
        query_params => maps:with([organization_id], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
retrieve(_, _, _) ->
    {error, {invalid_option, plugin_id}}.

-doc "Set the plugin's served version with default client options.".
-spec update(anthropic_client:client(), update_params()) -> result().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Set the plugin's served version and return the requested response representation.".
-spec update(
    anthropic_client:client(), update_params(), anthropic_resource_request:batch_id_options()
) -> result().
update(Client, #{plugin_id := PluginId, served_version_id := _} = Params, Options) when
    is_map(Params)
->
    Target = #{
        template => <<"/v1/organizations/plugins/{plugin_id}">>,
        method => post,
        body_descriptor => <<"PluginUpdateParams">>,
        response_descriptor => <<"BetaPlugin">>,
        required_beta => <<"ce-plugins-2026-09-01">>
    },
    Input = #{
        bindings => #{plugin_id => PluginId},
        body => maps:without([plugin_id, betas], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
update(_, _, _) ->
    {error, {invalid_option, plugin_id}}.
