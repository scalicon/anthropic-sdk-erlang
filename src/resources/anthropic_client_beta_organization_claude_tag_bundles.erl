%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_organization_claude_tag_bundles).

-moduledoc "Manage Claude Tag configuration bundles in an organization.".

-export([list/2, list/3, retrieve/2, retrieve/3, update/2, update/3]).
-export_type([list_params/0, id_params/0, update_params/0]).

-type id_params() :: #{bundle_id := binary(), betas => [binary()] | omit}.
-type list_params() :: #{
    limit => -2147483648..2147483647 | omit, page => binary() | omit, betas => [binary()] | omit
}.
-type update_params() :: #{
    bundle_id := binary(), instructions => binary() | null | omit, betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.

-doc "List configuration bundles with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List configuration bundles and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"Beta.Organization.ClaudeTag.Bundles.Page">>,
        template => <<"/v1/organizations/claude_tag/bundles">>,
        method => get,
        query_descriptor => <<"BundleListParams">>,
        required_beta => <<"experimental-claude-tag-2026-10-21">>,
        page => page_cursor
    },
    Input = #{
        query_params => maps:with([limit, page], Params), betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list(_, _, _) ->
    {error, {invalid_option, params}}.

-doc "Read a Claude Tag configuration bundle with default client options.".
-spec retrieve(anthropic_client:client(), id_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Read a Claude Tag configuration bundle and return the requested response representation.".
-spec retrieve(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
retrieve(Client, #{bundle_id := BundleId} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaClaudeTagBundle">>,
        template => <<"/v1/organizations/claude_tag/bundles/{bundle_id}">>,
        method => get,
        required_beta => <<"experimental-claude-tag-2026-10-21">>
    },
    Input = #{bindings => #{bundle_id => BundleId}, betas => maps:get(betas, Params, omit)},
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
retrieve(_, _, _) ->
    {error, {invalid_option, bundle_id}}.

-doc "Update a bundle's instructions with default client options.".
-spec update(anthropic_client:client(), update_params()) -> result().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Update a bundle's instructions and return the requested response representation.".
-spec update(
    anthropic_client:client(), update_params(), anthropic_resource_request:batch_id_options()
) -> result().
update(Client, #{bundle_id := BundleId} = Params, Options) when is_map(Params) ->
    Target = #{
        response_descriptor => <<"BetaClaudeTagBundle">>,
        template => <<"/v1/organizations/claude_tag/bundles/{bundle_id}">>,
        method => post,
        body_descriptor => <<"BundleUpdateParams">>,
        required_beta => <<"experimental-claude-tag-2026-10-21">>
    },
    Input = #{
        bindings => #{bundle_id => BundleId},
        body => maps:without([bundle_id, betas], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
update(_, _, _) ->
    {error, {invalid_option, bundle_id}}.
