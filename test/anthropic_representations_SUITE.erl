%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_representations_SUITE).

-moduledoc "Exercise native model, response and page representations through public SDK calls.".

-export([
    all/0,
    scalar_model/1,
    open_model_names/1,
    model_validation/1,
    body_modes/1,
    response_parse_limits/1,
    page_policies/1,
    page_all_continuations/1,
    page_edges/1,
    page_fold/1,
    jsonl_partial/1,
    destination_collision/1,
    multipart_upload/1,
    multipart_no_replay/1,
    borrowed_sink_partial/1,
    multipart_file_replay/1,
    sink_owner_death/1,
    schema_combinators/1,
    model_aliases/1,
    usage_projection/1,
    beta_batch_projection/1,
    citation_projection/1,
    compaction_instructions_length/1,
    typed_wire_constraints/1,
    nested_union_projection/1,
    nullable_actor_projection/1,
    parsed_text_projection/1,
    root_body_and_multipart_projection/1,
    message_request_projections/1,
    partitioned_operation_options/1,
    resource_structured_output/1,
    resource_inline_sources/1,
    resource_inline_retry/1,
    resource_stream_format/1,
    resource_mode_errors/1,
    batch_representations/1,
    batch_page_continuations/1,
    batch_results_owner_death/1,
    strict_messages_consumer/1,
    log/2
]).

-doc "Run pure projections and loopback representation tests.".
-spec all() ->
    [
        scalar_model
        | open_model_names
        | model_validation
        | body_modes
        | response_parse_limits
        | page_policies
        | page_all_continuations
        | page_edges
        | page_fold
        | jsonl_partial
        | destination_collision
        | multipart_upload
        | multipart_no_replay
        | borrowed_sink_partial
        | multipart_file_replay
        | sink_owner_death
        | schema_combinators
        | model_aliases
        | usage_projection
        | beta_batch_projection
        | citation_projection
        | compaction_instructions_length
        | typed_wire_constraints
        | nested_union_projection
        | nullable_actor_projection
        | parsed_text_projection
        | root_body_and_multipart_projection
        | message_request_projections
        | partitioned_operation_options
        | resource_structured_output
        | resource_inline_sources
        | resource_inline_retry
        | resource_stream_format
        | resource_mode_errors
        | batch_representations
        | batch_page_continuations
        | batch_results_owner_death
        | strict_messages_consumer,
        ...
    ].
all() ->
    [
        scalar_model,
        open_model_names,
        model_validation,
        body_modes,
        response_parse_limits,
        page_policies,
        page_all_continuations,
        page_edges,
        page_fold,
        jsonl_partial,
        destination_collision,
        multipart_upload,
        multipart_no_replay,
        borrowed_sink_partial,
        multipart_file_replay,
        sink_owner_death,
        schema_combinators,
        model_aliases,
        usage_projection,
        beta_batch_projection,
        citation_projection,
        compaction_instructions_length,
        typed_wire_constraints,
        nested_union_projection,
        nullable_actor_projection,
        parsed_text_projection,
        root_body_and_multipart_projection,
        message_request_projections,
        partitioned_operation_options,
        resource_structured_output,
        resource_inline_sources,
        resource_inline_retry,
        resource_stream_format,
        resource_mode_errors,
        batch_representations,
        batch_page_continuations,
        batch_results_owner_death,
        strict_messages_consumer
    ].

-doc "Accept known and future model names in open model identifiers during strict projection.".
-spec open_model_names(list()) -> ok.
open_model_names(_) ->
    Strict = #{validation => strict},
    lists:foreach(
        fun(Id) ->
            lists:foreach(
                fun(Name) ->
                    {ok, Model} = anthropic_model:construct(Id, Name, Strict),
                    {ok, Name} = anthropic_model:model_dump(Model, #{})
                end,
                [<<"claude-fable-5-2">>, <<"future-model">>]
            ),
            {error, {model_error, #{path := [], reason := invalid_type}}} =
                anthropic_model:construct(Id, 42, Strict)
        end,
        [<<"Wire.Model">>, <<"Wire.BetaManagedAgentsModel">>]
    ).

-doc "Compare native strict/tolerant literal roots and JSON dumps.".
-spec scalar_model(list()) -> ok.
scalar_model(_) ->
    Id = <<"BrowserMemberName">>,
    {ok, Model} = anthropic_model:construct(Id, <<"navigate">>, #{validation => strict}),
    [] = anthropic_model:fields_set(Model),
    {ok, <<"navigate">>} = anthropic_model:model_dump(Model, #{}),
    {ok, <<"\"navigate\"">>} = anthropic_model:to_json(Model, #{}),
    {error, {model_error, #{path := [], reason := invalid_type}}} =
        anthropic_model:construct(Id, <<"unknown">>, #{validation => strict}),
    {ok, Tolerant} = anthropic_model:construct(Id, <<"unknown">>, #{}),
    {ok, <<"unknown">>} = anthropic_model:to_map(Tolerant, #{}),
    ok.

-doc "Project usage with nested counters, explicit null, absent defaults and strict wire bounds.".
-spec usage_projection(list()) -> ok.
usage_projection(_) ->
    Cache = #{<<"ephemeral_1h_input_tokens">> => 2, <<"ephemeral_5m_input_tokens">> => 0},
    Input = #{
        <<"input_tokens">> => 10,
        <<"output_tokens">> => 3,
        <<"cache_creation">> => Cache,
        <<"speed">> => null
    },
    {ok, Usage} = anthropic_model:construct(<<"Usage">>, Input, #{validation => strict}),
    [<<"cache_creation">>, <<"input_tokens">>, <<"output_tokens">>, <<"speed">>] =
        anthropic_model:fields_set(Usage),
    {ok, Input} = anthropic_model:to_map(Usage, #{}),
    {ok, #{<<"inference_geo">> := null}} = anthropic_model:model_dump(Usage, #{}),
    Invalid = Input#{<<"cache_creation">> := Cache#{<<"ephemeral_5m_input_tokens">> := -1}},
    {error,
        {model_error, #{
            reason := invalid_type, path := [<<"cache_creation">>, <<"ephemeral_5m_input_tokens">>]
        }}} = anthropic_model:construct(<<"Usage">>, Invalid, #{validation => strict}),
    {error, {model_error, #{reason := invalid_type, path := [<<"speed">>]}}} =
        anthropic_model:construct(<<"Usage">>, Input#{<<"speed">> := <<"turbo">>}, #{
            validation => strict
        }),
    ok.

-doc "Check bounded integers and nullability inherited from a referenced wire schema.".
-spec typed_wire_constraints(list()) -> ok.
typed_wire_constraints(_) ->
    Strict = #{validation => strict},
    Agent = <<"BetaManagedAgentsBedrockSessionListItemAgent">>,
    Value = #{<<"id">> => <<"agent_marker">>, <<"version">> => 2147483647},
    {ok, _} = anthropic_model:construct(Agent, Value, Strict),
    {error, {model_error, #{reason := invalid_type, path := [<<"version">>]}}} =
        anthropic_model:construct(Agent, Value#{<<"version">> := 2147483648}, Strict),
    {ok, #{
        <<"properties">> := #{
            <<"version">> := #{
                <<"description">> := <<"{maximum: 2147483647, minimum: -2147483648}">>
            }
        }
    }} = anthropic_serialization:transform_schema(Agent),
    WithNull = #{
        <<"input_tokens">> => 1, <<"output_tokens">> => 1, <<"iterations">> => null
    },
    {ok, Usage} = anthropic_model:construct(<<"BetaUsage">>, WithNull, Strict),
    {ok, WithNull} = anthropic_model:to_map(Usage, #{}),
    WithoutIterations = maps:remove(<<"iterations">>, WithNull),
    {ok, Absent} = anthropic_model:construct(<<"BetaUsage">>, WithoutIterations, Strict),
    {ok, WithoutIterations} = anthropic_model:to_map(Absent, #{}),
    check_unicode_wire_pattern(Strict),
    ok.

-doc "Reject C1 controls and Unicode line separators from a constrained wire field.".
-spec check_unicode_wire_pattern(anthropic_model:construct_options()) -> ok.
check_unicode_wire_pattern(Strict) ->
    Id = <<"BetaBrowserStateChangeTabOpenedParam">>,
    Value = #{<<"type">> => <<"tab_opened">>, <<"tab_id">> => <<"tab_", 16#100/utf8>>},
    {ok, _} = anthropic_model:construct(Id, Value, Strict),
    lists:foreach(
        fun(Codepoint) ->
            {error, {model_error, #{reason := invalid_type, path := [<<"tab_id">>]}}} =
                anthropic_model:construct(Id, Value#{<<"tab_id">> := <<Codepoint/utf8>>}, Strict)
        end,
        [16#80, 16#2028, 16#2029]
    ),
    ok.

-doc "Preserve overlapping request and history blocks in tolerant mode and report their index in strict mode.".
-spec nested_union_projection(list()) -> ok.
nested_union_projection(_) ->
    Id = <<"BetaMessageContentParam">>,
    Content = [
        #{
            <<"type">> => <<"tool_use">>,
            <<"id">> => <<"toolu_fixture">>,
            <<"name">> => <<"fixture">>,
            <<"input">> => #{}
        }
    ],
    {error, {schema_error, #{reason := ambiguous_union, path := [0]}}} =
        anthropic_model:construct(Id, Content, #{validation => strict}),
    {ok, Model} = anthropic_model:construct(Id, Content, #{validation => tolerant}),
    {ok, Content} = anthropic_model:to_map(Model, #{}),
    {ok, Text} = anthropic_model:construct(Id, <<"fixture">>, #{validation => strict}),
    {ok, <<"fixture">>} = anthropic_model:to_map(Text, #{}),
    ok.

-doc "Preserve a nullable actor root while rejecting unknown discriminator tags in strict mode.".
-spec nullable_actor_projection(list()) -> ok.
nullable_actor_projection(_) ->
    Id = <<"APIKey.Principal">>,
    Strict = #{validation => strict},
    {ok, Model} = anthropic_model:construct(Id, null, Strict),
    {ok, null} = anthropic_model:model_dump(Model, #{}),
    Unknown = #{<<"type">> => <<"future_actor">>},
    {error, {model_error, #{reason := unknown_discriminator}}} =
        anthropic_model:construct(Id, Unknown, Strict),
    {ok, #{<<"anyOf">> := Arms}} = anthropic_serialization:transform_schema(Id),
    true = lists:member(#{<<"enum">> => [null]}, Arms),
    ok.

-doc "Keep parsed text output in presence accounting and exclude it from JSON and the wire schema.".
-spec parsed_text_projection(list()) -> ok.
parsed_text_projection(_) ->
    Wire = #{<<"type">> => <<"text">>, <<"text">> => <<"fixture">>, <<"citations">> => null},
    Value = Wire#{<<"parsed_output">> => #{<<"score">> => 0}},
    Strict = #{validation => strict},
    lists:foreach(
        fun(Prefix) ->
            Text = <<"Parsed", Prefix/binary, "TextBlock">>,
            Content = <<"Parsed", Prefix/binary, "ContentBlock">>,
            {ok, Model} = anthropic_model:construct(Text, Value, Strict),
            true = lists:member(<<"parsed_output">>, anthropic_model:fields_set(Model)),
            {ok, Wire} = anthropic_model:model_dump(Model, #{}),
            {ok, Union} = anthropic_model:construct(Content, Value, Strict),
            {ok, Json} = anthropic_model:model_dump_json(Union, #{}),
            Wire = json:decode(Json),
            {ok, #{<<"properties">> := Properties}} = anthropic_serialization:transform_schema(
                Text
            ),
            false = maps:is_key(<<"parsed_output">>, Properties)
        end,
        [<<>>, <<"Beta">>]
    ),
    ok.

-doc "Serialize an unwrapped body and keep binary upload shapes out of JSON serialization.".
-spec root_body_and_multipart_projection(list()) -> ok.
root_body_and_multipart_projection(_) ->
    Target = #{<<"type">> => <<"slack_channel">>, <<"slack_channel_id">> => <<"C12345678">>},
    TargetId = <<"TargetCreateParams">>,
    {ok, Target} = anthropic_serialization:serialize(
        TargetId, #{<<"target">> => Target, <<"betas">> => [<<"fixture">>]}, #{location => body}
    ),
    {error, {model_error, #{reason := missing, path := [<<"target">>]}}} =
        anthropic_serialization:serialize(TargetId, #{}, #{location => body, validation => tolerant}),
    Upload = <<"Beta.FileUploadParams">>,
    {ok, #{direction := multipart, shape := #{fields := Fields}}} =
        anthropic_schema:descriptor(Upload),
    [#{type := {formatted_string, binary}, required := true}] =
        [Field || #{name := <<"file">>} = Field <- Fields],
    {ok, #{<<"properties">> := #{<<"file">> := #{<<"type">> := <<"string">>}}}} =
        anthropic_serialization:transform_schema(Upload),
    {error, {model_error, #{reason := invalid_option}}} =
        anthropic_serialization:serialize(Upload, #{<<"file">> => <<"fixture">>}, #{
            location => body
        }),
    ok.

-doc "Validate both Messages streaming flags and keep per-message overrides in a Batch request body.".
-spec message_request_projections(list()) -> ok.
message_request_projections(_) ->
    Message = #{
        <<"max_tokens">> => 10,
        <<"messages">> => [#{<<"role">> => <<"user">>, <<"content">> => <<"fixture">>}],
        <<"model">> => <<"fixture-model">>
    },
    Inputs = Message#{<<"workspace_id">> => <<"outer">>, <<"stream">> => true},
    lists:foreach(
        fun(Prefix) ->
            Streaming = <<Prefix/binary, "MessageCreateParamsStreaming">>,
            Buffered = <<Prefix/binary, "MessageCreateParamsNonStreaming">>,
            Batch = <<Prefix/binary, "Messages.BatchCreateParams">>,
            {ok, #{<<"stream">> := true} = Sent} = anthropic_serialization:serialize(
                Streaming, Inputs, #{location => body}
            ),
            false = maps:is_key(<<"workspace_id">>, Sent),
            {error, {model_error, #{reason := missing, path := [<<"stream">>]}}} =
                anthropic_serialization:serialize(Streaming, Message, #{location => body}),
            {error, {model_error, #{reason := invalid_type, path := [<<"stream">>]}}} =
                anthropic_serialization:serialize(Buffered, Inputs, #{location => body}),
            Request = #{
                <<"custom_id">> => <<"fixture_id">>,
                <<"params">> => Message#{<<"user_profile_id">> => <<"inner">>}
            },
            {ok, #{<<"requests">> := [Request]} = BatchBody} = anthropic_serialization:serialize(
                Batch, #{<<"requests">> => [Request], <<"workspace_id">> => <<"outer">>}, #{
                    location => body
                }
            ),
            false = maps:is_key(<<"workspace_id">>, BatchBody)
        end,
        [<<>>, <<"Beta.">>]
    ),
    ok.

-doc "Keep headers separate from the body and preserve bracketed query arrays and duplicate values.".
-spec partitioned_operation_options(list()) -> ok.
partitioned_operation_options(_) ->
    Id = <<"Beta.Agents.VersionListParams">>,
    Query = #{<<"limit">> => 7, <<"page">> => <<"cursor/1">>},
    Options = Query#{
        <<"betas">> => [<<"fixture-beta-a">>, <<"fixture-beta-b">>],
        <<"workspace_id">> => <<"ws_fixture">>
    },
    {ok, Model} = anthropic_model:construct(Id, Options, #{validation => strict}),
    {ok, Options} = anthropic_model:to_map(Model, #{}),
    {ok, Query} = anthropic_serialization:serialize(Id, Options, #{location => query}),
    {ok, Empty} = anthropic_serialization:serialize(Id, Options, #{location => body}),
    0 = map_size(Empty),
    {error, {model_error, #{path := [<<"workspace_id">>], reason := invalid_type}}} =
        anthropic_serialization:serialize(Id, Options#{<<"workspace_id">> := 3}, #{
            location => query
        }),
    Statuses = [<<"running">>, <<"terminated">>, <<"running">>],
    {ok, #{<<"statuses[]">> := Statuses}} = anthropic_serialization:serialize(
        <<"BedrockSessionListParams">>, #{<<"statuses">> => Statuses}, #{location => query}
    ),
    ok.

-doc "Validate beta batch counter references, required fields, and selector encoding.".
-spec beta_batch_projection(list()) -> ok.
beta_batch_projection(_) ->
    Id = <<"BetaMessageBatch">>,
    Counters = <<"BetaMessageBatchRequestCounts">>,
    Strict = #{validation => strict},
    {ok, #{
        <<"$defs">> := #{Counters := #{<<"required">> := [_, _, _, _, _]}},
        <<"properties">> := #{
            <<"request_counts">> := #{<<"$ref">> := <<"#/$defs/BetaMessageBatchRequestCounts">>}
        }
    }} = anthropic_serialization:transform_schema(Id),
    {error, {model_error, #{reason := missing, path := [<<"canceled">>]}}} =
        anthropic_model:construct(Counters, #{}, Strict),
    Deleted = #{<<"id">> => <<"batch_1">>, <<"type">> => <<"message_batch_deleted">>},
    {ok, Model} = anthropic_model:construct(<<"BetaDeletedMessageBatch">>, Deleted, Strict),
    {ok, Deleted} = anthropic_model:to_map(Model, #{}),
    {error, {model_error, #{reason := invalid_option}}} =
        anthropic_model:model_dump(Model, #{include => #{<<>> => true}}),
    {error, {model_error, #{reason := invalid_json}}} =
        anthropic_model:construct(<<"BetaDeletedMessageBatch">>, Deleted#{<<255>> => null}, Strict),
    ok.

-doc "Enforce the OpenAPI compaction instruction limit in code points and preserve optional null on the wire.".
-spec compaction_instructions_length(list()) -> ok.
compaction_instructions_length(_) ->
    Id = <<"BetaCompactionConfigParam">>,
    Strict = #{validation => strict},
    Wire = Strict#{location => body},
    Base = #{<<"type">> => <<"summarize">>},
    Limit = binary:copy(<<16#0457/utf8>>, 16384),
    Long = Base#{<<"instructions">> => <<Limit/binary, 16#0457/utf8>>},
    lists:foreach(
        fun(Input) ->
            {ok, Model} = anthropic_model:construct(Id, Input, Strict),
            {ok, Input} = anthropic_model:to_map(Model, #{}),
            {ok, Input} = anthropic_serialization:serialize(Id, Input, Wire)
        end,
        [Base, Base#{<<"instructions">> => null}, Base#{<<"instructions">> => Limit}]
    ),
    Error =
        {error,
            {model_error, #{descriptor => Id, reason => invalid_type, path => [<<"instructions">>]}}},
    Error = anthropic_model:construct(Id, Long, Strict),
    Error = anthropic_serialization:serialize(Id, Long, Wire),
    ok.

-doc "Resolve inline citation tags and validate one-based offsets and Unicode title length.".
-spec citation_projection(list()) -> ok.
citation_projection(_) ->
    Title = binary:copy(<<"ї"/utf8>>, 512),
    Web = #{
        <<"type">> => <<"web_search_result_location">>,
        <<"cited_text">> => <<"fixture">>,
        <<"encrypted_index">> => <<"opaque">>,
        <<"title">> => Title,
        <<"url">> => <<"https://example.invalid">>
    },
    Page = #{
        <<"type">> => <<"page_location">>,
        <<"cited_text">> => <<"fixture">>,
        <<"document_index">> => 0,
        <<"start_page_number">> => 1,
        <<"end_page_number">> => 1
    },
    Input = #{<<"type">> => <<"text">>, <<"text">> => <<"sample">>, <<"citations">> => [Web, Page]},
    Strict = #{validation => strict},
    lists:foreach(
        fun(Id) ->
            {ok, Model} = anthropic_model:construct(Id, Input, Strict),
            {ok, Input} = anthropic_model:to_map(Model, #{}),
            Long = Web#{<<"title">> := <<Title/binary, "ї"/utf8>>},
            {error,
                {model_error, #{reason := invalid_type, path := [<<"citations">>, 0, <<"title">>]}}} =
                anthropic_model:construct(Id, Input#{<<"citations">> := [Long]}, Strict),
            Invalid = Page#{<<"start_page_number">> := 0},
            {error,
                {model_error, #{
                    reason := invalid_type, path := [<<"citations">>, 0, <<"start_page_number">>]
                }}} = anthropic_model:construct(Id, Input#{<<"citations">> := [Invalid]}, Strict)
        end,
        [<<"TextBlock">>, <<"BetaTextBlock">>]
    ),
    ok.

-doc "Preserve absent fields, and classify a strict malformed HTTP 200 model with its real metadata.".
-spec model_validation(list()) -> ok.
model_validation(_) ->
    {ok, Model} = anthropic_model:construct(
        <<"DeletedFile">>,
        #{<<"id">> => <<"f">>},
        #{validation => strict}
    ),
    [<<"id">>] = anthropic_model:fields_set(Model),
    {ok, #{<<"id">> := <<"f">>, <<"type">> := null}} = anthropic_model:model_dump(Model, #{}),
    {ok, #{<<"id">> := <<"f">>}} = anthropic_model:to_map(Model, #{}),
    {ok, <<"BillingErrorObject">>} = anthropic_schema:resolve(<<"BillingError">>),
    {ok, #{
        <<"$defs">> := #{<<"ErrorObject">> := #{<<"anyOf">> := [_, _, _, _, _, _, _, _, _]}},
        <<"properties">> := #{<<"error">> := #{<<"$ref">> := <<"#/$defs/ErrorObject">>}}
    }} = anthropic_serialization:transform_schema(<<"ErrorResponse">>),
    {ok, #{<<"type">> := <<"ephemeral">>}} = anthropic_serialization:serialize(
        <<"CacheControlEphemeralParam">>, #{type => <<"ephemeral">>, ttl => omit}, #{
            location => body
        }
    ),
    Wrong = <<"{\"id\":42}">>,
    with_fixture(
        #{<<"/data">> => [response(Wrong)]},
        fun(Client, Fixture) ->
            {ok, WithRetries} = anthropic_client:with_options(Client, #{max_retries => 2}),
            {ok, Raw} = anthropic_client:get(WithRetries, #{path => <<"/data">>, mode => raw}),
            {error,
                {response_error, #{
                    body := Wrong,
                    metadata := #{status := 200, request_id := <<"fixture">>},
                    reason :=
                        {validation, {model_error, #{path := [<<"id">>], reason := invalid_type}}}
                }}} =
                anthropic_response:parse(Raw, #{
                    descriptor => <<"DeletedFile">>, validation => strict
                }),
            anthropic_https_fixture:assert_complete(Fixture)
        end
    ).

-doc "Exercise before_id, continuation eligibility, malformed pages and closed Client handling.".
-spec page_edges(list()) -> ok.
page_edges(_) ->
    Raw =
        <<"{\"data\":[],\"first_id\":\"first\",\"last_id\":\"last\",\"next_page\":\"next\",\"has_more\":false}">>,
    Empty = <<"{\"data\":[],\"next_page\":\"\"}">>,
    Malformed = <<"{\"data\":[],\"next_page\":42}">>,
    with_fixture(
        #{
            <<"/edges">> => lists:duplicate(5, response(Raw)) ++
                [response(Empty), response(Malformed)]
        },
        fun(Client, Fixture) ->
            Request = #{
                method => get,
                path => <<"/edges">>,
                query => [#{name => <<"before_id">>, value => <<"seed">>}]
            },
            lists:foreach(
                fun({Kind, CanNext, Key, Value}) ->
                    {ok, Page} = anthropic_client:get_api_list(Client, #{
                        kind => Kind, request => Request
                    }),
                    CanNext = anthropic_page:has_next_page(Page),
                    {ok, #{query := [#{name := Key, value := Value}]}} =
                        anthropic_page:next_page_info(Page),
                    [] = anthropic_page:items(Page)
                end,
                [
                    {cursor, false, <<"before_id">>, <<"first">>},
                    {token, false, <<"page_token">>, <<"next">>},
                    {page_cursor, true, <<"page">>, <<"next">>},
                    {bidirectional, true, <<"page">>, <<"next">>},
                    {report, false, <<"page">>, <<"next">>}
                ]
            ),
            {ok, Terminal} = anthropic_client:get_api_list(Client, #{
                kind => token, request => Request
            }),
            none = anthropic_page:next_page_info(Terminal),
            {error, {page_error, #{reason := invalid_page, metadata := #{status := 200}}}} =
                anthropic_client:get_api_list(Client, #{kind => token, request => Request}),
            {error, {page_error, #{reason := invalid_page}}} =
                anthropic_client:get_api_list(Client, #{
                    kind => token, request => Request#{mode => raw}
                }),
            ok = anthropic_client:close(Client),
            eos = anthropic_page:next(Terminal),
            {error, {page_error, #{reason := client_closed}}} =
                anthropic_client:get_api_list(Client, #{kind => token, request => Request}),
            anthropic_https_fixture:assert_complete(Fixture)
        end
    ).

-doc "Retain decoded records, invalid line bytes and confirmed cleanup in a JSONL failure.".
-spec jsonl_partial(list()) -> ok.
jsonl_partial(_) ->
    Invalid = <<34, 194, 34>>,
    with_fixture(
        #{
            <<"/lines">> => [
                response(<<"1\r\n2\rbroken\n4">>),
                response(<<"1\r\n", Invalid/binary>>),
                response(<<"1\r\n2\r3">>),
                response(<<"1\n">>)
            ]
        },
        fun(Client, Fixture) ->
            Fold = fun(Value, Acc) -> {cont, [Value | Acc]} end,
            {ok, Bad} = anthropic_client:get(Client, #{path => <<"/lines">>, mode => lazy}),
            {error,
                {jsonl_error, #{
                    line := 3,
                    reason := invalid_json,
                    cleanup := confirmed,
                    partial := #{acc := [2, 1], records_delivered := 2, bytes := <<"broken">>}
                }}} =
                anthropic_body:fold_jsonl(Bad, Fold, []),
            {ok, BadUTF8} = anthropic_client:get(Client, #{path => <<"/lines">>, mode => lazy}),
            {error,
                {jsonl_error, #{
                    reason := invalid_utf8,
                    line := 2,
                    cleanup := confirmed,
                    partial := #{acc := [1], records_delivered := 1, bytes := Invalid}
                }}} = anthropic_body:fold_jsonl(BadUTF8, Fold, []),
            {ok, Good} = anthropic_client:get(Client, #{path => <<"/lines">>, mode => lazy}),
            {ok, [3, 2, 1]} = anthropic_body:fold_jsonl(Good, Fold, []),
            {ok, Hanging} = anthropic_client:get(Client, #{
                path => <<"/lines">>, mode => lazy, limits => #{bulk_total_ms => 100}
            }),
            {error,
                {jsonl_error, #{
                    reason := timeout, cleanup := confirmed, partial := #{records_delivered := 0}
                }}} = anthropic_body:fold_jsonl(
                Hanging,
                fun(_, _) ->
                    receive
                        never -> {halt, []}
                    end
                end,
                []
            ),
            anthropic_https_fixture:assert_complete(Fixture)
        end
    ).

-doc "Keep an existing destination unchanged and allow an explicit atomic replacement.".
-spec destination_collision(list()) -> ok.
destination_collision(Config) ->
    Path = filename:join(proplists:get_value(priv_dir, Config), "entity.bin"),
    ok = file:write_file(Path, <<"before">>),
    with_fixture(
        #{<<"/file">> => [response(<<"after">>)]},
        fun(Client, Fixture) ->
            {ok, Body} = anthropic_client:get(Client, #{path => <<"/file">>, mode => lazy}),
            {error, {sink_error, #{reason := eexist, partial := #{bytes_written := 0}}}} =
                anthropic_body:write_to_file(Body, Path, #{}),
            {ok, <<"before">>} = file:read_file(Path),
            {ok, #{bytes_written := 5}} = anthropic_body:write_to_file(Body, Path, #{
                overwrite => true
            }),
            {ok, <<"after">>} = file:read_file(Path),
            anthropic_https_fixture:assert_complete(Fixture)
        end
    ).

-doc "Reject unsafe filenames before sending and never replay a completed non-rewindable producer.".
-spec multipart_no_replay(list()) -> ok.
multipart_no_replay(_) ->
    with_fixture(
        #{
            <<"/upload">> => [
                #{
                    response => #{
                        status => 503, headers => #{<<"retry-after">> => <<"0">>}, body => <<"{}">>
                    }
                }
            ]
        },
        fun(Client, Fixture) ->
            {ok, View} = anthropic_client:with_options(Client, #{max_retries => 1}),
            lists:foreach(
                fun(Filename) ->
                    Part = #{
                        name => <<"blob">>, filename => Filename, source => #{bytes => <<0, 255>>}
                    },
                    {error, {producer_error, #{phase := encode, reason := invalid_multipart}}} =
                        anthropic_client:post(View, #{
                            path => <<"/upload">>, body => #{multipart => [Part]}
                        })
                end,
                [<<".">>, <<"../fixture">>, <<"a\\b">>, <<"a\r\nb">>]
            ),
            receive
                {fixture_request, _, _} -> error(unsafe_multipart_was_sent)
            after 0 -> ok
            end,
            Count = atomics:new(1, []),
            Producer = #{
                ownership => borrowed,
                replay => never,
                size => 2,
                read => fun(_) ->
                    case atomics:add_get(Count, 1, 1) of
                        1 -> {ok, <<0, 255>>};
                        2 -> eof
                    end
                end,
                cancel => fun(_) -> ok end
            },
            Parts = [
                #{
                    name => <<"blob">>,
                    filename => <<"fixture.bin">>,
                    source => #{producer => Producer}
                }
            ],
            {error, {http_error, #{status := 503}}} = anthropic_client:post(View, #{
                path => <<"/upload">>, body => #{multipart => Parts}, mode => with_metadata
            }),
            2 = atomics:get(Count, 1),
            receive
                {fixture_request, _, #{path := <<"/upload">>}} -> ok
            after 1000 -> error(upload_not_observed)
            end,
            receive
                {fixture_request, _, _} -> error(non_rewindable_multipart_replayed)
            after 0 -> ok
            end,
            anthropic_https_fixture:assert_complete(Fixture)
        end
    ).

-doc "Retain confirmed written bytes and cancel a borrowed sink once without closing it.".
-spec borrowed_sink_partial(list()) -> ok.
borrowed_sink_partial(_) ->
    Owner = self(),
    Limits = (anthropic_body:defaults())#{chunk_bytes := 2},
    Body = anthropic_body:from_bytes(<<"abcd">>, #{status => 200, headers => []}, Limits),
    Sink = #{
        ownership => borrowed,
        write => fun
            (<<"ab">>, _) -> ok;
            (<<"cd">>, _) -> {error, fixture_write}
        end,
        cancel => fun(_) ->
            Owner ! borrowed_sink_cancelled,
            ok
        end,
        close => fun(_) ->
            Owner ! borrowed_sink_closed,
            ok
        end
    },
    {error,
        {sink_error, #{
            reason := {callback, fixture_write},
            partial := #{bytes_written := 2},
            cleanup := confirmed
        }}} = anthropic_body:write_to_sink(Body, Sink),
    receive
        borrowed_sink_cancelled -> ok
    after 0 -> error(borrowed_sink_not_cancelled)
    end,
    receive
        borrowed_sink_closed -> error(borrowed_sink_was_closed);
        borrowed_sink_cancelled -> error(borrowed_sink_cancelled_twice)
    after 0 -> ok
    end.

-doc "Send multipart bytes and a producer through the public SDK and observe repeated names.".
-spec multipart_upload(list()) -> ok.
multipart_upload(_) ->
    Self = self(),
    Counter = atomics:new(1, []),
    Producer = #{
        ownership => owned,
        replay => never,
        size => 2,
        read => fun(#{max_bytes := Max}) when Max > 0 ->
            case atomics:add_get(Counter, 1, 1) of
                1 -> {ok, <<"cd">>};
                _ -> eof
            end
        end,
        cancel => fun(_) ->
            Self ! cancelled,
            ok
        end,
        close => fun(_) ->
            Self ! closed,
            ok
        end
    },
    with_fixture(
        #{<<"/file">> => [response(<<"{}">>)]},
        fun(Client, Fixture) ->
            Parts = [
                #{name => <<"piece">>, source => #{bytes => <<"ab">>}},
                #{name => <<"piece">>, filename => <<"p.txt">>, source => #{producer => Producer}}
            ],
            {ok, #{}} = anthropic_client:post(Client, #{
                path => <<"/file">>, body => #{multipart => Parts}
            }),
            receive
                closed -> ok
            after 0 -> error(producer_not_closed)
            end,
            receive
                {fixture_request, _, #{headers := #{<<"content-type">> := Type}, body := Payload}} ->
                    <<"multipart/form-data; boundary=", Boundary/binary>> = Type,
                    [_, _, _, _] = binary:split(Payload, <<"--", Boundary/binary>>, [global]),
                    [_, _, _] = binary:split(Payload, <<"name=\"piece\"">>, [global]),
                    {_, _} = binary:match(Payload, <<"\r\n\r\nab\r\n">>),
                    {_, _} = binary:match(Payload, <<"\r\n\r\ncd\r\n">>)
            after 1000 -> error(no_upload)
            end,
            receive
                cancelled -> error(unexpected_cancel)
            after 0 -> ok
            end,
            anthropic_https_fixture:assert_complete(Fixture)
        end
    ).

-doc "Verify typed object, array and string keywords survive their combinators.".
-spec schema_combinators(list()) -> ok.
schema_combinators(_) ->
    String = #{<<"type">> => <<"string">>},
    Alternative = #{<<"anyOf">> => [String]},
    Fields = #{<<"name">> => String},
    {ok,
        #{
            <<"properties">> := Fields,
            <<"additionalProperties">> := false,
            <<"anyOf">> := [String]
        } = Object} =
        anthropic_serialization:transform_schema(Alternative#{
            <<"type">> => <<"object">>, <<"properties">> => Fields
        }),
    false = maps:is_key(<<"description">>, Object),
    {ok, #{<<"items">> := String, <<"minItems">> := 1, <<"anyOf">> := [String]}} =
        anthropic_serialization:transform_schema(Alternative#{
            <<"type">> => <<"array">>, <<"items">> => String, <<"minItems">> => 1
        }),
    {ok, #{<<"format">> := <<"date">>, <<"anyOf">> := [String]}} =
        anthropic_serialization:transform_schema(Alternative#{
            <<"type">> => <<"string">>, <<"format">> => <<"date">>
        }),
    {ok,
        #{
            <<"type">> := <<"object">>,
            <<"properties">> := #{},
            <<"additionalProperties">> := false
        } = Clean} =
        anthropic_serialization:transform_schema(#{
            <<"$defs">> => null,
            <<"$ref">> => null,
            <<"type">> => <<"object">>,
            <<"required">> => null,
            <<"description">> => null
        }),
    false = maps:is_key(<<"required">>, Clean),
    false = maps:is_key(<<"description">>, Clean),
    Reference = #{<<"$ref">> => <<"#/$defs/Node">>},
    {ok, #{
        <<"$ref">> := <<"#/$defs/Node">>,
        <<"$defs">> := #{
            <<"Node">> := #{<<"properties">> := #{<<"child">> := Reference}}
        }
    }} = anthropic_serialization:transform_schema(Reference#{
        <<"$defs">> => #{
            <<"Node">> => #{
                <<"type">> => <<"object">>, <<"properties">> => #{<<"child">> => Reference}
            }
        }
    }),
    {ok, Descriptor} = anthropic_schema:descriptor(<<"BrowserMemberName">>),
    [direction, id, shape] = lists:sort(maps:keys(Descriptor)),
    ok.

-doc "Keep the wire alias and both stable and beta nested fields, rejecting ambiguity in strict mode.".
-spec model_aliases(list()) -> ok.
model_aliases(_) ->
    Point = #{<<"type">> => <<"coordinate">>, <<"x">> => 0, <<"y">> => 8},
    Input = #{<<"from">> => Point, <<"target">> => Point},
    lists:foreach(
        fun(Id) ->
            {ok, Model} = anthropic_model:construct(Id, Input, #{validation => strict}),
            [<<"from_">>, <<"target">>] = anthropic_model:fields_set(Model),
            {ok, Input} = anthropic_model:to_map(Model, #{}),
            Collision = Input#{<<"from_">> => Point},
            {error, {model_error, #{reason := alias_collision, path := [<<"from_">>]}}} =
                anthropic_model:construct(Id, Collision, #{validation => strict}),
            {ok, Tolerant} = anthropic_model:construct(Id, Collision, #{}),
            {ok, Collision} = anthropic_model:to_map(Tolerant, #{}),
            {error, {model_error, #{reason := invalid_type, path := [<<"target">>, <<"y">>]}}} =
                anthropic_model:construct(Id, Input#{<<"target">> := Point#{<<"y">> := -1}}, #{
                    validation => strict
                })
        end,
        [<<"BrowserLeftClickDragInput">>, <<"BetaBrowserLeftClickDragInput">>]
    ),
    ErrorObject = #{type => <<"api_error">>, message => <<"fixture">>},
    {ok, ErrorModel} = anthropic_model:construct(<<"ErrorObject">>, ErrorObject, #{
        validation => strict
    }),
    {ok, #{<<"type">> := <<"api_error">>, <<"message">> := <<"fixture">>}} =
        anthropic_model:to_map(ErrorModel, #{}),
    {error, {model_error, #{reason := alias_collision, path := [<<"type">>]}}} =
        anthropic_model:construct(
            <<"ErrorObject">>, ErrorObject#{<<"type">> => <<"api_error">>}, #{validation => strict}
        ),
    ok.

-doc "Replace the pathname between wire attempts and verify both multipart payloads keep the original bytes.".
-spec multipart_file_replay(list()) -> ok.
multipart_file_replay(Config) ->
    Path = filename:join(proplists:get_value(priv_dir, Config), "upload.bin"),
    ok = file:write_file(Path, <<"original-a">>),
    Hook = fun
        (#{retries_taken := 1} = Request, Next) ->
            ok = file:delete(Path),
            ok = file:write_file(Path, <<"replaced-b">>),
            Next(Request);
        (Request, Next) ->
            Next(Request)
    end,
    Retry = #{response => #{status => 500, headers => #{}, body => <<"{}">>}},
    with_fixture(#{<<"/replay">> => [Retry, response(<<"{}">>)]}, fun(Client, Fixture) ->
        {ok, View} = anthropic_client:with_options(Client, #{max_retries => 1, middleware => [Hook]}),
        {ok, #{}} = anthropic_client:post(View, #{
            path => <<"/replay">>,
            body => #{multipart => [#{name => <<"file">>, source => #{file => Path}}]}
        }),
        First = uploaded_payload(),
        First = uploaded_payload(),
        {_, _} = binary:match(First, <<"original-a">>),
        nomatch = binary:match(First, <<"replaced-b">>),
        anthropic_https_fixture:assert_complete(Fixture)
    end).

-doc "Read a multipart body actually received by the fixture.".
-spec uploaded_payload() -> binary().
uploaded_payload() ->
    receive
        {fixture_request, _, #{body := Bytes}} -> Bytes
    after 1000 -> error(upload_capture_missing)
    end.

-doc "Kill an owner while a sink is writing and verify callback termination and one release.".
-spec sink_owner_death(list()) -> ok.
sink_owner_death(Config) ->
    Test = self(),
    {Owner, Monitor} = spawn_monitor(fun() ->
        Body = anthropic_body:from_bytes(
            <<"fixture">>, #{status => 200, headers => []}, anthropic_body:defaults()
        ),
        anthropic_body:write_to_sink(Body, #{
            ownership => owned,
            write => fun(_, _) ->
                Test ! {writing, self()},
                receive
                    continue -> ok
                end
            end,
            cancel => fun(_) ->
                Test ! cancelled,
                ok
            end,
            close => fun(_) ->
                Test ! closed,
                ok
            end
        })
    end),
    receive
        {writing, Worker} ->
            WorkerMonitor = monitor(process, Worker),
            exit(Owner, kill),
            receive
                {'DOWN', Monitor, process, Owner, killed} -> ok
            after 2000 -> error(owner_alive)
            end,
            receive
                {'DOWN', WorkerMonitor, process, Worker, _} -> ok
            after 2000 -> error(writer_alive)
            end,
            receive
                cancelled -> ok
            after 2000 -> error(no_sink_cancel)
            end,
            receive
                closed -> ok
            after 2000 -> error(no_sink_close)
            end,
            receive
                cancelled -> error(repeated_cancel);
                closed -> error(repeated_close)
            after 0 -> ok
            end
    after 2000 -> error(no_sink_write)
    end,
    file_owner_death(Config).

-doc "Confirm the temporary-file owner's DOWN and verify no destination or sibling remains.".
-spec file_owner_death(list()) -> ok.
file_owner_death(Config) ->
    Dir = filename:join(proplists:get_value(priv_dir, Config), "owner-death"),
    Destination = filename:join(Dir, "destination"),
    ok = filelib:ensure_dir(Destination),
    _ = erlang:trace_pattern({file, write, 2}, true, [local]),
    {Owner, Monitor} = spawn_monitor(fun() ->
        receive
            start -> ok
        end,
        Body = anthropic_body:from_bytes(
            binary:copy(<<42>>, 16777216),
            #{status => 200, headers => []},
            anthropic_body:defaults()
        ),
        anthropic_body:write_to_file(Body, Destination, #{})
    end),
    try
        1 = erlang:trace(Owner, true, [call, procs]),
        Owner ! start,
        receive
            {trace, Owner, spawn, Guard, _} ->
                GuardMonitor = monitor(process, Guard),
                receive
                    {trace, Owner, call, {file, write, _}} -> exit(Owner, kill)
                after 2000 -> error(no_file_write)
                end,
                receive
                    {'DOWN', Monitor, process, Owner, killed} -> ok
                after 2000 -> error(owner_alive)
                end,
                receive
                    {'DOWN', GuardMonitor, process, Guard, {cleanup, confirmed}} -> ok
                after 2000 -> error(no_file_cleanup)
                end,
                {ok, []} = file:list_dir(Dir),
                ok
        after 2000 -> error(no_file_guard)
        end
    after
        _ = erlang:trace_pattern({file, write, 2}, false, [local])
    end.

-doc "Observe raw bytes and a lazy Body's partial, stale and terminal reads.".
-spec body_modes(list()) -> ok.
body_modes(_) ->
    Bytes = <<"{\"value\": 42}">>,
    with_fixture(
        #{<<"/data">> => [response(Bytes), response(Bytes), response(Bytes)]},
        fun(Client, Fixture) ->
            {ok, Raw} = anthropic_client:get(Client, #{path => <<"/data">>, mode => raw}),
            Bytes = anthropic_response:body(Raw),
            #{status := 200, protocol := http} = anthropic_response:metadata(Raw),
            {ok, #{<<"value">> := 42}, Cached} = anthropic_response:parse(Raw, json),
            {ok, #{<<"value">> := 42}, Cached} = anthropic_response:parse(Cached, json),
            {ok, Handle} = anthropic_client:get(Client, #{path => <<"/data">>, mode => lazy}),
            #{status := 200, protocol := http} = anthropic_body:metadata(Handle),
            {ok, <<"{">>, Next} = anthropic_body:read(Handle, 1),
            {error, {body_error, #{reason := stale_body}}} = anthropic_body:read(Handle, 1),
            {error, {body_error, #{reason := body_consumed}}} = anthropic_body:buffer(Next),
            {ok, Tail, Last} = anthropic_body:read(Next, default),
            Bytes = <<"{", Tail/binary>>,
            eof = anthropic_body:read(Last, default),
            eof = anthropic_body:read(Last, default),
            ok = anthropic_body:close(Last),
            {ok, Open} = anthropic_client:get(Client, #{path => <<"/data">>, mode => lazy}),
            ok = anthropic_body:close(Open),
            ok = anthropic_body:close(Open),
            anthropic_https_fixture:assert_complete(Fixture)
        end
    ).

-doc "Verify immutable parsing, observed IDs, binary errors and a disabled response cache.".
-spec response_parse_limits(list()) -> ok.
response_parse_limits(_) ->
    Text = <<"\"Київ\""/utf8>>,
    InvalidUtf8 = <<255, 128>>,
    Good = #{
        response => #{
            status => 200,
            headers => #{
                <<"content-type">> => <<"application/json">>,
                <<"request-id">> => <<"raw-fixture">>,
                <<"anthropic-workspace-id">> => <<"workspace-fixture">>
            },
            body => Text
        }
    },
    with_fixture(
        #{<<"/text">> => [Good], <<"/invalid">> => [response(InvalidUtf8)]},
        fun(Client, Fixture) ->
            {ok, Raw} = anthropic_client:get(Client, #{
                path => <<"/text">>, mode => raw, limits => #{max_cache_bytes => 0}
            }),
            #{
                request_id := <<"raw-fixture">>,
                workspace_id := <<"workspace-fixture">>,
                protocol := http
            } =
                anthropic_response:metadata(Raw),
            {ok, <<"Київ"/utf8>>, Raw} = anthropic_response:parse(Raw, json),
            {ok, Text, Raw} = anthropic_response:parse(Raw, text),
            {ok, Open} = anthropic_client:get(Client, #{path => <<"/invalid">>, mode => lazy}),
            {ok, Buffered} = anthropic_body:buffer(Open),
            {error, {response_error, #{reason := invalid_utf8, body := InvalidUtf8}}} =
                anthropic_response:parse(Buffered, text),
            {error, {response_error, #{reason := invalid_json, body := InvalidUtf8}}} =
                anthropic_response:parse(Buffered, json),
            {ok, InvalidUtf8, _} = anthropic_response:parse(Buffered, bytes),
            eof = anthropic_body:read(Open, default),
            anthropic_https_fixture:assert_complete(Fixture)
        end
    ).

-doc "Exercise independently selected next-page information and traversal eligibility for all five policies.".
-spec page_policies(list()) -> ok.
page_policies(_) ->
    Raw =
        <<"{\"data\":[],\"has_more\":false,\"first_id\":\"first\",\"last_id\":\"last\",\"next_page\":\"token\"}">>,
    with_fixture(
        #{<<"/page">> => lists:duplicate(5, response(Raw))},
        fun(Client, Fixture) ->
            Cases = [
                {cursor, <<"before_id">>, <<"first">>, false},
                {token, <<"page_token">>, <<"token">>, false},
                {page_cursor, <<"page">>, <<"token">>, true},
                {bidirectional, <<"page">>, <<"token">>, true},
                {report, <<"page">>, <<"token">>, false}
            ],
            lists:foreach(
                fun({Kind, Param, Token, HasNext}) ->
                    {ok, Page} = anthropic_client:get_api_list(Client, #{
                        kind => Kind,
                        request => #{method => get, path => <<"/page?before_id=old">>}
                    }),
                    HasNext = anthropic_page:has_next_page(Page),
                    {ok, #{query := [#{name := Param, value := Token}]}} = anthropic_page:next_page_info(
                        Page
                    )
                end,
                Cases
            ),
            anthropic_https_fixture:assert_complete(Fixture)
        end
    ).

-doc "Follow a real query continuation for every pinned page policy and verify terminal no-send.".
-spec page_all_continuations(list()) -> ok.
page_all_continuations(_) ->
    Cases = [
        {cursor, <<"after_id">>},
        {token, <<"page_token">>},
        {page_cursor, <<"page">>},
        {bidirectional, <<"page">>},
        {report, <<"page">>}
    ],
    First = response(<<"{\"data\":[1],\"last_id\":\"next\",\"next_page\":\"next\"}">>),
    Last = response(<<"{\"data\":[2],\"has_more\":false}">>),
    Routes = maps:from_list([
        {page_case_path(Kind), [
            First#{expect => #{query => <<"tag=keep">>}},
            Last#{expect => #{query => <<"tag=keep&", Param/binary, "=next">>}}
        ]}
     || {Kind, Param} <- Cases
    ]),
    with_fixture(Routes, fun(Client, Fixture) ->
        lists:foreach(
            fun({Kind, Param}) ->
                Path = page_case_path(Kind),
                {ok, Page} = anthropic_client:get_api_list(Client, #{
                    kind => Kind, request => #{method => get, path => <<Path/binary, "?tag=keep">>}
                }),
                [1] = anthropic_page:items(Page),
                true = anthropic_page:has_next_page(Page),
                {ok, #{query := [#{name := Param, value := <<"next">>}]}} =
                    anthropic_page:next_page_info(Page),
                {ok, Next} = anthropic_page:next(Page),
                [2] = anthropic_page:items(Next),
                false = anthropic_page:has_next_page(Next),
                eos = anthropic_page:next(Next)
            end,
            Cases
        ),
        anthropic_https_fixture:assert_complete(Fixture)
    end).

-doc "Provide independent fixture request counters for each page strategy.".
-spec page_case_path(anthropic_page:kind()) -> binary().
page_case_path(Kind) ->
    <<"/page-", (atom_to_binary(Kind))/binary>>.

-doc "Repeat a next request explicitly and stop a fold without any extra terminal request.".
-spec page_fold(list()) -> ok.
page_fold(_) ->
    First = response(<<"{\"data\":[1],\"last_id\":\"a\"}">>),
    Next = (response(<<"{\"data\":[2],\"has_more\":false}">>))#{
        expect => #{query => <<"after_id=a">>}
    },
    Cycle = (response(<<"{\"data\":[2],\"last_id\":\"a\"}">>))#{
        expect => #{query => <<"after_id=a">>}
    },
    with_fixture(
        #{<<"/page">> => [First, Next, Next, Next], <<"/cycle">> => [First, Cycle]},
        fun(Client, Fixture) ->
            {ok, Page} = anthropic_client:get_api_list(Client, #{
                kind => cursor,
                request => #{method => get, path => <<"/page">>}
            }),
            {ok, One} = anthropic_page:next(Page),
            {ok, Two} = anthropic_page:next(Page),
            [2] = anthropic_page:items(One),
            [2] = anthropic_page:items(Two),
            eos = anthropic_page:next(One),
            Fold = fun(P, Acc) -> {cont, Acc ++ anthropic_page:items(P)} end,
            {ok, [1, 2]} = anthropic_page:fold_pages(
                Page,
                #{'fun' => Fold, acc => []},
                #{max_pages => 1001, max_items => 100001}
            ),
            {ok, Cyclic} = anthropic_client:get_api_list(Client, #{
                kind => cursor, request => #{method => get, path => <<"/cycle">>}
            }),
            {error,
                {page_fold_error, #{
                    reason := {page_error, #{reason := page_limit}}, pages := 1, items := 1
                }}} = anthropic_page:fold_pages(Cyclic, #{'fun' => Fold, acc => []}, #{
                max_pages => 1
            }),
            {error,
                {page_fold_error, #{
                    reason := {page_error, #{reason := cycle}},
                    pages := 2,
                    items := 2,
                    acc := [1, 2]
                }}} = anthropic_page:fold_pages(Cyclic, #{'fun' => Fold, acc => []}, #{}),
            anthropic_https_fixture:assert_complete(Fixture)
        end
    ).

-doc "Build a controlled JSON response preserving a request ID marker.".
-spec response(<<_:16, _:_*8>>) ->
    #{
        response := #{
            status := 200,
            headers := #{<<_:80, _:_*16>> => <<_:56, _:_*72>>},
            body := <<_:16, _:_*8>>
        }
    }.
response(Bytes) ->
    #{
        response => #{
            status => 200,
            headers => #{
                <<"content-type">> => <<"application/json">>,
                <<"request-id">> => <<"fixture">>
            },
            body => Bytes
        }
    }.

-doc "Use the shared native Cowboy fixture with fake credentials and confirm shutdown in after.".
-spec with_fixture(map(), fun((anthropic_client:client(), map()) -> ok)) -> ok.
with_fixture(Routes, Run) ->
    with_fixture(Routes, #{}, Run).

-doc "Configure shared client limits for a loopback fixture and close both owners on exit.".
-spec with_fixture(map(), anthropic_client:opts(), fun((anthropic_client:client(), map()) -> ok)) ->
    ok.
with_fixture(Routes, Options, Run) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true, routes => Routes, observer => self()
    }),
    try
        {ok, Client} = anthropic_client:new(Options#{
            base_url => binary_to_list(maps:get(url, Fixture)),
            api_key => "fixture",
            max_retries => 0
        }),
        try
            Run(Client, Fixture)
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.

-doc "Preserve pinned extra_json format precedence and report the original mixed-content failure index.".
-spec resource_structured_output(list()) -> ok.
resource_structured_output(_) ->
    Earlier = #{<<"type">> => <<"text">>, <<"text">> => <<"\"navigate\"">>},
    Final = Earlier#{<<"text">> := <<"\"invalid\"">>},
    Message = #{
        <<"content">> => [
            #{<<"type">> => <<"tool_use">>}, Earlier, #{<<"type">> => <<"thinking">>}, Final
        ]
    },
    Override = #{<<"format">> => #{<<"type">> => <<"json_schema">>, <<"schema">> => #{}}},
    Options = #{
        output_format => #{descriptor => <<"BrowserMemberName">>},
        extra_json => #{<<"output_config">> => Override}
    },
    with_fixture(
        #{<<"/v1/messages">> => [response(iolist_to_binary(json:encode(Message)))]},
        fun(Client, Fixture) ->
            {error,
                {structured_output_error, #{
                    index := 3,
                    cleanup := confirmed,
                    partial := #{
                        message := Message,
                        parsed_output := [#{index := 1, value := <<"navigate">>}]
                    }
                }}} = anthropic_client_messages:parse(
                Client,
                #{
                    model => <<"fixture">>,
                    messages => [],
                    max_tokens => 16,
                    output_config => #{effort => <<"low">>}
                },
                Options
            ),
            #{<<"output_config">> := Override, <<"max_tokens">> := 16} = json:decode(
                uploaded_payload()
            ),
            anthropic_https_fixture:assert_complete(Fixture)
        end
    ).

-doc "Check the explicit-null late error, observed metadata and invalid options before I/O.".
-spec resource_stream_format(list()) -> ok.
resource_stream_format(Config) ->
    Frames = [
        #{type => <<"message_start">>, message => #{content => []}},
        #{
            type => <<"content_block_start">>,
            index => 0,
            content_block => #{type => <<"text">>, text => <<"42">>}
        },
        #{type => <<"content_block_stop">>, index => 0},
        #{type => <<"message_stop">>}
    ],
    Bytes = iolist_to_binary([[<<"data: ">>, json:encode(Frame), <<"\n\n">>] || Frame <- Frames]),
    SSE = #{
        response => #{
            status => 200,
            body => Bytes,
            headers => #{
                <<"content-type">> => <<"text/event-stream">>,
                <<"request-id">> => <<"stream-observed">>,
                <<"anthropic-workspace-id">> => <<"stream-workspace">>
            }
        }
    },
    ParsedFrames = lists:map(
        fun
            (#{content_block := Block} = Frame) ->
                Frame#{content_block := Block#{text := <<"\"navigate\"">>}};
            (Frame) ->
                Frame
        end,
        Frames
    ),
    ParsedBytes = iolist_to_binary([
        [<<"data: ">>, json:encode(Frame), <<"\n\n">>]
     || Frame <- ParsedFrames
    ]),
    ParsedSSE = #{response := SSEResponse} = SSE,
    Formatted = ParsedSSE#{response := SSEResponse#{body := ParsedBytes}},
    Unmarked = SSE#{
        response := SSEResponse#{
            headers := #{
                <<"content-type">> => <<"text/event-stream">>
            }
        }
    },
    Params = #{model => <<"fixture">>, max_tokens => 16, messages => []},
    InvalidLimit = proplists:get_value(invalid_snapshot_limit, Config, -1),
    with_fixture(#{<<"/v1/messages">> => [SSE, Unmarked, Formatted, response(<<"{}">>)]}, fun(
        Client, Fixture
    ) ->
        {error, {invalid_option, snapshot_limits}} = anthropic_client_messages:stream(
            Client, Params, #{snapshot_limits => #{max_parse_bytes => InvalidLimit}}
        ),
        {ok, NullStream} = anthropic_client_messages:stream(Client, Params, #{output_format => null}),
        #{
            status := 200,
            request_id := <<"stream-observed">>,
            workspace_id := <<"stream-workspace">>
        } =
            anthropic_message_stream:metadata(NullStream),
        LateError =
            {error,
                {structured_output_error, #{
                    index := 0,
                    reason := null_expected,
                    cleanup := confirmed,
                    partial := #{parsed_output := []}
                }}} =
            anthropic_message_stream:get_final_parsed_message(NullStream),
        LateError = anthropic_message_stream:get_final_parsed_message(NullStream),
        ok = anthropic_message_stream:close(NullStream),
        {ok, PlainStream} = anthropic_client_messages:stream(Client, Params, #{}),
        UnmarkedMetadata = anthropic_message_stream:metadata(PlainStream),
        false = maps:is_key(request_id, UnmarkedMetadata),
        false = maps:is_key(workspace_id, UnmarkedMetadata),
        {ok, #{parsed_output := [], message := #{<<"content">> := [#{<<"text">> := <<"42">>}]}}} =
            anthropic_message_stream:get_final_parsed_message(PlainStream),
        ok = anthropic_message_stream:until_done(PlainStream),
        {ok, <<"42">>} = anthropic_message_stream:get_final_text(PlainStream),
        ok = anthropic_message_stream:close(PlainStream),
        {ok, Structured} = anthropic_client_messages:stream(
            Client, Params, #{output_format => #{descriptor => <<"BrowserMemberName">>}}
        ),
        assert_structured_stop(Structured),
        ok = anthropic_message_stream:close(Structured),
        {error, {invalid_content_type, _}} = anthropic_client_messages:create(
            Client, Params#{stream => true}, #{extra_json => #{<<"stream">> => false}}
        ),
        _ = uploaded_payload(),
        _ = uploaded_payload(),
        _ = uploaded_payload(),
        #{<<"stream">> := false} = json:decode(uploaded_payload()),
        anthropic_https_fixture:assert_complete(Fixture)
    end).

-doc "Assert typed stop projections independently of the original binary-key wire message.".
-spec assert_structured_stop(anthropic_message_stream:stream()) -> ok.
assert_structured_stop(Stream) ->
    case anthropic_message_stream:next(Stream) of
        {ok,
            #{
                type := message_stop,
                parsed_output := [#{index := 0, value := <<"navigate">>}],
                message := #{<<"content">> := [#{<<"text">> := <<"\"navigate\"">>} = Block]}
            },
            Next} ->
            false = maps:is_key(<<"parsed_output">>, Block),
            ok = anthropic_message_stream:until_done(Next);
        {ok, _, Next} ->
            assert_structured_stop(Next);
        Other ->
            ct:fail({expected_structured_message_stop, Other})
    end.

-doc "Encode tagged inline bytes and Unicode-path files, preserving ready base64 and charging padding.".
-spec resource_inline_sources(list()) -> ok.
resource_inline_sources(Config) ->
    Path = filename:join(proplists:get_value(priv_dir, Config), "fixture-inline-é.bin"),
    ok = file:write_file(Path, <<0, 255, 120>>),
    Source = fun(Data) -> #{type => <<"base64">>, data => Data} end,
    Input = [Source(#{file => Path}), Source(#{bytes => <<0>>}), Source(<<"YQ==">>)],
    Params = #{model => <<"fixture">>, messages => [#{role => <<"user">>, content => Input}]},
    try
        with_fixture(
            #{
                <<"/v1/messages/count_tokens">> => lists:duplicate(
                    2, response(<<"{\"input_tokens\":3}">>)
                )
            },
            fun(Client, Fixture) ->
                {error,
                    {body_preparation_error, #{
                        budget := max_source_base64_bytes, cleanup := confirmed
                    }}} =
                    anthropic_client_messages:count_tokens(
                        Client, Params, #{inline_source_limits => #{max_source_base64_bytes => 3}}
                    ),
                {error,
                    {body_preparation_error, #{
                        budget := max_total_raw_bytes, raw_bytes := 3, cleanup := confirmed
                    }}} =
                    anthropic_client_messages:count_tokens(
                        Client, Params, #{inline_source_limits => #{max_total_raw_bytes => 3}}
                    ),
                {error,
                    {body_preparation_error, #{
                        budget := max_total_base64_bytes,
                        path := [<<"messages">>, 0, <<"content">>, 1, <<"data">>],
                        cleanup := confirmed
                    }}} =
                    anthropic_client_messages:count_tokens(
                        Client,
                        Params,
                        #{inline_source_limits => #{max_total_base64_bytes => 7}}
                    ),
                {ok, #{<<"input_tokens">> := 3}} = anthropic_client_messages:count_tokens(
                    Client,
                    Params,
                    #{inline_source_limits => #{max_total_base64_bytes => 8}}
                ),
                #{
                    <<"messages">> := [
                        #{
                            <<"content">> := [
                                #{<<"data">> := <<"AP94">>},
                                #{<<"data">> := <<"AA==">>},
                                #{<<"data">> := <<"YQ==">>}
                            ]
                        }
                    ]
                } = json:decode(uploaded_payload()),
                Missing = Params#{
                    messages := [
                        #{role => <<"user">>, content => [Source(#{file => Path ++ ".missing"})]}
                    ]
                },
                {error, {body_preparation_error, #{reason := {io, enoent}, cleanup := confirmed}}} =
                    anthropic_client_messages:count_tokens(Client, Missing),
                Zero = #{
                    max_source_raw_bytes => 0,
                    max_source_base64_bytes => 0,
                    max_total_raw_bytes => 0,
                    max_total_base64_bytes => 0
                },
                Expected = [
                    #{
                        <<"role">> => <<"user">>,
                        <<"content">> => [
                            #{<<"type">> => <<"base64">>, <<"data">> => <<"YQ==">>}
                        ]
                    }
                ],
                {ok, #{<<"input_tokens">> := 3}} = anthropic_client_messages:count_tokens(
                    Client, Missing, #{
                        extra_json => #{<<"messages">> => Expected}, inline_source_limits => Zero
                    }
                ),
                #{<<"messages">> := Expected} = json:decode(uploaded_payload()),
                anthropic_https_fixture:assert_complete(Fixture)
            end
        )
    after
        ok = file:delete(Path)
    end.

-doc "Traverse the resource Page and consume lazy results from the download response only.".
-spec batch_representations(list()) -> ok.
batch_representations(_) ->
    Batch = <<"{\"id\":\"b\",\"results_url\":\"/v1/messages/batches/b/results\"}">>,
    Download = #{
        response => #{
            status => 200,
            headers => #{<<"request-id">> => <<"download">>},
            body => <<"{\"custom_id\":\"item\"}\n">>
        }
    },
    with_fixture(
        #{
            <<"/v1/messages/batches">> => [
                response(<<"{\"data\":[{}],\"last_id\":\"b\"}">>),
                (response(<<"{\"data\":[],\"has_more\":false}">>))#{
                    expect => #{query => <<"after_id=b">>}
                }
            ],
            <<"/v1/messages/batches/b">> => [
                (response(Batch))#{expect => #{query => <<>>}}
            ],
            <<"/v1/messages/batches/b/results">> => [
                Download#{
                    expect => #{
                        query => <<"probe=yes">>, headers => #{<<"accept">> => <<"fixture/type">>}
                    }
                }
            ]
        },
        fun(Client, Fixture) ->
            {ok, Page} = anthropic_client_messages_batches:list(Client, #{}, #{mode => page}),
            {ok, Last} = anthropic_page:next(Page),
            eos = anthropic_page:next(Last),
            {ok, Body} = anthropic_client_messages_batches:results(Client, <<"b">>, #{
                mode => lazy,
                query => [#{name => <<"probe">>, value => <<"yes">>}],
                headers => [#{name => <<"Accept">>, value => <<"fixture/type">>}]
            }),
            #{request_id := <<"download">>} = anthropic_body:metadata(Body),
            {ok, [<<"item">>]} = anthropic_body:fold_jsonl(
                Body,
                fun(#{<<"custom_id">> := Id}, Acc) -> {cont, [Id | Acc]} end,
                []
            ),
            ok = anthropic_body:close(Body),
            {error, {invalid_option, mode}} =
                call_untyped(anthropic_client_messages_batches, results, [
                    Client, <<"b">>, #{mode => page}
                ]),
            ok = anthropic_client:close(Client),
            eos = anthropic_page:next(Last),
            {error, {page_error, #{reason := client_closed}}} =
                anthropic_client_messages_batches:list(Client, #{}, #{mode => page}),
            anthropic_https_fixture:assert_complete(Fixture)
        end
    ).

-doc "Traverse Batches before_id with the same options, exercising repeat, malformed and closed pages.".
-spec batch_page_continuations(list()) -> ok.
batch_page_continuations(_) ->
    Scope = #{<<"x-page-scope">> => <<"preserved">>},
    PageRequest = fun(Query, Response) ->
        (response(Response))#{expect => #{query => Query, headers => Scope}}
    end,
    Path = <<"/v1/messages/batches">>,
    First = <<"{\"data\":[{\"id\":\"b\"}],\"first_id\":\"b\",\"has_more\":true}">>,
    Last = <<"{\"data\":[{\"id\":\"a\"}],\"has_more\":false}">>,
    Invalid = <<"{\"data\":[{}],\"first_id\":123,\"has_more\":true}">>,
    Routes = #{
        Path => [
            PageRequest(<<"before_id=c&limit=2">>, First),
            PageRequest(<<"limit=2&before_id=b">>, Last),
            PageRequest(<<"limit=2&before_id=b">>, Last),
            PageRequest(<<"before_id=a">>, Invalid)
        ]
    },
    with_fixture(Routes, fun(Client, Fixture) ->
        {ok, View} = anthropic_client:copy(Client, #{}),
        Options = #{
            mode => page, headers => [#{name => <<"x-page-scope">>, value => <<"preserved">>}]
        },
        {ok, Page} = anthropic_client_messages_batches:list(
            View, #{before_id => <<"c">>, limit => 2}, Options
        ),
        #{request_id := <<"fixture">>} = anthropic_page:metadata(Page),
        {ok, Terminal} = anthropic_page:next(Page),
        {ok, Repeated} = anthropic_page:next(Page),
        [#{<<"id">> := <<"a">>}] = anthropic_page:items(Terminal),
        [#{<<"id">> := <<"a">>}] = anthropic_page:items(Repeated),
        eos = anthropic_page:next(Terminal),
        {error, {page_error, #{reason := invalid_page, metadata := #{status := 200}}}} =
            anthropic_client_messages_batches:list(View, #{before_id => <<"a">>}, Options),
        ok = anthropic_client:close(View),
        {error, {page_error, #{reason := client_closed}}} = anthropic_page:next(Page),
        anthropic_https_fixture:assert_complete(Fixture)
    end).

-doc "Prove that a Batches download owner death releases the only request slot.".
-spec batch_results_owner_death(list()) -> ok.
batch_results_owner_death(_) ->
    Path = <<"/v1/messages/batches/b">>,
    Download = <<Path/binary, "/results">>,
    Batch = iolist_to_binary(json:encode(#{id => <<"b">>, results_url => Download})),
    Line = <<"{\"custom_id\":\"item\"}\n">>,
    Routes = #{
        Path => [response(Batch), response(Batch), response(Batch), response(Batch)],
        Download => [
            response(binary:copy(Line, 32768)),
            response(<<Line/binary, "broken\n">>),
            response(Line)
        ]
    },
    Limits = #{max_requests => 1, max_connections => 1, pool_wait => true, max_waiters => 1},
    with_fixture(Routes, #{transport_limits => Limits}, fun(Client, Fixture) ->
        Parent = self(),
        {Owner, Monitor} = spawn_monitor(fun() ->
            {ok, Body} = anthropic_client_messages_batches:results(Client, <<"b">>, #{mode => lazy}),
            #{request_id := <<"fixture">>} = anthropic_body:metadata(Body),
            Parent ! {batch_body_ready, self()},
            receive
                stop -> ok
            end
        end),
        try
            receive
                {batch_body_ready, Owner} -> ok;
                {'DOWN', Monitor, process, Owner, Reason} -> ct:fail({body_open_failed, Reason})
            after 2000 -> ct:fail(body_handoff_timeout)
            end
        after
            exit(Owner, kill)
        end,
        receive
            {'DOWN', Monitor, process, Owner, killed} -> ok
        after 2000 -> ct:fail(owner_still_alive)
        end,
        {ok, #{<<"id">> := <<"b">>}} =
            anthropic_client_messages_batches:retrieve(Client, <<"b">>, #{
                timeout => #{total_ms => 2000}
            }),
        {ok, Bad} = anthropic_client_messages_batches:results(Client, <<"b">>, #{mode => lazy}),
        Fold = fun(#{<<"custom_id">> := Id}, Acc) -> {cont, [Id | Acc]} end,
        {error,
            {jsonl_error, #{
                reason := invalid_json,
                line := 2,
                cleanup := confirmed,
                partial := #{acc := [<<"item">>], records_delivered := 1, bytes := <<"broken">>}
            }}} = anthropic_body:fold_jsonl(Bad, Fold, []),
        {ok, Good} = anthropic_client_messages_batches:results(Client, <<"b">>, #{mode => lazy}),
        {ok, [<<"item">>]} = anthropic_body:fold_jsonl(Good, Fold, []),
        ok = anthropic_body:close(Good),
        anthropic_https_fixture:assert_complete(Fixture)
    end).

-doc "Verify that retries reuse prepared inline bytes and that per-source and inherited limits apply.".
-spec resource_inline_retry(list()) -> ok.
resource_inline_retry(Config) ->
    Path = filename:join(proplists:get_value(priv_dir, Config), "retry-inline.bin"),
    ok = file:write_file(Path, <<"before">>),
    Hook = fun
        (#{retries_taken := 1} = Request, Next) ->
            ok = file:delete(Path),
            ok = file:write_file(Path, <<"after">>),
            Next(Request);
        (Request, Next) ->
            Next(Request)
    end,
    Params = #{
        model => <<"fixture">>,
        messages => [
            #{
                role => <<"user">>,
                content => [
                    #{
                        type => <<"document">>,
                        source => #{type => <<"base64">>, data => #{file => Path}}
                    }
                ]
            }
        ]
    },
    Retry = #{response => #{status => 500, headers => #{}, body => <<"{}">>}},
    try
        with_fixture(
            #{<<"/v1/messages/count_tokens">> => [Retry, response(<<"{\"input_tokens\":1}">>)]},
            fun(Client, Fixture) ->
                {ok, View} = anthropic_client:with_options(Client, #{
                    max_retries => 1,
                    middleware => [Hook],
                    inline_source_limits => #{max_source_raw_bytes => 6}
                }),
                {error, {body_preparation_error, #{budget := max_source_raw_bytes}}} =
                    anthropic_client_messages:count_tokens(
                        View,
                        Params,
                        #{inline_source_limits => #{max_source_raw_bytes => 5}}
                    ),
                {error, timeout} = anthropic_client_messages:count_tokens(View, Params, #{
                    timeout => #{total_ms => 0}
                }),
                {ok, #{<<"input_tokens">> := 1}} = anthropic_client_messages:count_tokens(
                    View,
                    Params,
                    #{inline_source_limits => #{max_source_raw_bytes => undefined}}
                ),
                First = uploaded_payload(),
                First = uploaded_payload(),
                #{
                    <<"messages">> := [
                        #{
                            <<"content">> := [
                                #{<<"source">> := #{<<"data">> := <<"YmVmb3Jl">>}}
                            ]
                        }
                    ]
                } = json:decode(First),
                anthropic_https_fixture:assert_complete(Fixture)
            end
        )
    after
        ok = file:delete(Path)
    end.

-doc "Use strict serializer through the public Messages consumer with named options and body presence.".
-spec strict_messages_consumer(list()) -> ok.
strict_messages_consumer(_) ->
    Model = <<"claude-mythos-preview">>,
    Message = #{
        model => Model,
        messages => [#{role => <<"user">>, content => <<"fixture">>}],
        max_tokens => 16,
        speed => null,
        system => omit,
        thinking => #{type => <<"enabled">>, budget_tokens => 1024}
    },
    Options = #{validation => strict, workspace_id => <<"ws_fixture">>},
    Owner = self(),
    ok = logger:add_handler(anthropic_resource_warning_capture, ?MODULE, #{
        config => #{owner => Owner}, level => warning
    }),
    Sse = #{
        response => #{
            status => 200,
            headers => #{<<"content-type">> => <<"text/event-stream">>},
            body => <<"data: {\"type\":\"message_stop\"}\n\n">>
        }
    },
    try
        Buffered = response(<<"{\"id\":\"msg_strict_buffered\",\"type\":\"message\"}">>),
        with_fixture(#{<<"/v1/messages">> => [response(<<"{}">>), Buffered, Sse]}, fun(
            Client, Fixture
        ) ->
            {error, {model_error, #{reason := null_not_allowed, path := [<<"max_tokens">>]}}} =
                call_untyped(anthropic_client_messages, create, [
                    Client, Message#{max_tokens := null}, Options
                ]),
            {ok, #{}} = anthropic_client_messages:create(Client, Message, Options),
            #{<<"speed">> := null, <<"max_tokens">> := 16} =
                Payload = json:decode(uploaded_payload()),
            false = maps:is_key(<<"workspace_id">>, Payload),
            false = maps:is_key(<<"system">>, Payload),
            false = maps:is_key(<<"stream">>, Payload),
            assert_warning(anthropic_model_deprecated),
            assert_warning(anthropic_thinking_adaptive_recommended),
            receive
                {stage4_warning, Event, Model} -> ct:fail({duplicate_model_warning, Event})
            after 0 -> ok
            end,
            {ok, #{<<"id">> := <<"msg_strict_buffered">>, <<"type">> := <<"message">>}} =
                anthropic_client_messages:create(
                    Client, Message#{model := <<"fixture">>, stream => false}, Options
                ),
            #{<<"stream">> := false, <<"speed">> := null} = json:decode(uploaded_payload()),
            {ok, Stream} = anthropic_client_messages:create(
                Client, Message#{model := <<"fixture">>, stream => true}, Options
            ),
            {ok, #{<<"type">> := <<"message_stop">>}, Next} = anthropic_stream:next(Stream),
            eos = anthropic_stream:next(Next),
            ok = anthropic_stream:close(Next),
            #{<<"stream">> := true, <<"speed">> := null} = json:decode(uploaded_payload()),
            anthropic_https_fixture:assert_complete(Fixture)
        end)
    after
        ok = logger:remove_handler(anthropic_resource_warning_capture)
    end.

-doc "Exercise runtime validation as an untyped caller passing arguments outside the public spec.".
-spec call_untyped(
    anthropic_client_messages | anthropic_client_messages_batches, create | results, [term(), ...]
) -> term().
call_untyped(Module, Function, Arguments) ->
    apply(Module, Function, Arguments).

-doc "Forward only the two structured warning events emitted by the resource under test.".
-spec log(logger:log_event(), #{config := #{owner := pid()}}) -> ok.
log(#{msg := {report, #{event := Event, model := Model}}}, #{config := #{owner := Owner}}) when
    Event =:= anthropic_model_deprecated; Event =:= anthropic_thinking_adaptive_recommended
->
    Owner ! {stage4_warning, Event, Model},
    ok;
log(_, _) ->
    ok.

-doc "Match the first warning of the requested kind within a bounded test wait.".
-spec assert_warning(anthropic_model_deprecated | anthropic_thinking_adaptive_recommended) -> ok.
assert_warning(Event) ->
    receive
        {stage4_warning, Event, <<"claude-mythos-preview">>} -> ok
    after 1000 -> ct:fail({missing_model_warning, Event})
    end.

-doc "Preserve an actual HTTP failure for every raw/lazy resource and avoid a results download after failed retrieve.".
-spec resource_mode_errors(list()) -> ok.
resource_mode_errors(_) ->
    Failed = #{
        response => #{
            status => 400,
            headers => #{
                <<"content-type">> => <<"application/json">>,
                <<"request-id">> => <<"bad-fixture">>
            },
            body =>
                <<"{\"type\":\"error\",\"error\":{\"type\":\"invalid_request_error\",\"message\":\"fixture\"}}">>
        }
    },
    Routes = #{
        <<"/v1/messages/count_tokens">> => lists:duplicate(2, Failed),
        <<"/v1/messages">> => lists:duplicate(2, Failed),
        <<"/v1/messages/batches">> => lists:duplicate(4, Failed),
        <<"/v1/messages/batches/b">> => lists:duplicate(6, Failed),
        <<"/v1/messages/batches/b/cancel">> => lists:duplicate(2, Failed)
    },
    with_fixture(Routes, fun(Client, Fixture) ->
        lists:foreach(fun(Mode) -> assert_resource_status_errors(Client, Mode) end, [raw, lazy]),
        anthropic_https_fixture:assert_complete(Fixture)
    end).

-doc "Send each mode request with valid named parameters and assert the service error outcome.".
-spec assert_resource_status_errors(anthropic_client:client(), raw | lazy) -> ok.
assert_resource_status_errors(Client, Mode) ->
    Options = #{mode => Mode},
    Count = #{model => <<"fixture">>, messages => []},
    Message = Count#{max_tokens => 16},
    Batch = #{requests => [#{custom_id => <<"item">>, params => Message}]},
    Results = [
        anthropic_client_messages:count_tokens(Client, Count, Options),
        anthropic_client_messages:create(Client, Message, Options),
        anthropic_client_messages_batches:create(Client, Batch, Options),
        anthropic_client_messages_batches:list(Client, #{}, Options),
        anthropic_client_messages_batches:retrieve(Client, <<"b">>, Options),
        anthropic_client_messages_batches:delete(Client, <<"b">>, Options),
        anthropic_client_messages_batches:cancel(Client, <<"b">>, Options),
        anthropic_client_messages_batches:results(Client, <<"b">>, Options)
    ],
    lists:foreach(
        fun(Result) ->
            {error, {http_error, #{status := 400, body := #{<<"type">> := <<"error">>}}}} = Result
        end,
        Results
    ).
