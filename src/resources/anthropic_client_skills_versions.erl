%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT

-module(anthropic_client_skills_versions).

-moduledoc "Create, list, retrieve and delete versions of a skill.".

-export([create/2, create/3, list/2, list/3, retrieve/2, retrieve/3, delete/2, delete/3]).
-export_type([create_params/0, list_params/0, member_params/0]).

-type create_params() :: #{
    skill_id := binary(), files := [anthropic_client_skills:skill_file(), ...]
}.
-type list_params() :: #{
    skill_id := binary(), limit => 1..1000 | null | omit, page => binary() | null | omit
}.
-type member_params() :: #{skill_id := binary(), version := binary()}.
-type options() :: anthropic_resource_request:batch_id_options().
-type list_options() :: anthropic_resource_request:batch_list_options().
-type result() :: anthropic_http:dispatch_result().

-define(VERSIONS_PATH, <<"/v1/skills/{skill_id}/versions">>).
-define(VERSION_PATH, <<"/v1/skills/{skill_id}/versions/{version}">>).

-doc "Create a skill version with the client defaults.".
-spec create(anthropic_client:client(), create_params()) -> result().
create(Client, Params) ->
    create(Client, Params, #{}).

-doc "Upload the files for a new version of the identified skill.".
-spec create(anthropic_client:client(), create_params(), options()) -> result().
create(Client, #{skill_id := Id, files := Files}, Options) ->
    case anthropic_path:path_template(?VERSIONS_PATH, #{skill_id => Id}) of
        {ok, Path} ->
            anthropic_client_skills:upload_skill(Client, Path, Files, #{}, Options);
        {error, _} = Error ->
            Error
    end;
create(_, _, _) ->
    {error, {invalid_option, files}}.

-doc "List versions of a skill with client defaults.".
-spec list(anthropic_client:client(), list_params()) -> result() | {ok, anthropic_page:page()}.
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List versions with the service's opaque continuation token.".
-spec list(anthropic_client:client(), list_params(), list_options()) ->
    result() | {ok, anthropic_page:page()}.
list(Client, #{skill_id := Id} = Params, Options) ->
    case anthropic_path:path_template(?VERSIONS_PATH, #{skill_id => Id}) of
        {ok, Path} ->
            list_at(Client, Path, maps:remove(skill_id, Params), Options);
        {error, _} = Error ->
            Error
    end;
list(_, _, _) ->
    {error, {invalid_option, skill_id}}.

-doc "Retrieve a skill version with client defaults.".
-spec retrieve(anthropic_client:client(), member_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve one version by skill ID and version identifier.".
-spec retrieve(anthropic_client:client(), member_params(), options()) -> result().
retrieve(Client, Params, Options) ->
    member(Client, Params, Options, get).

-doc "Delete one skill version with client defaults.".
-spec delete(anthropic_client:client(), member_params()) -> result().
delete(Client, Params) ->
    delete(Client, Params, #{}).

-doc "Delete one version and return the actual deletion response.".
-spec delete(anthropic_client:client(), member_params(), options()) -> result().
delete(Client, Params, Options) ->
    member(Client, Params, Options, delete).

-doc "Serialize the version list options independently of the skill path binding.".
-spec list_at(
    anthropic_client:client(),
    binary(),
    #{limit => 1..1000 | null | omit, page => binary() | null | omit},
    list_options()
) ->
    result() | {ok, anthropic_page:page()}.
list_at(Client, Path, QueryParams, Options) ->
    case anthropic_resource_request:query_fields(<<"Skills.VersionListParams">>, QueryParams) of
        {ok, Query} ->
            Target = #{method => get, path => Path, mode => parsed, query => Query},
            anthropic_resource_request:dispatch(Client, Target, none, Options, page_cursor);
        {error, _} = Error ->
            Error
    end.

-doc "Encode each path placeholder as its own URI segment.".
-spec member(anthropic_client:client(), member_params(), options(), get | delete) -> result().
member(Client, #{skill_id := Id, version := Version}, Options, Method) ->
    case anthropic_path:path_template(?VERSION_PATH, #{skill_id => Id, version => Version}) of
        {ok, Path} ->
            Target = #{method => Method, path => Path, mode => parsed},
            anthropic_resource_request:dispatch(Client, Target, none, Options, none);
        {error, _} = Error ->
            Error
    end;
member(_, _, _, _) ->
    {error, {invalid_option, version}}.
