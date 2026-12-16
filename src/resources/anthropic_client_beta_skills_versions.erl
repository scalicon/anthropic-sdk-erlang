%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_skills_versions).

-moduledoc "Access beta skill version operations with optional beta and workspace headers.".

-export([
    create/2, create/3,
    list/2, list/3,
    retrieve/2, retrieve/3,
    delete/2, delete/3,
    download/2, download/3
]).
-export_type([create_params/0, list_params/0, member_params/0]).

-type create_params() :: #{
    skill_id := binary(),
    files := [anthropic_client_skills:skill_file(), ...],
    betas => [binary()] | omit
}.
-type list_params() :: #{
    skill_id := binary(),
    limit => 1..1000 | null | omit,
    page => binary() | null | omit,
    betas => [binary()] | omit
}.
-type member_params() :: #{skill_id := binary(), version := binary(), betas => [binary()] | omit}.
-type options() :: anthropic_resource_request:batch_id_options().
-type list_options() :: anthropic_resource_request:batch_list_options().
-type response() :: anthropic_http:dispatch_result().
-type list_result() :: response() | {ok, anthropic_page:page()}.
-type download_result() :: anthropic_client_files:download_result().

-doc "Create a skill version with default client options.".
-spec create(anthropic_client:client(), create_params()) -> response().
create(Client, Params) ->
    create(Client, Params, #{}).

-doc "Upload the supplied relative filenames with beta flag handling and shared source ownership.".
-spec create(anthropic_client:client(), create_params(), options()) -> response().
create(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_skills_versions:create_resource(
                Client, maps:remove(betas, Params), Resolved, <<"BetaSkillVersion">>
            );
        {error, _} = Error ->
            Error
    end;
create(_, _, _) ->
    {error, {invalid_option, files}}.

-doc "List a skill version with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List results with an opaque cursor and optional beta flags.".
-spec list(anthropic_client:client(), list_params(), list_options()) -> list_result().
list(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_skills_versions:list_resource(
                Client, maps:remove(betas, Params), Resolved, <<"Beta.Skills.Versions.Page">>
            );
        {error, _} = Error ->
            Error
    end;
list(_, _, _) ->
    {error, {invalid_option, query}}.

-doc "Retrieve a skill version with default client options.".
-spec retrieve(anthropic_client:client(), member_params()) -> response().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Resolve identifiers as path segments and retrieve metadata.".
-spec retrieve(anthropic_client:client(), member_params(), options()) -> response().
retrieve(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_skills_versions:member(
                Client, maps:remove(betas, Params), Resolved, #{
                    method => get, response_descriptor => <<"BetaSkillVersion">>
                }
            );
        {error, _} = Error ->
            Error
    end;
retrieve(_, _, _) ->
    {error, {invalid_option, version}}.

-doc "Delete a skill version with default client options.".
-spec delete(anthropic_client:client(), member_params()) -> response().
delete(Client, Params) ->
    delete(Client, Params, #{}).

-doc "Resolve identifiers as path segments and delete the associated resource.".
-spec delete(anthropic_client:client(), member_params(), options()) -> response().
delete(Client, Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_skills_versions:member(
                Client, maps:remove(betas, Params), Resolved, #{
                    method => delete, response_descriptor => <<"BetaDeletedSkillVersion">>
                }
            );
        {error, _} = Error ->
            Error
    end;
delete(_, _, _) ->
    {error, {invalid_option, version}}.

-doc "Download a skill version with default client options.".
-spec download(anthropic_client:client(), member_params()) -> download_result().
download(Client, Params) ->
    download(Client, Params, #{}).

-doc "Download the original version archive bytes or select raw or caller-owned lazy mode.".
-spec download(anthropic_client:client(), member_params(), options()) -> download_result().
download(Client, #{skill_id := Id, version := Version} = Params, Options) when is_map(Params) ->
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Options) of
        {ok, Resolved} ->
            anthropic_client_files:download_resource(
                Client,
                <<"/v1/skills/{skill_id}/versions/{version}/content">>,
                #{skill_id => Id, version => Version},
                Resolved
            );
        {error, _} = Error ->
            Error
    end;
download(_, _, _) ->
    {error, {invalid_option, version}}.
