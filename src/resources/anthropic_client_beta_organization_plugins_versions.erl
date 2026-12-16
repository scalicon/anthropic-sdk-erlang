%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_organization_plugins_versions).

-moduledoc "Read the versions of an organization plugin.".

-export([list/2, list/3, retrieve/2, retrieve/3]).
-export_type([list_params/0, retrieve_params/0]).
-export([create/2, create/3, download/2, download/3]).
-export_type([create_params/0]).

-type create_params() :: #{
    plugin_id := binary(),
    files := [anthropic_client_skills:skill_file(), ...],
    release_notes => binary() | omit,
    betas => [binary()] | omit
}.
-type options() :: anthropic_resource_request:batch_id_options().
-type download_result() :: anthropic_client_files:download_result().

-type retrieve_params() :: #{
    plugin_id := binary(),
    version := binary(),
    organization_id => binary() | null | omit,
    betas => [binary()] | omit
}.
-type list_params() :: #{
    plugin_id := binary(),
    limit => 1..1000 | omit,
    page => binary() | null | omit,
    organization_id => binary() | null | omit,
    betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "Upload a plugin version with default request options.".
-spec create(anthropic_client:client(), create_params()) -> result().
create(Client, Params) ->
    create(Client, Params, #{}).

-doc "Create a plugin version using the shared ordered multipart file lifecycle.".
-spec create(anthropic_client:client(), create_params(), options()) -> result().
create(Client, #{plugin_id := Id, files := Files} = Params, Options) ->
    Endpoint = #{
        template => <<"/v1/organizations/plugins/{plugin_id}/versions">>,
        bindings => #{plugin_id => Id},
        required_beta => <<"ce-plugins-2026-09-01">>,
        betas => maps:get(betas, Params, omit)
    },
    Fields = #{<<"release_notes">> => maps:get(release_notes, Params, omit)},
    Upload = fun(View, Path, Resolved) ->
        anthropic_client_skills:upload_skill(
            View,
            #{path => Path, response_descriptor => <<"BetaPluginVersion">>},
            Files,
            Fields,
            Resolved
        )
    end,
    anthropic_resource_request:with_endpoint(Client, Endpoint, Options, Upload);
create(_, _, _) ->
    {error, {invalid_option, files}}.

-doc "Download a version archive with default request options.".
-spec download(anthropic_client:client(), retrieve_params()) -> download_result().
download(Client, Params) ->
    download(Client, Params, #{}).

-doc "Download bytes for a version, retaining the optional organization query selector.".
-spec download(anthropic_client:client(), retrieve_params(), options()) -> download_result().
download(Client, #{plugin_id := Id, version := Version} = Params, Options) ->
    Endpoint = #{
        template => <<"/v1/organizations/plugins/{plugin_id}/versions/{version}/content">>,
        bindings => #{plugin_id => Id, version => Version},
        required_beta => <<"ce-plugins-2026-09-01">>,
        betas => maps:get(betas, Params, omit)
    },
    Fields = maps:with([plugin_id, organization_id], Params),
    Read = fun(View, Path, Resolved) ->
        case anthropic_resource_request:query_fields(<<"VersionDownloadParams">>, Fields) of
            {ok, Query} ->
                Target = #{method => get, path => Path, mode => raw, query => Query},
                anthropic_client_files:download_target(View, Target, Resolved);
            {error, _} = Error ->
                Error
        end
    end,
    anthropic_resource_request:with_endpoint(Client, Endpoint, Options, Read);
download(_, _, _) ->
    {error, {invalid_option, plugin_id}}.

-doc "List the versions of the selected plugin with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List the versions of the selected plugin and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, #{plugin_id := PluginId} = Params, Options) when is_map(Params) ->
    Target = #{
        template => <<"/v1/organizations/plugins/{plugin_id}/versions">>,
        method => get,
        query_descriptor => <<"Beta.Organization.Plugins.VersionListParams">>,
        response_descriptor => <<"Beta.Organization.Plugins.Versions.Page">>,
        required_beta => <<"ce-plugins-2026-09-01">>,
        page => page_cursor
    },
    Input = #{
        bindings => #{plugin_id => PluginId},
        query_params => maps:with([limit, page, organization_id], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list(_, _, _) ->
    {error, {invalid_option, plugin_id}}.

-doc "Retrieve metadata for one version of a plugin with default client options.".
-spec retrieve(anthropic_client:client(), retrieve_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve metadata for one version of a plugin and return the requested response representation.".
-spec retrieve(
    anthropic_client:client(), retrieve_params(), anthropic_resource_request:batch_id_options()
) -> result().
retrieve(Client, #{plugin_id := PluginId, version := Version} = Params, Options) when
    is_map(Params)
->
    Target = #{
        template => <<"/v1/organizations/plugins/{plugin_id}/versions/{version}">>,
        method => get,
        query_descriptor => <<"VersionRetrieveParams">>,
        response_descriptor => <<"BetaPluginVersion">>,
        required_beta => <<"ce-plugins-2026-09-01">>
    },
    Input = #{
        bindings => #{plugin_id => PluginId, version => Version},
        query_params => maps:with([organization_id], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
retrieve(_, _, _) ->
    {error, {invalid_option, version}}.
