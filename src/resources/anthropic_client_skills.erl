%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_skills).

-moduledoc "Create, list, retrieve and delete workspace Skills.".

-export([create/2, create/3, list/2, list/3, retrieve/2, retrieve/3, delete/2, delete/3]).
-export([create_resource/4, list_resource/4, member/4]).
-export([upload_skill/5]).
-export_type([skill_file/0, create_params/0, list_params/0, id_params/0]).

-type skill_file() :: #{
    path := binary(), source := anthropic_multipart:source(), content_type => binary()
}.
-type create_params() :: #{files := [skill_file(), ...], display_name => binary() | null | omit}.
-type list_params() :: #{
    limit => 1..1000 | omit, page => binary() | null | omit, source => binary() | null | omit
}.
-type id_params() :: #{skill_id := binary()}.
-type options() :: anthropic_resource_request:batch_id_options().
-type list_options() :: anthropic_resource_request:batch_list_options().
-type result() :: anthropic_http:dispatch_result().

-doc "Create a skill from explicitly named files with default client options.".
-spec create(anthropic_client:client(), create_params()) -> result().
create(Client, Params) ->
    create(Client, Params, #{}).

-doc "Create a skill, preserving relative multipart filenames without using them as local paths.".
-spec create(anthropic_client:client(), create_params(), options()) -> result().
create(Client, Params, Options) ->
    create_resource(Client, Params, Options, <<"Skill">>).

-doc "Upload the selected files with the response model specified by the calling namespace.".
-spec create_resource(
    anthropic_client:client(), create_params(), options(), anthropic_schema:descriptor_id()
) ->
    result().
create_resource(Client, #{files := Files} = Params, Options, Descriptor) ->
    Fields = #{<<"display_name">> => maps:get(display_name, Params, omit)},
    upload_skill(
        Client,
        #{path => <<"/v1/skills">>, response_descriptor => Descriptor},
        Files,
        Fields,
        Options
    );
create_resource(_, _, _, _) ->
    {error, {invalid_option, files}}.

-doc "List skills using the client's default request options.".
-spec list(anthropic_client:client(), list_params()) -> result() | {ok, anthropic_page:page()}.
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List workspace or public skills using opaque pagination and optional source filtering.".
-spec list(anthropic_client:client(), list_params(), list_options()) ->
    result() | {ok, anthropic_page:page()}.
list(Client, Params, Options) ->
    list_resource(Client, Params, Options, <<"Skills.Page">>).

-doc "Fetch a cursor page retaining the selected namespace response model.".
-spec list_resource(
    anthropic_client:client(), list_params(), list_options(), anthropic_schema:descriptor_id()
) ->
    result() | {ok, anthropic_page:page()}.
list_resource(Client, Params, Options, Descriptor) ->
    case anthropic_resource_request:query_fields(<<"SkillListParams">>, Params) of
        {ok, Query} ->
            Target = #{
                method => get,
                path => <<"/v1/skills">>,
                mode => parsed,
                query => Query,
                response_descriptor => Descriptor
            },
            anthropic_resource_request:dispatch(Client, Target, none, Options, page_cursor);
        {error, _} = Error ->
            Error
    end.

-doc "Retrieve a skill by identifier using default client options.".
-spec retrieve(anthropic_client:client(), id_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve skill metadata with the selected response representation.".
-spec retrieve(anthropic_client:client(), id_params(), options()) -> result().
retrieve(Client, Params, Options) ->
    member(Client, Params, Options, #{method => get, response_descriptor => <<"Skill">>}).

-doc "Delete a skill with default client options.".
-spec delete(anthropic_client:client(), id_params()) -> result().
delete(Client, Params) ->
    delete(Client, Params, #{}).

-doc "Delete a skill by identifier with explicit request options.".
-spec delete(anthropic_client:client(), id_params(), options()) -> result().
delete(Client, Params, Options) ->
    member(Client, Params, Options, #{method => delete, response_descriptor => <<"DeletedSkill">>}).

-doc "Send skill or version files as repeated files[] parts after the scalar form fields.".
-spec upload_skill(
    anthropic_client:client(),
    #{path := binary(), response_descriptor := anthropic_schema:descriptor_id()},
    [skill_file(), ...],
    #{binary() => json:decode_value() | omit},
    options()
) -> result().
upload_skill(Client, Binding, [_ | _] = Files, Fields, Options) when
    is_list(Files), is_map(Options)
->
    Extra = maps:get(extra_json, Options, #{}),
    case {lists:all(fun valid_file/1, Files), is_map(Extra)} of
        {true, true} ->
            Parts = [
                File#{name => <<"files[]">>, filename => #{relative => Relative}}
             || #{path := Relative} = Entry <- Files, File <- [maps:remove(path, Entry)]
            ],
            Form = anthropic_resource_request:form_parts(maps:merge(Fields, Extra)),
            Target = Binding#{method => post, mode => parsed},
            anthropic_resource_request:dispatch(
                Client, Target, #{multipart => Form ++ Parts}, Options, none
            );
        {false, _} ->
            {error, {invalid_option, files}};
        {_, false} ->
            {error, {invalid_option, extra_json}}
    end;
upload_skill(_, _, _, _, _) ->
    {error, {invalid_option, files}}.

-doc "Validate the declared source and server-side relative filename shape.".
-spec valid_file(term()) -> boolean().
valid_file(#{path := Path, source := Source} = File) ->
    is_binary(Path) andalso is_map(Source) andalso
        maps:keys(File) -- [path, source, content_type] =:= [];
valid_file(_) ->
    false.

-doc "Resolve the skill ID as a single path segment before dispatch.".
-spec member(
    anthropic_client:client(),
    id_params(),
    options(),
    #{method := get | delete, response_descriptor := anthropic_schema:descriptor_id()}
) -> result().
member(Client, #{skill_id := Id}, Options, Binding) ->
    case anthropic_path:path_template(<<"/v1/skills/{skill_id}">>, #{skill_id => Id}) of
        {ok, Path} ->
            Target = Binding#{path => Path, mode => parsed},
            anthropic_resource_request:dispatch(Client, Target, none, Options, none);
        {error, _} = Error ->
            Error
    end;
member(_, _, _, _) ->
    {error, {invalid_option, skill_id}}.
