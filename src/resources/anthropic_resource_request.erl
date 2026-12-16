%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_resource_request).

-moduledoc "Prepare Messages and Batches resource inputs for the shared Client dispatcher.".

-export([build/4, deadline/2, remaining/2, normalize/1, with_betas/2, dispatch/5]).
-export([query_fields/2, form_parts/1, member/5, list_endpoint/4, with_endpoint/4]).
-export([request_endpoint/4, with_betas/3, sse_endpoint/4]).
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
    method := anthropic_http:method(),
    path := binary(),
    mode := mode(),
    descriptor => anthropic_schema:descriptor_id(),
    response_descriptor => anthropic_schema:descriptor_id(),
    fragment => true,
    deadline => integer() | infinity,
    query => anthropic_http:query(),
    headers => [anthropic_client:header()]
}.
-type json_object() :: #{binary() => json:decode_value()}.
-type request_body() :: none | map().
-type deadline() :: integer() | infinity.
-type projection() :: anthropic_http:dispatch_result() | {ok, anthropic_page:page()}.
-type resource_body() :: request_body() | #{multipart := [anthropic_multipart:part(), ...]}.
-type member_target() :: #{
    method := anthropic_http:method(),
    template := binary(),
    descriptor => anthropic_schema:descriptor_id(),
    response_descriptor => anthropic_schema:descriptor_id()
}.
-type list_target() :: #{
    path := binary(),
    query_descriptor := anthropic_schema:descriptor_id(),
    page := anthropic_page:kind(),
    response_descriptor => anthropic_schema:descriptor_id()
}.
-type endpoint() :: #{
    template := binary(),
    bindings => anthropic_path:bindings(),
    betas => [binary()] | omit,
    required_beta => binary()
}.
-type endpoint_dispatch(Result) ::
    fun((anthropic_client:client(), binary(), options()) -> Result).
-type endpoint_target() :: #{
    template := binary(),
    method := anthropic_http:method(),
    required_beta => binary(),
    headers => [anthropic_client:header()],
    page => anthropic_page:kind(),
    query_descriptor => anthropic_schema:descriptor_id(),
    body_descriptor => anthropic_schema:descriptor_id(),
    response_descriptor => anthropic_schema:descriptor_id()
}.
-type endpoint_input() :: #{
    bindings => anthropic_path:bindings(),
    betas => [binary()] | omit,
    query_params => #{atom() | binary() => json:decode_value() | omit},
    body => request_body()
}.

-doc "Bind the declared path, query and JSON locations and dispatch through the existing Client.".
-spec request_endpoint(anthropic_client:client(), endpoint_target(), endpoint_input(), options()) ->
    projection().
request_endpoint(Client, #{template := Template} = Target, Input, Options) ->
    Endpoint = maps:merge(
        (maps:with([bindings, betas], Input))#{template => Template},
        maps:with([required_beta], Target)
    ),
    Invoke = fun(View, Path, Resolved) ->
        dispatch_endpoint(View, Path, Target, Input, Resolved)
    end,
    with_endpoint(Client, Endpoint, Options, Invoke).

-doc "Serialize declared query parameters before handing off the body and response representation.".
-spec dispatch_endpoint(
    anthropic_client:client(), binary(), endpoint_target(), endpoint_input(), options()
) -> projection().
dispatch_endpoint(Client, Path, #{method := Method} = Target, Input, Options) ->
    case resource_query(Target, Input) of
        {ok, Query} ->
            Head = (maps:with([response_descriptor], Target))#{
                method => Method,
                path => Path,
                mode => parsed,
                query => Query,
                headers => maps:get(headers, Target, [])
            },
            Request =
                case maps:find(body_descriptor, Target) of
                    {ok, Id} -> Head#{descriptor => Id, fragment => true};
                    error -> Head
                end,
            dispatch(
                Client, Request, maps:get(body, Input, none), Options, maps:get(page, Target, none)
            );
        {error, _} = Error ->
            Error
    end.

-doc "Use the complete query descriptor, including required fields and wire names.".
-spec resource_query(endpoint_target(), endpoint_input()) ->
    {ok, anthropic_http:query()} | {error, anthropic_model:model_error()}.
resource_query(#{query_descriptor := Id}, Input) ->
    wire_query(
        anthropic_serialization:serialize_fragment(Id, maps:get(query_params, Input, #{}), query)
    );
resource_query(_, _) ->
    {ok, []}.

-doc "Open a beta event stream or expose the same HTTP entity as raw Response or Body.".
-spec sse_endpoint(
    anthropic_client:client(), endpoint_target(), endpoint_input(), batch_id_options()
) ->
    anthropic_http:dispatch_result() | {ok, anthropic_stream:stream()}.
sse_endpoint(Client, #{template := Template} = Target, Input, Options) ->
    Endpoint = maps:merge(
        (maps:with([bindings, betas], Input))#{template => Template},
        maps:with([required_beta], Target)
    ),
    Invoke = fun(View, Path, Resolved) ->
        dispatch_sse_endpoint(View, Path, Target, Input, Resolved)
    end,
    with_endpoint(Client, Endpoint, Options, Invoke).

-doc "Use one query and header policy for SSE and both HTTP representations.".
-spec dispatch_sse_endpoint(
    anthropic_client:client(), binary(), endpoint_target(), endpoint_input(), batch_id_options()
) -> anthropic_http:dispatch_result() | {ok, anthropic_stream:stream()}.
dispatch_sse_endpoint(Client, Path, Target, Input, Options) ->
    case resource_query(Target, Input) of
        {ok, Query} ->
            Request = #{
                method => get,
                path => Path,
                mode => parsed,
                query => Query,
                headers => [#{name => <<"accept">>, value => <<"text/event-stream">>}]
            },
            case maps:get(mode, Options, parsed) of
                parsed ->
                    case build(Client, Request, none, maps:remove(extra_json, Options)) of
                        {ok, Head} -> anthropic_http:open_stream(Client, Head);
                        {error, _} = Error -> Error
                    end;
                Mode when Mode =:= raw; Mode =:= lazy ->
                    dispatch(Client, Request, none, Options, none);
                _ ->
                    {error, {invalid_option, mode}}
            end;
        {error, _} = Error ->
            Error
    end.
-doc "Resolve the beta headers and path before invoking the endpoint's chosen representation.".
-spec with_endpoint(
    anthropic_client:client(), endpoint(), options(), endpoint_dispatch(Result)
) -> Result | {error, anthropic_path:path_error() | {invalid_option, atom()}}.
with_endpoint(Client, #{template := Template} = Endpoint, Options, Invoke) ->
    Betas = maps:get(betas, Endpoint, omit),
    Required = maps:get(required_beta, Endpoint, undefined),
    case with_betas(Betas, Required, Options) of
        {ok, Resolved} ->
            case anthropic_path:path_template(Template, maps:get(bindings, Endpoint, #{})) of
                {ok, Path} -> Invoke(Client, Path, Resolved);
                {error, _} = Error -> Error
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Append a resource's default beta flag unless an explicit header overrides the final value.".
-spec with_betas([binary()] | omit, binary() | undefined, options()) ->
    {ok, options()} | {error, {invalid_option, betas | headers | resource_options}}.
with_betas(Betas, undefined, Options) ->
    with_betas(Betas, Options);
with_betas(omit, Required, Options) ->
    with_betas([Required], Options);
with_betas(Betas, Required, Options) when is_list(Betas) ->
    with_betas(Betas ++ [Required], Options);
with_betas(Betas, _, Options) ->
    with_betas(Betas, Options).

-doc "Serialize query parameters and dispatch a paginated GET with the declared cursor policy.".
-spec list_endpoint(anthropic_client:client(), list_target(), map(), batch_list_options()) ->
    projection().
list_endpoint(
    Client, #{path := Path, query_descriptor := Descriptor, page := Kind} = Binding, Params, Options
) ->
    case query_fields(Descriptor, Params) of
        {ok, Query} ->
            Target = (maps:with([response_descriptor], Binding))#{
                method => get, path => Path, mode => parsed, query => Query
            },
            dispatch(Client, Target, none, Options, Kind);
        {error, _} = Error ->
            Error
    end.

-doc "Bind path identifiers once before dispatching a member request.".
-spec member(
    anthropic_client:client(), member_target(), anthropic_path:bindings(), request_body(), options()
) -> anthropic_http:dispatch_result().
member(Client, #{template := Template} = Target, Bindings, Body, Options) ->
    case anthropic_path:path_template(Template, Bindings) of
        {ok, Path} ->
            dispatch(
                Client,
                (maps:remove(template, Target))#{path => Path, mode => parsed},
                Body,
                Options,
                none
            );
        {error, _} = Error ->
            Error
    end.

-doc "Turn declared query fields into ordered scalar pairs, retaining repetitions for arrays.".
-spec query_fields(anthropic_schema:descriptor_id(), map()) ->
    {ok, anthropic_http:query()} | {error, anthropic_model:model_error()}.
query_fields(Descriptor, Params) ->
    wire_query(anthropic_serialization:serialize(Descriptor, Params, #{location => query})).

-doc "Expand a wire query projection into scalar pairs or return its validation failure.".
-spec wire_query({ok, json:decode_value()} | {error, anthropic_model:model_error()}) ->
    {ok, anthropic_http:query()} | {error, anthropic_model:model_error()}.
wire_query({ok, Fields}) when is_map(Fields) ->
    {ok, lists:flatmap(fun query_field/1, maps:to_list(Fields))};
wire_query({error, _} = Error) ->
    Error.

-doc "Expand arrays using the descriptor wire key and render scalar query values.".
-spec query_field({binary(), json:decode_value()}) -> anthropic_http:query().
query_field({_, null}) ->
    [];
query_field({Name, Values}) when is_list(Values) ->
    lists:flatmap(fun(Value) -> query_field({Name, Value}) end, Values);
query_field({Name, Value}) when is_binary(Value) ->
    [#{name => Name, value => Value}];
query_field({Name, Value}) when is_integer(Value) ->
    [#{name => Name, value => integer_to_binary(Value)}];
query_field({Name, Value}) when is_boolean(Value) ->
    [#{name => Name, value => atom_to_binary(Value)}];
query_field({Name, Value}) when is_float(Value) ->
    [#{name => Name, value => float_to_binary(Value, [short])}];
query_field({Name, Object}) when is_map(Object) ->
    lists:flatmap(
        fun({Key, Value}) -> query_field({<<Name/binary, "[", Key/binary, "]">>, Value}) end,
        maps:to_list(Object)
    ).

-doc "Serialize extra multipart fields as ordered text parts using bracketed array keys.".
-spec form_parts(#{binary() => json:decode_value() | omit}) -> [anthropic_multipart:part()].
form_parts(Fields) ->
    [
        #{name => Name, source => #{bytes => Value}}
     || #{name := Name, value := Value} <- lists:flatmap(
            fun({Key, Item}) -> form_field(Key, Item) end, maps:to_list(Fields)
        )
    ].

-doc "Expand form fields before rendering primitive values; omit null and omitted fields.".
-spec form_field(binary(), json:decode_value() | omit) -> anthropic_http:query().
form_field(_, omit) ->
    [];
form_field(Name, Items) when is_list(Items) ->
    lists:flatmap(fun(Item) -> form_field(<<Name/binary, "[]">>, Item) end, Items);
form_field(Name, Fields) when is_map(Fields) ->
    lists:flatmap(
        fun({Key, Value}) -> form_field(<<Name/binary, "[", Key/binary, "]">>, Value) end,
        maps:to_list(Fields)
    );
form_field(Name, Value) ->
    query_field({Name, Value}).

-doc "Build and dispatch a resource request with explicit cursor policy and payload.".
-spec dispatch
    (
        anthropic_client:client(), target(), resource_body(), options(), none
    ) -> anthropic_http:dispatch_result();
    (
        anthropic_client:client(), target(), resource_body(), options(), anthropic_page:kind()
    ) -> projection().
dispatch(Client, #{method := Method} = Target, Body, Options, Kind) when is_map(Options) ->
    Mode = maps:get(mode, Options, parsed),
    Extra = maps:get(extra_json, Options, #{}),
    Known = [
        mode, headers, query, extra_json, timeout, max_retries, validation, workspace_id, limits
    ],
    case {maps:keys(Options) -- Known, Mode, is_map(Extra)} of
        {[Key | _], _, _} ->
            {error, {invalid_option, Key}};
        {[], page, _} when Kind =:= none ->
            {error, {invalid_option, mode}};
        {[], _, false} ->
            {error, {invalid_option, extra_json}};
        {[], _, true} ->
            View = anthropic_client:without_profile_header(Client),
            Effective =
                case Method of
                    get -> maps:remove(extra_json, Options);
                    _ -> Options
                end,
            case build_resource(View, Target#{mode := Mode}, Body, Effective) of
                {ok, Request} when Mode =:= page, Kind =/= none ->
                    anthropic_client:get_api_list(View, #{
                        kind => Kind,
                        request => maps:merge(Request, maps:with([response_descriptor], Target))
                    });
                {ok, Request} ->
                    anthropic_client:request(
                        View, maps:merge(Request, maps:with([response_descriptor], Target))
                    );
                {error, _} = Error ->
                    Error
            end
    end;
dispatch(_, _, _, _, _) ->
    {error, {invalid_option, resource_options}}.

-doc "Attach pre-encoded multipart descriptors before transport validation and source preparation.".
-spec build_resource(anthropic_client:client(), target(), resource_body(), options()) ->
    {ok, anthropic_http:api_request()} | {error, term()}.
build_resource(Client, Target, #{multipart := _} = Body, Options) ->
    case build(Client, Target, none, maps:without([limits, extra_json], Options)) of
        {ok, Head} ->
            anthropic_http:validate_request(
                maps:merge(Head#{body => Body}, maps:with([limits], Options))
            );
        {error, _} = Error ->
            Error
    end;
build_resource(Client, Target, Body, Options) ->
    build(Client, Target, Body, Options).

-doc """
Join named beta identifiers into the request header. Explicit headers take
precedence over the joined value. Omission leaves existing defaults alone.
""".
-spec with_betas([binary()] | omit, options()) ->
    {ok, options()} | {error, {invalid_option, betas | headers | resource_options}}.
with_betas(omit, Options) when is_map(Options) ->
    {ok, Options};
with_betas(Betas, Options) when is_list(Betas), is_map(Options) ->
    Headers = maps:get(headers, Options, []),
    case {lists:all(fun erlang:is_binary/1, Betas), anthropic_http:valid_headers(Headers)} of
        {true, true} ->
            Beta = #{
                name => <<"anthropic-beta">>, value => iolist_to_binary(lists:join($,, Betas))
            },
            {ok, Options#{headers => merge_pairs([Beta], Headers, header)}};
        {false, _} ->
            {error, {invalid_option, betas}};
        {_, false} ->
            {error, {invalid_option, headers}}
    end;
with_betas(_, Options) when not is_map(Options) ->
    {error, {invalid_option, resource_options}};
with_betas(_, _) ->
    {error, {invalid_option, betas}}.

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
            {strict, #{descriptor := Id, fragment := true}} ->
                anthropic_serialization:serialize_fragment(Id, JSON, body);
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
