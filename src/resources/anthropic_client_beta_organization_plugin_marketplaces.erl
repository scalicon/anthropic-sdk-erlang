%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_organization_plugin_marketplaces).

-moduledoc "Read and validate Claude Code plugin marketplaces.".

-export([
    list/2, list/3,
    retrieve/2, retrieve/3,
    update/2, update/3,
    validate_repository/2, validate_repository/3
]).
-export_type([list_params/0, retrieve_params/0, update_params/0, repository_params/0]).
-export([validate_archive/2, validate_archive/3]).
-export_type([archive_params/0]).

-type archive_params() :: #{
    archive := anthropic_client_files:upload_file(), betas => [binary()] | omit
}.

-type list_params() :: #{
    limit => 1..1000 | omit,
    page => binary() | null | omit,
    organization_id => binary() | null | omit,
    owner_type => binary() | null | omit,
    source => binary() | null | omit,
    betas => [binary()] | omit
}.
-type retrieve_params() :: #{
    marketplace_id := binary(),
    organization_id => binary() | null | omit,
    betas => [binary()] | omit
}.
-type update_params() :: #{
    marketplace_id := binary(),
    default_installation_preference := binary(),
    betas => [binary()] | omit
}.
-type repository_params() :: #{
    repository_url := binary(), ref => binary() | null | omit, betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "Validate an archive on the service using default request options.".
-spec validate_archive(anthropic_client:client(), archive_params()) -> result().
validate_archive(Client, Params) ->
    validate_archive(Client, Params, #{}).

-doc "Upload the source as a multipart archive part and return the validation response.".
-spec validate_archive(
    anthropic_client:client(), archive_params(), anthropic_resource_request:batch_id_options()
) -> result().
validate_archive(Client, #{archive := #{source := _} = File} = Params, Options) ->
    case
        anthropic_resource_request:with_betas(
            maps:get(betas, Params, omit), <<"ce-plugins-2026-09-01">>, Options
        )
    of
        {ok, Resolved} ->
            validate_multipart(Client, File, Resolved);
        {error, _} = Error ->
            Error
    end;
validate_archive(_, _, _) ->
    {error, {invalid_option, archive}}.

-doc "Prepare the single archive part and extra form fields with shared ownership handling.".
-spec validate_multipart(
    anthropic_client:client(),
    anthropic_client_files:upload_file(),
    anthropic_resource_request:batch_id_options()
) -> result().
validate_multipart(Client, File, Options) ->
    case maps:get(extra_json, Options, #{}) of
        Extra when is_map(Extra) ->
            Target = #{
                response_descriptor => <<"BetaPluginMarketplace">>,
                method => post,
                path => <<"/v1/organizations/plugin_marketplaces/validate_archive">>,
                mode => parsed
            },
            Form = anthropic_resource_request:form_parts(Extra),
            Parts = Form ++ [File#{name => <<"archive">>}],
            anthropic_resource_request:dispatch(
                Client, Target, #{multipart => Parts}, Options, none
            );
        _ ->
            {error, {invalid_option, extra_json}}
    end.

-doc "List marketplaces using optional owner and source filters with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List marketplaces using optional owner and source filters and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"Beta.Organization.PluginMarketplaces.Page">>,
        template => <<"/v1/organizations/plugin_marketplaces">>,
        method => get,
        query_descriptor => <<"PluginMarketplaceListParams">>,
        required_beta => <<"ce-plugins-2026-09-01">>,
        page => page_cursor
    },
    Input = #{
        query_params => maps:with([limit, page, organization_id, owner_type, source], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Retrieve one plugin marketplace with default client options.".
-spec retrieve(anthropic_client:client(), retrieve_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve one plugin marketplace and return the requested response representation.".
-spec retrieve(
    anthropic_client:client(), retrieve_params(), anthropic_resource_request:batch_id_options()
) -> result().
retrieve(Client, #{marketplace_id := MarketplaceId} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaPluginMarketplace">>,
        template => <<"/v1/organizations/plugin_marketplaces/{marketplace_id}">>,
        method => get,
        query_descriptor => <<"PluginMarketplaceRetrieveParams">>,
        required_beta => <<"ce-plugins-2026-09-01">>
    },
    Input = #{
        bindings => #{marketplace_id => MarketplaceId},
        query_params => maps:with([organization_id], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
retrieve(_, _, _) ->
    {error, {invalid_option, marketplace_id}}.

-doc "Update the default marketplace installation preference with default client options.".
-spec update(anthropic_client:client(), update_params()) -> result().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Update the default marketplace installation preference and return the requested response representation.".
-spec update(
    anthropic_client:client(), update_params(), anthropic_resource_request:batch_id_options()
) -> result().
update(
    Client,
    #{marketplace_id := MarketplaceId, default_installation_preference := _} = Params,
    Options
) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaPluginMarketplace">>,
        template => <<"/v1/organizations/plugin_marketplaces/{marketplace_id}">>,
        method => post,
        body_descriptor => <<"PluginMarketplaceUpdateParams">>,
        required_beta => <<"ce-plugins-2026-09-01">>
    },
    Input = #{
        bindings => #{marketplace_id => MarketplaceId},
        body => maps:without([marketplace_id, betas], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
update(_, _, _) ->
    {error, {invalid_option, marketplace_id}}.

-doc "Ask the service to validate a repository as a marketplace source with default client options.".
-spec validate_repository(anthropic_client:client(), repository_params()) -> result().
validate_repository(Client, Params) ->
    validate_repository(Client, Params, #{}).

-doc "Ask the service to validate a repository as a marketplace source and return the requested response representation.".
-spec validate_repository(
    anthropic_client:client(), repository_params(), anthropic_resource_request:batch_id_options()
) -> result().
validate_repository(Client, #{repository_url := _} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaPluginMarketplaceValidationReport">>,
        template => <<"/v1/organizations/plugin_marketplaces/validate_repository">>,
        method => post,
        body_descriptor => <<"PluginMarketplaceValidateRepositoryParams">>,
        required_beta => <<"ce-plugins-2026-09-01">>
    },
    Input = #{body => maps:without([betas], Params), betas => maps:get(betas, Params, omit)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
validate_repository(_, _, _) ->
    {error, {invalid_option, params}}.
