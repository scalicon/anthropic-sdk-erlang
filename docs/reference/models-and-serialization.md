# Models and serialization

Use registered descriptors to project values, preserve field presence and serialize payloads.

## Field presence in requests

Leave a map key absent to inherit an applicable client option or leave a JSON field unspecified. An explicit `null` is a JSON value and a typed descriptor must permit it. The values `false`, `0` and `<<>>` are present.

In ordered query and header entries, `value => omit` removes the inherited entry. Header matching is case-insensitive. Protected authentication and protocol headers retain their separate validation rules.

In `anthropic_serialization:serialize/3`, the atom `omit` removes object entries before validation, including entries in nested objects. Omission of a required field produces a `missing` error in strict mode. The marker is rejected as an array element or an entire JSON value. Use absence for Python's `NotGiven` concept. For a generic JSON request without a descriptor, send JSON values with the unwanted map keys already removed.

### Model projection options

`anthropic_model:construct/3` takes a binary descriptor ID, a JSON-compatible value and `#{validation => tolerant | strict}`. The options map is required; `#{}` selects the default, `tolerant`. The result is `{ok, Model}` with an opaque `anthropic_model:model()`, or `{error, ModelError}`. `ModelError` can be `{model_error, #{descriptor := Id, path := Path, reason := Reason}}` or a `{schema_error, Details}` for descriptor or graph failures. Paths use binary keys and zero-based array indices. Validation can report `missing`, `invalid_type`, `null_not_allowed`, alias collisions or discriminator errors.

`anthropic_model:construct/3` has strict and tolerant modes. Strict mode validates declared field types and rejects simultaneous canonical and wire-alias keys for one field. Tolerant mode preserves suitable JSON values even when they do not match a declared type. For example, a JSON string containing digits stays a string. `fields_set/1` lists canonical descriptor fields supplied in the input. An allowed unknown field may appear in the projection without appearing in `fields_set/1`.

Strict validation also enforces numeric ranges, string lengths and declared list bounds where the descriptor defines them. A nullable field accepts JSON null as a present value. An absent field can have a response default and remain outside `fields_set/1`. Serializing an absent request field leaves service defaults to the server.

For a base64 image or PDF source, pass the already encoded binary in `data`. The projection treats it as a JSON string. File and stream uploads use the explicit [multipart source interface](multipart.md#multipart-requests).

The tool input-schema projections validate declared JSON Schema members and preserve additional JSON keywords such as `additionalProperties`. Strict projection requires `type` to be `object` for these tool schemas. The pinned Python input annotation also admits a general dictionary.

Use the qualified descriptor ID in the mapping for SDK names reused across resource namespaces. A query projection validates a JSON-compatible map before it is passed to the ordered query serializer.

Some operation descriptors group request arguments that belong to different parts of the HTTP request. Constructing the model validates the full input map. Use `#{location => body}` or `#{location => query}` to select that part when serializing. Resource header and path arguments stay in the model and are handled separately by the resource call.

For an operation that takes one argument as the entire request body, such as a bundle target, body serialization returns that argument directly. Multipart descriptors expose binary-part names and cardinality for schema inspection. Send bytes, files or producers as ordered `multipart` parts through `anthropic_client:request/2`. JSON projection of a multipart descriptor returns `invalid_option`.

The stable and beta Messages create projections distinguish streaming from non-streaming input. A streaming projection requires `<<"stream">> => true` on the wire, while a non-streaming projection accepts an omitted flag or `false`. Batch create projections validate each nested message as non-streaming. Top-level location selection keeps resource headers separate and leaves the nested batch request body intact.

Some conversation-history blocks fit both a request block and a response block. Strict projection reports `ambiguous_union` at the block's index. Tolerant projection can preserve the original JSON for replay.

The parsed text descriptors can track a supplied JSON-compatible `parsed_output` as a local field. Model dumps and generated wire schemas exclude it. These projections do not run a user-defined parser or create Python objects.

The beta parse request projection accepts an explicit JSON Schema format object as a local option. When constructing a generic HTTP request, place the format in `output_config.format` yourself. The descriptor validates presence and shape without performing the resource-level format merge.

Use `by_alias`, `include`, `exclude`, `exclude_defaults`, `exclude_unset` and `exclude_none` to control model dumps. Nested selectors use canonical field names or zero-based list indices. The output always contains native JSON-compatible values. Python dump options such as `mode` and `indent` are rejected with `invalid_option`. Computed Python fields and arbitrary Pydantic validators are outside the native descriptor interface. `date` and `date-time` descriptor formats retain their annotations in structured output schemas. Model values keep their original UTF-8 binary representation. Strict model construction checks that a `date-time` string contains a valid calendar date and, if present, a valid time and offset. The SDK keeps the original string, including the offset and fractional seconds. Base64 data stays encoded until explicitly decoded by a consumer.

`model_dump_json/2` produces compact UTF-8 JSON. Object key order and indentation can differ from Python output.

| Call | Output and defaults |
|---|---|
| `anthropic_model:fields_set/1` | List of explicitly supplied canonical root fields; `[]` for a scalar or array root. |
| `anthropic_model:model_dump/2` | `{ok, JsonValue}`. With `#{}`, emits canonical names and includes defaults. |
| `anthropic_model:to_map/2` | `{ok, JsonValue}`, which can also be a scalar or array. Defaults to `by_alias => true, exclude_unset => true`. |
| `anthropic_model:model_dump_json/2`, `anthropic_model:to_json/2` | `{ok, Utf8Binary}`, with the corresponding dump or wire options. |
| `anthropic_serialization:serialize/3` | Takes an ID, input and `#{location := body \| query, validation => strict \| tolerant}`. Returns `{ok, JsonValue}` for the selected location; validation defaults to `strict`. Pass query outputs to the ordered query interface explicitly. |
| `anthropic_serialization:transform_schema/1` | Accepts a binary descriptor ID or a binary-keyed JSON Schema object. Returns `{ok, SchemaObject}` or `{error, {schema_error, Details}}`. It transforms structural children for structured output, including object properties and supported combinators. It rejects invalid schemas and applies graph/tree bounds. It does not parse model instances or send requests. |

Dump and serialization failures return `{error, ModelError}`. Dump flags are booleans. The `include` and `exclude` maps accept `true` or another selector as the value of each canonical key or index. With `model_dump/2`, boolean flags default to `false`. An omitted selector applies no filter.

```erlang
Id = <<"BetaCompactionConfigParam">>,
Input = #{<<"type">> => <<"summarize">>, <<"instructions">> => null},
{ok, Model} = anthropic_model:construct(Id, Input, #{}),
true = lists:member(<<"instructions">>, anthropic_model:fields_set(Model)),
{ok, Input} = anthropic_model:model_dump(Model, #{exclude_unset => true}),
{ok, Input} = anthropic_serialization:serialize(Id, Input, #{location => body}),
{ok, _Schema} = anthropic_serialization:transform_schema(Id).
```

The descriptor accepts an omitted instruction or explicit JSON null. Strict validation applies the pinned OpenAPI limit of 16,384 Unicode code points to a string instruction. The corresponding Python TypedDict declares an optional string and does not enforce the length.

## Related documentation

- [Structured outputs](https://platform.claude.com/docs/en/build-with-claude/structured-outputs)
- [Erlang documentation index](../README.md)
- [Pinned API mapping](../PYTHON-ERLANG-API-MAPPING.md)
