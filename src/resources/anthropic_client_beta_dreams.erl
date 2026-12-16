%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_dreams).

-moduledoc "Start, inspect, cancel and archive beta Dreams jobs.".

-export([archive/2, archive/3, cancel/2, cancel/3, create/2, create/3]).
-export([list/2, list/3, retrieve/2, retrieve/3]).
-export_type([id_params/0, create_params/0, list_params/0]).

-type id_params() :: #{dream_id := binary(), betas => [binary()] | omit}.
-type dream_input() ::
    #{type := binary(), session_ids := [binary()]}
    | #{type := binary(), memory_store_id := binary()}.
-type dream_model() :: binary() | #{id := binary(), speed => binary() | null | omit}.
-type output_behavior() :: #{type := binary(), memory_store_id => binary()}.
-type create_params() :: #{
    inputs := [dream_input()],
    model := dream_model(),
    instructions => binary() | null | omit,
    output_behavior => output_behavior() | omit,
    betas => [binary()] | omit
}.
-type list_params() :: #{
    created_at_gt => binary() | omit,
    created_at_lt => binary() | omit,
    include_archived => boolean() | omit,
    limit => -2147483648..2147483647 | omit,
    page => binary() | omit,
    statuses => [binary()] | omit,
    betas => [binary()] | omit
}.
-type options() :: anthropic_resource_request:batch_id_options().
-type list_options() :: anthropic_resource_request:batch_list_options().
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.
-type member_target() :: #{method := get | post, template := binary()}.

-doc "Archive a Dream using default request options.".
-spec archive(anthropic_client:client(), id_params()) -> result().
archive(Client, Params) ->
    archive(Client, Params, #{}).

-doc "Archive a Dream by ID and return the selected response mode.".
-spec archive(anthropic_client:client(), id_params(), options()) -> result().
archive(Client, Params, Options) ->
    Target = #{method => post, template => <<"/v1/dreams/{dream_id}/archive">>},
    member(Client, Target, Params, Options).

-doc "Cancel a Dream using default request options.".
-spec cancel(anthropic_client:client(), id_params()) -> result().
cancel(Client, Params) ->
    cancel(Client, Params, #{}).

-doc "Request cancellation of a Dream and return the API response.".
-spec cancel(anthropic_client:client(), id_params(), options()) -> result().
cancel(Client, Params, Options) ->
    Target = #{method => post, template => <<"/v1/dreams/{dream_id}/cancel">>},
    member(Client, Target, Params, Options).

-doc "Create a Dream using default request options.".
-spec create(anthropic_client:client(), create_params()) -> result().
create(Client, Params) ->
    create(Client, Params, #{}).

-doc "Start a Dream based on session IDs or a memory store with optional instructions.".
-spec create(anthropic_client:client(), create_params(), options()) -> result().
create(Client, #{inputs := _, model := _} = Params, Options) ->
    Target = #{
        method => post,
        path => <<"/v1/dreams">>,
        mode => parsed,
        descriptor => <<"DreamCreateParams">>,
        response_descriptor => <<"BetaDream">>
    },
    case
        anthropic_resource_request:with_betas(
            maps:get(betas, Params, omit), <<"dreaming-2026-04-21">>, Options
        )
    of
        {ok, Resolved} ->
            anthropic_resource_request:dispatch(
                Client, Target, maps:remove(betas, Params), Resolved, none
            );
        {error, _} = Error ->
            Error
    end;
create(_, _, _) ->
    {error, {invalid_option, dream_params}}.

-doc "List Dreams using default request options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List Dreams with ISO date bounds, statuses and an opaque continuation cursor.".
-spec list(anthropic_client:client(), list_params(), list_options()) -> list_result().
list(Client, Params, Options) when is_map(Params) ->
    Target = #{
        path => <<"/v1/dreams">>,
        query_descriptor => <<"DreamListParams">>,
        page => page_cursor,
        response_descriptor => <<"Beta.Dreams.Page">>
    },
    case
        anthropic_resource_request:with_betas(
            maps:get(betas, Params, omit), <<"dreaming-2026-04-21">>, Options
        )
    of
        {ok, Resolved} ->
            anthropic_resource_request:list_endpoint(
                Client, Target, maps:remove(betas, Params), Resolved
            );
        {error, _} = Error ->
            Error
    end;
list(_, _, _) ->
    {error, {invalid_option, query}}.

-doc "Read a Dream using default request options.".
-spec retrieve(anthropic_client:client(), id_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve current state of the identified Dream.".
-spec retrieve(anthropic_client:client(), id_params(), options()) -> result().
retrieve(Client, Params, Options) ->
    Target = #{method => get, template => <<"/v1/dreams/{dream_id}">>},
    member(Client, Target, Params, Options).

-doc "Resolve the path segment and optional beta header for a member operation.".
-spec member(anthropic_client:client(), member_target(), id_params(), options()) -> result().
member(Client, Target, #{dream_id := Id} = Params, Options) ->
    case
        anthropic_resource_request:with_betas(
            maps:get(betas, Params, omit), <<"dreaming-2026-04-21">>, Options
        )
    of
        {ok, Resolved} ->
            anthropic_resource_request:member(
                Client,
                Target#{response_descriptor => <<"BetaDream">>},
                #{dream_id => Id},
                none,
                Resolved
            );
        {error, _} = Error ->
            Error
    end;
member(_, _, _, _) ->
    {error, {invalid_option, dream_id}}.
