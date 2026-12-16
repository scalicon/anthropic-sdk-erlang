%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_messages).

-moduledoc """
Create, count, parse and stream beta Messages using the shared transport and
preprocessing. Beta flags are sent as request headers. Text projections use
the selected descriptor while the original Message is kept in the result.
""".

-export([create/2, create/3, count_tokens/2, count_tokens/3, parse/2, parse/3, stream/2, stream/3]).
-export([wire_params/1]).
-export([thread/2, thread/3, tool_runner/2, tool_runner/3]).
-export_type([
    create_params/0,
    count_params/0,
    beta_parse_options/0,
    beta_count_options/0,
    mcp_server/0,
    compaction/0
]).

-type json_object() :: #{binary() | atom() => json:encode_value() | omit}.
-type compaction() :: #{type := binary(), instructions => binary() | null | omit}.
-type mcp_tool_configuration() :: #{
    allowed_tools => [binary()] | null | omit,
    enabled => boolean() | null | omit
}.
-type mcp_server() :: #{
    type := url | binary(),
    name := binary(),
    url := binary(),
    authorization_token => binary() | null | omit,
    tool_configuration => mcp_tool_configuration() | null | omit
}.
-type output_config() :: #{effort => binary() | null | omit, format => json_object() | null | omit}.
-type count_params() :: #{
    messages := [anthropic_client_messages:message_param()],
    model := binary(),
    billing_policy => json_object() | null | omit,
    cache_control => json_object() | null | omit,
    compaction => compaction() | null | omit,
    context_management => json_object() | null | omit,
    mcp_servers => [mcp_server()] | omit,
    output_config => output_config() | omit,
    speed => binary() | null | omit,
    system => binary() | [json_object()] | omit,
    thinking => json_object() | omit,
    tool_choice => json_object() | omit,
    tools => [json_object()] | omit,
    betas => [binary()] | omit
}.
-type create_params() :: #{
    max_tokens := non_neg_integer(),
    container => json_object() | binary() | null | omit,
    diagnostics => json_object() | null | omit,
    fallback_credit_token => json_object() | null | omit,
    fallbacks => json_object() | null | omit,
    inference_geo => binary() | null | omit,
    metadata => json_object() | omit,
    service_tier => binary() | omit,
    stop_sequences => [binary()] | omit,
    stream => boolean() | omit,
    thread => json_object() | null | omit,
    messages := [anthropic_client_messages:message_param()],
    model := binary(),
    billing_policy => json_object() | null | omit,
    cache_control => json_object() | null | omit,
    compaction => compaction() | null | omit,
    context_management => json_object() | null | omit,
    mcp_servers => [mcp_server()] | omit,
    output_config => output_config() | omit,
    speed => binary() | null | omit,
    system => binary() | [json_object()] | omit,
    thinking => json_object() | omit,
    tool_choice => json_object() | omit,
    tools => [json_object()] | omit,
    betas => [binary()] | omit
}.
-type beta_parse_options() :: #{
    headers => [anthropic_client:header()],
    query => anthropic_http:query(),
    extra_json => #{binary() => json:encode_value() | omit},
    timeout => anthropic_http:timeouts(),
    max_retries => 0..4294967295,
    validation => tolerant | strict,
    workspace_id => binary() | omit,
    user_profile_id => binary() | omit,
    inline_source_limits => anthropic_inline_source:limits(),
    mode => parsed | with_metadata | raw,
    limits => anthropic_body:limits(),
    output_format => anthropic_structured_output:format()
}.
-type beta_count_options() :: anthropic_resource_request:messages_create_options().
-type result() :: anthropic_client_messages:result().
-type effect() :: create | count_tokens | parse | stream.

-doc "Create an immutable beta Messages thread with default recovery behavior.".
-spec thread(
    anthropic_client:client(),
    create_params()
    | anthropic_message_thread:empty_params()
    | anthropic_message_thread:candidate_params()
) ->
    {ok, anthropic_message_thread:thread()} | {error, invalid_thread_options}.
thread(Client, Params) ->
    thread(Client, Params, #{}).

-doc "Create a beta thread, accepting optional history and deferring network I/O until the first turn.".
-spec thread(
    anthropic_client:client(),
    create_params()
    | anthropic_message_thread:empty_params()
    | anthropic_message_thread:candidate_params(),
    anthropic_message_thread:thread_options()
) ->
    {ok, anthropic_message_thread:thread()} | {error, invalid_thread_options}.
thread(Client, Params, Options) ->
    anthropic_message_thread:new(Client, Params, Options).

-doc "Create an owned beta tool runner with buffered turns and default request options.".
-spec tool_runner(anthropic_client:client(), anthropic_tool_runner:runner_params()) ->
    {ok, anthropic_tool_runner:runner()} | {error, anthropic_tool_runner:runner_error()}.
tool_runner(Client, Params) ->
    tool_runner(Client, Params, #{}).

-doc "Validate runnable definitions before creating a local runner. The first request starts at next/1.".
-spec tool_runner(
    anthropic_client:client(),
    anthropic_tool_runner:runner_params(),
    anthropic_tool_runner:runner_options()
) ->
    {ok, anthropic_tool_runner:runner()} | {error, anthropic_tool_runner:runner_error()}.
tool_runner(Client, Params, Options) ->
    anthropic_tool_runner:new(Client, Params, Options).

-doc "Create a beta Message using default request options.".
-spec create(anthropic_client:client(), create_params()) -> result().
create(Client, Params) ->
    create(Client, Params, #{}).

-doc "Send explicit stream selection as provided and return the selected response mode.".
-spec create(
    anthropic_client:client(), create_params(), anthropic_resource_request:messages_create_options()
) -> result().
create(Client, #{model := _, messages := _, max_tokens := _} = Params, Options) ->
    invoke(Client, create, Params, Options);
create(_, _, _) ->
    {error, {invalid_option, message_params}}.

-doc "Count tokens for a beta Message using default request options.".
-spec count_tokens(anthropic_client:client(), count_params()) -> result().
count_tokens(Client, Params) ->
    count_tokens(Client, Params, #{}).

-doc "Validate the beta count payload in strict mode and return the decoded count or selected HTTP representation.".
-spec count_tokens(anthropic_client:client(), count_params(), beta_count_options()) -> result().
count_tokens(Client, #{model := _, messages := _} = Params, Options) ->
    invoke(Client, count_tokens, Params, Options);
count_tokens(_, _, _) ->
    {error, {invalid_option, count_params}}.

-doc "Parse a beta Message using default request options.".
-spec parse(anthropic_client:client(), create_params()) -> result().
parse(Client, Params) ->
    parse(Client, Params, #{}).

-doc "Validate text blocks with the selected descriptor and retain the original Message.".
-spec parse(anthropic_client:client(), create_params(), beta_parse_options()) -> result().
parse(Client, #{model := _, messages := _, max_tokens := _} = Params, Options) ->
    invoke(Client, parse, maps:remove(stream, Params), Options);
parse(_, _, _) ->
    {error, {invalid_option, message_params}}.

-doc "Stream a beta Message using default request options.".
-spec stream(anthropic_client:client(), create_params()) -> result().
stream(Client, Params) ->
    stream(Client, Params, #{}).

-doc "Open an owned stream with beta helper headers and a separate local projection.".
-spec stream(
    anthropic_client:client(), create_params(), anthropic_resource_request:messages_stream_options()
) -> result().
stream(Client, #{model := _, messages := _, max_tokens := _} = Params, Options) ->
    invoke(Client, stream, Params#{stream => true}, Options);
stream(_, _, _) ->
    {error, {invalid_option, message_params}}.

-doc "Validate named format conflicts before merging beta headers and request extras.".
-spec invoke(
    anthropic_client:client(),
    effect(),
    create_params() | count_params(),
    anthropic_resource_request:options()
) -> result().
invoke(Client, Effect, Params, Options) ->
    Required =
        case Effect of
            count_tokens -> <<"token-counting-2024-11-01">>;
            _ -> undefined
        end,
    case anthropic_resource_request:with_betas(maps:get(betas, Params, omit), Required, Options) of
        {ok, Resolved} ->
            Format = maps:get(output_format, Resolved, omit),
            Named = maps:get(output_config, Params, omit),
            case
                (Effect =:= parse orelse Effect =:= stream) andalso output_conflict(Format, Named)
            of
                true ->
                    {error, {invalid_option, output_format_conflict}};
                false ->
                    anthropic_client_messages:invoke_beta(
                        Client, Effect, wire_params(maps:remove(betas, Params)), Resolved
                    )
            end;
        {error, _} = Error ->
            Error
    end.

-doc false.
-spec wire_params(create_params() | count_params()) -> create_params() | count_params().
wire_params(#{mcp_servers := Servers} = Params) when is_list(Servers) ->
    Params#{mcp_servers := [wire_server(Server) || Server <- Servers]};
wire_params(Params) ->
    Params.

-doc "Keep supplied binary MCP discriminators and encode the native url tag.".
-spec wire_server(mcp_server()) -> mcp_server().
wire_server(#{type := url} = Server) ->
    Server#{type := <<"url">>};
wire_server(Server) ->
    Server.

-doc "Detect conflicting named format fields before the final extra_json overlay.".
-spec output_conflict(anthropic_structured_output:format(), output_config() | omit) -> boolean().
output_conflict(Format, #{format := Named}) ->
    Format =/= omit andalso Format =/= null andalso Named =/= omit andalso Named =/= null;
output_conflict(Format, #{<<"format">> := Named}) ->
    output_conflict(Format, #{format => Named});
output_conflict(_, _) ->
    false.
