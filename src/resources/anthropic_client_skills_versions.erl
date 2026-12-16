%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_skills_versions).

-moduledoc "Create, list, retrieve and delete versions of a skill.".

-export([create/2, create/3, list/2, list/3, retrieve/2, retrieve/3, delete/2, delete/3]).
-export([create_resource/4, list_resource/4, member/4]).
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
create(Client, Params, Options) ->
    create_resource(Client, Params, Options, <<"SkillVersion">>).

-doc "Upload the selected files with the response model specified by the calling namespace.".
-spec create_resource(
    anthropic_client:client(), create_params(), options(), anthropic_schema:descriptor_id()
) ->
    result().
create_resource(Client, #{skill_id := Id, files := Files}, Options, Descriptor) ->
    case anthropic_path:path_template(?VERSIONS_PATH, #{skill_id => Id}) of
        {ok, Path} ->
            anthropic_client_skills:upload_skill(
                Client, #{path => Path, response_descriptor => Descriptor}, Files, #{}, Options
            );
        {error, _} = Error ->
            Error
    end;
create_resource(_, _, _, _) ->
    {error, {invalid_option, files}}.

-doc "List versions of a skill with client defaults.".
-spec list(anthropic_client:client(), list_params()) -> result() | {ok, anthropic_page:page()}.
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List versions with the service's opaque continuation token.".
-spec list(anthropic_client:client(), list_params(), list_options()) ->
    result() | {ok, anthropic_page:page()}.
list(Client, Params, Options) ->
    list_resource(Client, Params, Options, <<"Skills.Versions.Page">>).

-doc "Fetch a cursor page retaining the selected namespace response model.".
-spec list_resource(
    anthropic_client:client(), list_params(), list_options(), anthropic_schema:descriptor_id()
) ->
    result() | {ok, anthropic_page:page()}.
list_resource(Client, #{skill_id := Id} = Params, Options, Descriptor) ->
    case anthropic_path:path_template(?VERSIONS_PATH, #{skill_id => Id}) of
        {ok, Path} ->
            list_at(
                Client,
                #{path => Path, response_descriptor => Descriptor},
                maps:remove(skill_id, Params),
                Options
            );
        {error, _} = Error ->
            Error
    end;
list_resource(_, _, _, _) ->
    {error, {invalid_option, skill_id}}.

-doc "Retrieve a skill version with client defaults.".
-spec retrieve(anthropic_client:client(), member_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve one version by skill ID and version identifier.".
-spec retrieve(anthropic_client:client(), member_params(), options()) -> result().
retrieve(Client, Params, Options) ->
    member(Client, Params, Options, #{method => get, response_descriptor => <<"SkillVersion">>}).

-doc "Delete one skill version with client defaults.".
-spec delete(anthropic_client:client(), member_params()) -> result().
delete(Client, Params) ->
    delete(Client, Params, #{}).

-doc "Delete one version and return the actual deletion response.".
-spec delete(anthropic_client:client(), member_params(), options()) -> result().
delete(Client, Params, Options) ->
    member(Client, Params, Options, #{
        method => delete, response_descriptor => <<"DeletedSkillVersion">>
    }).

-doc "Serialize the version list options independently of the skill path binding.".
-spec list_at(
    anthropic_client:client(),
    #{path := binary(), response_descriptor := anthropic_schema:descriptor_id()},
    #{limit => 1..1000 | null | omit, page => binary() | null | omit},
    list_options()
) ->
    result() | {ok, anthropic_page:page()}.
list_at(Client, Binding, QueryParams, Options) ->
    case anthropic_resource_request:query_fields(<<"Skills.VersionListParams">>, QueryParams) of
        {ok, Query} ->
            Target = Binding#{method => get, mode => parsed, query => Query},
            anthropic_resource_request:dispatch(Client, Target, none, Options, page_cursor);
        {error, _} = Error ->
            Error
    end.

-doc "Encode each path placeholder as its own URI segment.".
-spec member(
    anthropic_client:client(),
    member_params(),
    options(),
    #{method := get | delete, response_descriptor := anthropic_schema:descriptor_id()}
) -> result().
member(Client, #{skill_id := Id, version := Version}, Options, Binding) ->
    case anthropic_path:path_template(?VERSION_PATH, #{skill_id => Id, version => Version}) of
        {ok, Path} ->
            Target = Binding#{path => Path, mode => parsed},
            anthropic_resource_request:dispatch(Client, Target, none, Options, none);
        {error, _} = Error ->
            Error
    end;
member(_, _, _, _) ->
    {error, {invalid_option, version}}.
