%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_organization_claude_tag_bundles_targets).

-moduledoc "Manage the targets associated with a Claude Tag configuration bundle.".

-export([delete/2, delete/3, list/2, list/3, retrieve/2, retrieve/3]).
-export_type([id_params/0, list_params/0]).
-export([create/2, create/3]).
-export_type([create_params/0]).

-type target() ::
    #{type := binary(), slack_channel_id := binary()}
    | #{type := binary(), slack_workspace_id := binary()}.
-type create_params() :: #{bundle_id := binary(), target := target(), betas => [binary()] | omit}.

-type id_params() :: #{bundle_id := binary(), target_id := binary(), betas => [binary()] | omit}.
-type list_params() :: #{
    bundle_id := binary(),
    limit => -2147483648..2147483647 | omit,
    page => binary() | omit,
    betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "Attach a target to a configuration bundle with default request options.".
-spec create(anthropic_client:client(), create_params()) -> result().
create(Client, Params) ->
    create(Client, Params, #{}).

-doc "Send the target object as the root JSON value and allow per-request body overrides.".
-spec create(
    anthropic_client:client(), create_params(), anthropic_resource_request:batch_id_options()
) -> result().
create(Client, #{bundle_id := Id, target := Body} = Params, Options) when is_map(Body) ->
    Target = #{
        response_descriptor => <<"BetaClaudeTagBundleTarget">>,
        template => <<"/v1/organizations/claude_tag/bundles/{bundle_id}/targets">>,
        method => post,
        body_descriptor => <<"BetaClaudeTagBundleTargetCreateParam">>,
        required_beta => <<"experimental-claude-tag-2026-10-21">>
    },
    Input = #{bindings => #{bundle_id => Id}, body => Body, betas => maps:get(betas, Params, omit)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
create(_, _, _) ->
    {error, {invalid_option, target}}.

-doc "Remove a target from a configuration bundle with default client options.".
-spec delete(anthropic_client:client(), id_params()) -> result().
delete(Client, Params) ->
    delete(Client, Params, #{}).

-doc "Remove a target from a configuration bundle and return the requested response representation.".
-spec delete(anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()) ->
    result().
delete(Client, #{bundle_id := BundleId, target_id := TargetId} = Params, Options) when
    is_map(Params)
->
    Target = #{
        response_descriptor => <<"BetaClaudeTagDeletedBundleTarget">>,
        template => <<"/v1/organizations/claude_tag/bundles/{bundle_id}/targets/{target_id}">>,
        method => delete,
        required_beta => <<"experimental-claude-tag-2026-10-21">>
    },
    Input = #{
        bindings => #{bundle_id => BundleId, target_id => TargetId},
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
delete(_, _, _) ->
    {error, {invalid_option, target_id}}.

-doc "List the targets associated with a bundle with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List the targets associated with a bundle and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, #{bundle_id := BundleId} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"Beta.Organization.ClaudeTag.BundleTargets.Page">>,
        template => <<"/v1/organizations/claude_tag/bundles/{bundle_id}/targets">>,
        method => get,
        query_descriptor => <<"TargetListParams">>,
        required_beta => <<"experimental-claude-tag-2026-10-21">>,
        page => page_cursor
    },
    Input = #{
        bindings => #{bundle_id => BundleId},
        query_params => maps:with([limit, page], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list(_, _, _) ->
    {error, {invalid_option, bundle_id}}.

-doc "Retrieve one target of a configuration bundle with default client options.".
-spec retrieve(anthropic_client:client(), id_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve one target of a configuration bundle and return the requested response representation.".
-spec retrieve(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
retrieve(Client, #{bundle_id := BundleId, target_id := TargetId} = Params, Options) when
    is_map(Params)
->
    Target = #{
        response_descriptor => <<"BetaClaudeTagBundleTarget">>,
        template => <<"/v1/organizations/claude_tag/bundles/{bundle_id}/targets/{target_id}">>,
        method => get,
        required_beta => <<"experimental-claude-tag-2026-10-21">>
    },
    Input = #{
        bindings => #{bundle_id => BundleId, target_id => TargetId},
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
retrieve(_, _, _) ->
    {error, {invalid_option, target_id}}.
