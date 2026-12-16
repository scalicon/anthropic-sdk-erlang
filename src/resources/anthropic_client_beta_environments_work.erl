%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client_beta_environments_work).

-moduledoc "Inspect and manage the work queue of a self-hosted environment.".

-export([
    ack/2, ack/3,
    heartbeat/2, heartbeat/3,
    list/2, list/3,
    retrieve/2, retrieve/3,
    stats/2, stats/3,
    stop/2, stop/3,
    update/2, update/3
]).
-export([poll/2, poll/3, poller/2, poller/3]).
-export([worker/2, worker/3]).
-export_type([
    id_params/0,
    heartbeat_params/0,
    list_params/0,
    stats_params/0,
    stop_params/0,
    update_params/0,
    poll_params/0
]).

-type poll_params() :: #{
    environment_id := binary(),
    block_ms => pos_integer() | null | omit,
    reclaim_older_than_ms => pos_integer() | null | omit,
    anthropic_worker_id => binary() | omit,
    betas => [binary()] | omit
}.
-type poll_result() ::
    result() | {ok, null | #{value := null, metadata := anthropic_http:metadata()}}.

-type int32() :: -2147483648..2147483647.
-type id_params() :: #{environment_id := binary(), work_id := binary(), betas => [binary()] | omit}.
-type stats_params() :: #{environment_id := binary(), betas => [binary()] | omit}.
-type heartbeat_params() :: #{
    environment_id := binary(),
    work_id := binary(),
    desired_ttl_seconds => int32() | null | omit,
    expected_last_heartbeat => binary() | null | omit,
    betas => [binary()] | omit
}.
-type stop_params() :: #{
    environment_id := binary(),
    work_id := binary(),
    force => boolean() | omit,
    betas => [binary()] | omit
}.
-type update_params() :: #{
    environment_id := binary(),
    work_id := binary(),
    metadata := #{binary() => binary() | null},
    betas => [binary()] | omit
}.
-type list_params() :: #{
    environment_id := binary(),
    limit => int32() | omit,
    page => binary() | null | omit,
    betas => [binary()] | omit
}.
-type result() :: anthropic_http:dispatch_result().
-type list_result() :: result() | {ok, anthropic_page:page()}.
-type worker_params() :: #{
    environment_id => binary(),
    environment_key => binary(),
    worker_id => binary(),
    tools => [anthropic_tool:candidate()] | anthropic_environment_worker:tool_factory(),
    workdir => binary(),
    max_file_bytes => 1..4294967295,
    memory_sync_interval => 5000..4294967295 | null,
    memory_sync_deletions => enabled | log_only | disabled
}.

-doc "Construct a worker with explicit tools or a workdir alongside its environment settings.".
-spec worker(anthropic_client:client(), worker_params()) ->
    {ok, anthropic_environment_worker:worker()} | {error, invalid_worker | closed}.
worker(Client, Params) when is_map(Params) ->
    Keys = [tools, workdir, max_file_bytes, memory_sync_interval, memory_sync_deletions],
    worker(Client, maps:without(Keys, Params), maps:with(Keys, Params));
worker(_, _) ->
    {error, invalid_worker}.

-doc "Construct a work processor. Filesystem access is deferred until an active session uses an explicit workdir.".
-spec worker(
    anthropic_client:client(),
    anthropic_environment_worker:params(),
    anthropic_environment_worker:options()
) ->
    {ok, anthropic_environment_worker:worker()} | {error, invalid_worker | closed}.
worker(Client, Params, Options) ->
    anthropic_environment_worker:new(Client, Params, Options).

-doc "Construct a borrowed work poller with default claim and cleanup options.".
-spec poller(anthropic_client:client(), anthropic_environment_poller:environment_params()) ->
    {ok, anthropic_environment_poller:poller()}
    | {error, anthropic_environment_poller:error_reason()}.
poller(Client, Params) ->
    poller(Client, Params, #{}).

-doc "Scope polling to an environment key. Requests begin only when the cursor is advanced.".
-spec poller(
    anthropic_client:client(),
    anthropic_environment_poller:environment_params(),
    anthropic_environment_poller:options()
) ->
    {ok, anthropic_environment_poller:poller()}
    | {error, anthropic_environment_poller:error_reason()}.
poller(Client, Params, Options) ->
    anthropic_environment_poller:new(Client, Params, Options).

-doc "Poll the environment queue using default request options.".
-spec poll(anthropic_client:client(), poll_params()) -> poll_result().
poll(Client, Params) ->
    poll(Client, Params, #{}).

-doc """
Poll once for work. A JSON null is returned as {ok, null} in parsed mode.
Optional wait values use milliseconds. An explicit worker header takes
precedence over the named worker identifier.
""".
-spec poll(anthropic_client:client(), poll_params(), anthropic_resource_request:batch_id_options()) ->
    poll_result().
poll(Client, #{environment_id := Id} = Params, Options) ->
    Endpoint = #{
        template => <<"/v1/environments/{environment_id}/work/poll">>,
        bindings => #{environment_id => Id},
        required_beta => <<"managed-agents-2026-04-01">>,
        betas => maps:get(betas, Params, omit)
    },
    Invoke = fun(View, Path, Resolved) -> poll_at(View, Path, Params, Resolved) end,
    anthropic_resource_request:with_endpoint(Client, Endpoint, Options, Invoke);
poll(_, _, _) ->
    {error, {invalid_option, environment_id}}.

-doc "Assemble the worker header and location-specific query parameters.".
-spec poll_at(
    anthropic_client:client(),
    binary(),
    poll_params(),
    anthropic_resource_request:batch_id_options()
) ->
    poll_result().
poll_at(Client, Path, Params, Options) ->
    Fields = maps:with([block_ms, reclaim_older_than_ms], Params),
    Worker = maps:get(anthropic_worker_id, Params, omit),
    case anthropic_resource_request:query_fields(<<"WorkPollParams">>, Fields) of
        {ok, Query} when is_binary(Worker); Worker =:= omit ->
            Headers =
                case Worker of
                    omit -> [];
                    _ -> [#{name => <<"anthropic-worker-id">>, value => Worker}]
                end,
            Target = #{
                method => get,
                path => Path,
                mode => parsed,
                query => Query,
                headers => Headers,
                response_descriptor => <<"BetaSelfHostedWork">>
            },
            poll_dispatch(Client, Target, Options, maps:get(mode, Options, parsed));
        {ok, _} ->
            {error, {invalid_option, anthropic_worker_id}};
        {error, _} = Error ->
            Error
    end.

-doc "Decode nullable work only in parsed modes and preserve the actual raw and lazy entities.".
-spec poll_dispatch(
    anthropic_client:client(),
    anthropic_resource_request:target(),
    anthropic_resource_request:batch_id_options(),
    anthropic_resource_request:mode()
) -> poll_result().
poll_dispatch(Client, Target, Options, Mode) when Mode =:= parsed; Mode =:= with_metadata ->
    case anthropic_resource_request:dispatch(Client, Target, none, Options#{mode => raw}, none) of
        {ok, Response} ->
            case anthropic_response:parse(Response, json) of
                {ok, null, _} ->
                    poll_projection(null, Response, Mode);
                {ok, Value, _} when is_map(Value) ->
                    case
                        anthropic_response:validate_model(
                            Response, maps:get(response_descriptor, Target), Value
                        )
                    of
                        ok -> poll_projection(Value, Response, Mode);
                        {error, _} = Error -> Error
                    end;
                _ ->
                    {error, {invalid_response, anthropic_response:body(Response)}}
            end;
        {error, _} = Error ->
            Error
    end;
poll_dispatch(Client, Target, Options, _) ->
    anthropic_resource_request:dispatch(Client, Target, none, Options, none).

-doc "Preserve the parsed poll value and attach observed metadata only when requested.".
-spec poll_projection(null | map(), anthropic_response:response(), parsed | with_metadata) ->
    poll_result().
poll_projection(Value, _, parsed) ->
    {ok, Value};
poll_projection(Value, Response, with_metadata) ->
    {ok, #{value => Value, metadata => anthropic_response:metadata(Response)}}.

-doc "Acknowledge an assigned work item with default client options.".
-spec ack(anthropic_client:client(), id_params()) -> result().
ack(Client, Params) ->
    ack(Client, Params, #{}).

-doc "Acknowledge an assigned work item and return the requested response representation.".
-spec ack(anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()) ->
    result().
ack(Client, #{environment_id := EnvironmentId, work_id := WorkId} = Params, Options) when
    is_map(Params)
->
    Target = #{
        template => <<"/v1/environments/{environment_id}/work/{work_id}/ack">>,
        method => post,
        response_descriptor => <<"BetaSelfHostedWork">>,
        required_beta => <<"managed-agents-2026-04-01">>
    },
    Input = #{
        bindings => #{environment_id => EnvironmentId, work_id => WorkId},
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
ack(_, _, _) ->
    {error, {invalid_option, work_id}}.

-doc "Record a heartbeat and optionally supply the expected previous heartbeat with default client options.".
-spec heartbeat(anthropic_client:client(), heartbeat_params()) -> result().
heartbeat(Client, Params) ->
    heartbeat(Client, Params, #{}).

-doc "Record a heartbeat and optionally supply the expected previous heartbeat and return the requested response representation.".
-spec heartbeat(
    anthropic_client:client(), heartbeat_params(), anthropic_resource_request:batch_id_options()
) -> result().
heartbeat(Client, #{environment_id := EnvironmentId, work_id := WorkId} = Params, Options) when
    is_map(Params)
->
    Target = #{
        template => <<"/v1/environments/{environment_id}/work/{work_id}/heartbeat">>,
        method => post,
        response_descriptor => <<"BetaSelfHostedWorkHeartbeatResponse">>,
        required_beta => <<"managed-agents-2026-04-01">>,
        query_descriptor => <<"WorkHeartbeatParams">>
    },
    Input = #{
        bindings => #{environment_id => EnvironmentId, work_id => WorkId},
        query_params => maps:with([desired_ttl_seconds, expected_last_heartbeat], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
heartbeat(_, _, _) ->
    {error, {invalid_option, work_id}}.

-doc "List work items of an execution environment with default client options.".
-spec list(anthropic_client:client(), list_params()) -> list_result().
list(Client, Params) ->
    list(Client, Params, #{}).

-doc "List work items of an execution environment and return the requested response representation.".
-spec list(
    anthropic_client:client(), list_params(), anthropic_resource_request:batch_list_options()
) -> list_result().
list(Client, #{environment_id := EnvironmentId} = Params, Options) when is_map(Params) ->
    Target = #{
        template => <<"/v1/environments/{environment_id}/work">>,
        method => get,
        required_beta => <<"managed-agents-2026-04-01">>,
        query_descriptor => <<"WorkListParams">>,
        response_descriptor => <<"BetaSelfHostedWorkListResponse">>,
        page => page_cursor
    },
    Input = #{
        bindings => #{environment_id => EnvironmentId},
        query_params => maps:with([limit, page], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
list(_, _, _) ->
    {error, {invalid_option, environment_id}}.

-doc "Retrieve the current state of one work item with default client options.".
-spec retrieve(anthropic_client:client(), id_params()) -> result().
retrieve(Client, Params) ->
    retrieve(Client, Params, #{}).

-doc "Retrieve the current state of one work item and return the requested response representation.".
-spec retrieve(
    anthropic_client:client(), id_params(), anthropic_resource_request:batch_id_options()
) -> result().
retrieve(Client, #{environment_id := EnvironmentId, work_id := WorkId} = Params, Options) when
    is_map(Params)
->
    Target = #{
        template => <<"/v1/environments/{environment_id}/work/{work_id}">>,
        method => get,
        response_descriptor => <<"BetaSelfHostedWork">>,
        required_beta => <<"managed-agents-2026-04-01">>
    },
    Input = #{
        bindings => #{environment_id => EnvironmentId, work_id => WorkId},
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
retrieve(_, _, _) ->
    {error, {invalid_option, work_id}}.

-doc "Read the self-hosted work queue statistics with default client options.".
-spec stats(anthropic_client:client(), stats_params()) -> result().
stats(Client, Params) ->
    stats(Client, Params, #{}).

-doc "Read the self-hosted work queue statistics and return the requested response representation.".
-spec stats(
    anthropic_client:client(), stats_params(), anthropic_resource_request:batch_id_options()
) -> result().
stats(Client, #{environment_id := EnvironmentId} = Params, Options) when is_map(Params) ->
    Target = #{
        template => <<"/v1/environments/{environment_id}/work/stats">>,
        method => get,
        response_descriptor => <<"BetaSelfHostedWorkQueueStats">>,
        required_beta => <<"managed-agents-2026-04-01">>
    },
    Input = #{
        bindings => #{environment_id => EnvironmentId}, betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
stats(_, _, _) ->
    {error, {invalid_option, environment_id}}.

-doc "Request an ordinary or forced work stop with default client options.".
-spec stop(anthropic_client:client(), stop_params()) -> result().
stop(Client, Params) ->
    stop(Client, Params, #{}).

-doc "Request an ordinary or forced work stop and return the requested response representation.".
-spec stop(anthropic_client:client(), stop_params(), anthropic_resource_request:batch_id_options()) ->
    result().
stop(Client, #{environment_id := EnvironmentId, work_id := WorkId} = Params, Options) when
    is_map(Params)
->
    Target = #{
        template => <<"/v1/environments/{environment_id}/work/{work_id}/stop">>,
        method => post,
        required_beta => <<"managed-agents-2026-04-01">>,
        body_descriptor => <<"WorkStopParams">>,
        response_descriptor => <<"BetaSelfHostedWork">>
    },
    Input = #{
        bindings => #{environment_id => EnvironmentId, work_id => WorkId},
        body => maps:without([environment_id, work_id, betas], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
stop(_, _, _) ->
    {error, {invalid_option, work_id}}.

-doc "Replace the supplied work metadata entries with default client options.".
-spec update(anthropic_client:client(), update_params()) -> result().
update(Client, Params) ->
    update(Client, Params, #{}).

-doc "Replace the supplied work metadata entries and return the requested response representation.".
-spec update(
    anthropic_client:client(), update_params(), anthropic_resource_request:batch_id_options()
) -> result().
update(
    Client, #{environment_id := EnvironmentId, work_id := WorkId, metadata := _} = Params, Options
) when is_map(Params) ->
    Target = #{
        template => <<"/v1/environments/{environment_id}/work/{work_id}">>,
        method => post,
        required_beta => <<"managed-agents-2026-04-01">>,
        body_descriptor => <<"WorkUpdateParams">>,
        response_descriptor => <<"BetaSelfHostedWork">>
    },
    Input = #{
        bindings => #{environment_id => EnvironmentId, work_id => WorkId},
        body => maps:without([environment_id, work_id, betas], Params),
        betas => maps:get(betas, Params, omit)
    },
    anthropic_resource_request:request_endpoint(Client, Target, Input, Options);
update(_, _, _) ->
    {error, {invalid_option, work_id}}.
