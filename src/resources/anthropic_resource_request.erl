%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT

-module(anthropic_resource_request).

-moduledoc "Prepare Messages and Batches resource inputs for the shared Client dispatcher.".

-export([build/4, deadline/2, remaining/2, normalize/1]).
-export_type([
    options/0,
    mode/0,
    target/0,
    messages_create_options/0,
    messages_count_options/0,
    messages_parse_options/0,
    messages_stream_options/0,
    batch_create_options/0,
    batch_id_options/0,
    batch_list_options/0,
    batch_results_options/0
]).

-type entity_mode() :: parsed | with_metadata | raw | lazy.
-type mode() :: entity_mode() | page.
-type messages_create_options() :: #{
    headers => [anthropic_client:header()],
    query => anthropic_http:query(),
    extra_json => #{binary() => json:encode_value() | omit},
    timeout => anthropic_http:timeouts(),
    max_retries => 0..4294967295,
    validation => tolerant | strict,
    workspace_id => binary() | omit,
    user_profile_id => binary() | omit,
    inline_source_limits => anthropic_inline_source:limits(),
    mode => entity_mode(),
    limits => anthropic_body:limits()
}.
-type messages_count_options() :: #{
    headers => [anthropic_client:header()],
    query => anthropic_http:query(),
    extra_json => #{binary() => json:encode_value() | omit},
    timeout => anthropic_http:timeouts(),
    max_retries => 0..4294967295,
    validation => tolerant | strict,
    workspace_id => binary() | omit,
    user_profile_id => binary() | omit,
    inline_source_limits => anthropic_inline_source:limits(),
    mode => entity_mode(),
    limits => anthropic_body:limits(),
    output_format => anthropic_structured_output:format()
}.
-type messages_parse_options() :: #{
    headers => [anthropic_client:header()],
    query => anthropic_http:query(),
    extra_json => #{binary() => json:encode_value() | omit},
    timeout => anthropic_http:timeouts(),
    max_retries => 0..4294967295,
    validation => tolerant | strict,
    inline_source_limits => anthropic_inline_source:limits(),
    mode => parsed | with_metadata,
    output_format => anthropic_structured_output:format()
}.
-type messages_stream_options() :: #{
    headers => [anthropic_client:header()],
    query => anthropic_http:query(),
    extra_json => #{binary() => json:encode_value() | omit},
    timeout => anthropic_http:timeouts(),
    max_retries => 0..4294967295,
    validation => tolerant | strict,
    workspace_id => binary() | omit,
    user_profile_id => binary() | omit,
    inline_source_limits => anthropic_inline_source:limits(),
    mode => parsed,
    output_format => anthropic_structured_output:format(),
    snapshot_limits => anthropic_message_stream:snapshot_limits()
}.
-type batch_create_options() :: messages_create_options().
-type batch_id_options() :: #{
    headers => [anthropic_client:header()],
    query => anthropic_http:query(),
    extra_json => #{binary() => json:encode_value() | omit},
    timeout => anthropic_http:timeouts(),
    max_retries => 0..4294967295,
    validation => tolerant | strict,
    mode => entity_mode(),
    limits => anthropic_body:limits(),
    workspace_id => binary() | omit
}.
-type batch_list_options() :: #{
    headers => [anthropic_client:header()],
    query => anthropic_http:query(),
    extra_json => #{binary() => json:encode_value() | omit},
    timeout => anthropic_http:timeouts(),
    max_retries => 0..4294967295,
    validation => tolerant | strict,
    mode => mode(),
    limits => anthropic_body:limits(),
    workspace_id => binary() | omit
}.
-type batch_results_options() :: batch_id_options().
-type options() :: #{
    headers => [anthropic_client:header()],
    query => anthropic_http:query(),
    extra_json => #{binary() => json:encode_value() | omit},
    timeout => anthropic_http:timeouts(),
    max_retries => 0..4294967295,
    validation => tolerant | strict,
    workspace_id => binary() | omit,
    user_profile_id => binary() | omit,
    inline_source_limits => anthropic_inline_source:limits(),
    mode => mode(),
    limits => anthropic_body:limits(),
    output_format => anthropic_structured_output:format(),
    snapshot_limits => anthropic_message_stream:snapshot_limits()
}.
-type target() :: #{
    method := get | post | delete,
    path := binary(),
    mode := mode(),
    descriptor => anthropic_schema:descriptor_id(),
    deadline => integer() | infinity,
    query => anthropic_http:query(),
    headers => [anthropic_client:header()]
}.
-type json_object() :: #{binary() => json:decode_value()}.
-type request_body() :: none | map().
-type deadline() :: integer() | infinity.

-doc "Build a request with validated resource options and prepare new sources before dispatch.".
-spec build(anthropic_client:client(), target(), request_body(), options()) ->
    {ok, anthropic_http:api_request()} | {error, term()}.
build(Client, Target, Body, Options) when is_map(Options) ->
    Timeout = maps:get(timeout, Options, #{}),
    Inline = maps:get(inline_source_limits, Options, #{}),
    Checks = [
        {timeout, anthropic_http:valid_timeout(Timeout)},
        {inline_source_limits, anthropic_inline_source:valid_limits(Inline)},
        {headers, anthropic_http:valid_headers(maps:get(headers, Options, []))},
        {query, anthropic_http:valid_query(maps:get(query, Options, []))},
        {validation, lists:member(maps:get(validation, Options, tolerant), [strict, tolerant])}
    ],
    case [Key || {Key, false} <- Checks] of
        [] -> build_valid(Client, Target, Body, Options);
        [Key | _] -> {error, {invalid_option, Key}}
    end;
build(_, _, _, _) ->
    {error, {invalid_option, resource_options}}.

-doc "Validate the request head before any source can be read.".
-spec build_valid(anthropic_client:client(), target(), request_body(), options()) ->
    {ok, anthropic_http:api_request()} | {error, term()}.
build_valid(Client, #{method := Method, mode := Mode} = Target, Body, Options) ->
    Stop = maps:get(deadline, Target, deadline(Client, Options)),
    Head = maps:merge(maps:with([method, path], Target), maps:with([limits, max_retries], Options)),
    HeaderLayers = maps:get(headers, Target, []) ++ resource_headers(Options),
    Headers = merge_pairs(HeaderLayers, maps:get(headers, Options, []), header),
    Query = merge_pairs(maps:get(query, Target, []), maps:get(query, Options, []), query),
    Request = Head#{
        mode =>
            case Mode of
                page -> with_metadata;
                _ -> Mode
            end,
        timeout => remaining(Stop, maps:get(timeout, Options, #{})),
        headers => Headers,
        query => Query
    },
    Extra = maps:get(extra_json, Options, #{}),
    case anthropic_http:validate_request(Request) of
        {ok, _} when Method =:= get, Extra =/= #{} ->
            {error, {invalid_option, extra_json}};
        {ok, Valid} ->
            with_body(Client, Valid, Body, Target#{deadline => Stop}, Options);
        {error, _} = Error ->
            Error
    end.

-doc "Replace named resource fields with the last caller layer while preserving duplicate entries.".
-spec merge_pairs(anthropic_http:query(), anthropic_http:query(), header | query) ->
    anthropic_http:query().
merge_pairs(Base, Overlay, Scope) ->
    Names = [entry_name(Entry, Scope) || Entry <- Overlay],
    [
        Entry
     || Entry <- Base,
        Key <- [entry_name(Entry, Scope)],
        (Scope =:= header andalso Key =:= <<"x-stainless-helper">>) orelse
            not lists:member(Key, Names)
    ] ++ Overlay.

-doc "Compare header names case insensitively and query names byte for byte.".
-spec entry_name(anthropic_client:header(), header | query) -> binary().
entry_name(#{name := Name}, header) -> string:lowercase(Name);
entry_name(#{name := Name}, query) -> Name.

-doc "Map workspace and profile selectors to their resource header layer.".
-spec resource_headers(options()) -> [anthropic_client:header()].
resource_headers(Options) ->
    [
        #{name => Name, value => maps:get(Key, Options)}
     || {Key, Name} <- [
            {workspace_id, <<"anthropic-workspace-id">>},
            {user_profile_id, <<"anthropic-user-profile-id">>}
        ],
        is_map_key(Key, Options)
    ].

-doc "Select a monotonic outer deadline before validation or file reads.".
-spec deadline(anthropic_client:client(), options()) -> deadline().
deadline(Client, Options) ->
    case anthropic_client:request_total(Client, maps:get(timeout, Options, #{})) of
        undefined -> infinity;
        Milliseconds -> erlang:monotonic_time(millisecond) + Milliseconds
    end.

-doc "Carry only the remaining total budget into the transport.".
-spec remaining(deadline(), anthropic_http:timeouts()) -> anthropic_http:timeouts().
remaining(infinity, Timeout) -> Timeout;
remaining(Stop, Timeout) -> Timeout#{total_ms => max(0, Stop - erlang:monotonic_time(millisecond))}.

-doc "Normalize, synthesize output format and apply the last shallow extras layer.".
-spec with_body(
    anthropic_client:client(),
    anthropic_http:api_request(),
    request_body(),
    target(),
    options()
) -> {ok, anthropic_http:api_request()} | {error, term()}.
with_body(Client, Request, Body, Target, Options) ->
    case body(Body, Options) of
        {ok, none} -> {ok, Request};
        {ok, JSON} -> prepare_body(Client, Request, JSON, Target, Options);
        {error, _} = Error -> Error
    end.

-doc "Apply shallow overlays after formatting, retaining null and dropping omit keys.".
-spec body(request_body(), options()) -> {ok, none | json_object()} | {error, term()}.
body(Body, Options) ->
    Extra = maps:get(extra_json, Options, #{}),
    case {Body, Extra} of
        {none, E} when E =:= #{} -> {ok, none};
        {_, E} when is_map(E) ->
            try
                Input =
                    case Body of
                        none -> #{};
                        _ -> normalize(Body)
                    end,
                case
                    anthropic_structured_output:prepare(
                        maps:get(output_format, Options, omit), Input
                    )
                of
                    {ok, Formatted} ->
                        {ok, normalize(maps:merge(Formatted, canonical_map(E)))};
                    {error, _} = Error ->
                        Error
                end
            catch
                throw:invalid_json -> {error, {invalid_option, body}}
            end;
        _ ->
            {error, {invalid_option, extra_json}}
    end.

-doc "Canonicalize object keys while retaining explicit native source markers and JSON omission.".
-spec normalize(term()) -> json:decode_value().
normalize(#{file := _} = Source) when map_size(Source) =:= 1 -> Source;
normalize(#{bytes := _} = Source) when map_size(Source) =:= 1 -> Source;
normalize(Map) when is_map(Map) ->
    maps:map(
        fun(_, V) -> normalize(V) end,
        maps:filter(fun(_, V) -> V =/= omit end, canonical_map(Map))
    );
normalize(List) when is_list(List) ->
    [normalize(Value) || Value <- List];
normalize(omit) ->
    throw(invalid_json);
normalize(Value) ->
    Value.

-doc "Reject a collision between an atom key and its wire spelling.".
-spec canonical_map(map()) -> map().
canonical_map(Map) ->
    maps:fold(
        fun(Key, Value, Acc) ->
            Name =
                case Key of
                    _ when is_binary(Key) -> Key;
                    _ when is_atom(Key) -> atom_to_binary(Key, utf8);
                    _ -> throw(invalid_json)
                end,
            case is_map_key(Name, Acc) of
                true -> throw(invalid_json);
                false -> Acc#{Name => Value}
            end
        end,
        #{},
        Map
    ).

-doc "Register source materialization with the Client so close and owner cancellation reach it.".
-spec prepare_body(
    anthropic_client:client(),
    anthropic_http:api_request(),
    json_object(),
    target(),
    options()
) -> {ok, anthropic_http:api_request()} | {error, term()}.
prepare_body(Client, Request, JSON, #{deadline := Stop} = Target, Options) ->
    case anthropic_client:snapshot(Client, Stop) of
        {ok, #{client_context := Identity} = Config} ->
            Limits = anthropic_inline_source:merge_limits(
                maps:get(inline_source_limits, Config, #{}),
                maps:get(inline_source_limits, Options, #{})
            ),
            Run = fun(Ref) -> anthropic_inline_source:run(Ref, Stop, JSON, Limits) end,
            case anthropic_client:run_buffered(Identity, Stop, Run) of
                {ok, Prepared} ->
                    wire_body(Request, Prepared, Target, maps:get(validation, Options, tolerant));
                {error, _} = Error ->
                    Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Optionally apply strict wire validation and refresh the remaining deadline.".
-spec wire_body(anthropic_http:api_request(), json:decode_value(), target(), tolerant | strict) ->
    {ok, anthropic_http:api_request()} | {error, term()}.
wire_body(Request, JSON, #{deadline := Stop} = Target, Validation) ->
    Wire =
        case {Validation, Target} of
            {strict, #{descriptor := Id}} ->
                anthropic_serialization:serialize(Id, JSON, #{location => body});
            {strict, _} ->
                {ok, JSON};
            {tolerant, _} ->
                {ok, JSON};
            _ ->
                {error, {invalid_option, validation}}
        end,
    case Wire of
        {ok, Prepared} ->
            anthropic_http:validate_request(Request#{
                body => #{json => Prepared}, timeout := remaining(Stop, maps:get(timeout, Request))
            });
        {error, _} = Error ->
            Error
    end.
