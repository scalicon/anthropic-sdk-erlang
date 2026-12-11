# Reference tooling

Use OTP 27 or newer and run the scripts from the project root. The native tests require neither Python nor a reference checkout.

`anthropic_python_surface` reads Python declarations and factory expressions, `anthropic_inventory` builds and writes the catalog, `anthropic_reference` handles manifests, diffs and mappings, and `anthropic_http_comparison` owns the fixture, client captures and trace comparison. The inventory and reference suites share the inventory test entry point.

## Inventory and reference modes

```sh
escript tools/generate_api_inventory.escript --reference REFERENCE_DIR --output _checkout/inventory/NEW_RUN
escript tools/generate_api_inventory.escript --manifest \
  --reference REFERENCE_DIR --version v2.18.0 \
  --commit c7000d81a2ebb2c449b4b46d4aa70718e1ee5df5 \
  --source-url PINNED_ARCHIVE_URL --output _checkout/inventory/NEW_MANIFEST
escript tools/generate_api_inventory.escript \
  --diff OLD_INVENTORY NEW_INVENTORY --output _checkout/inventory/NEW_DIFF
escript tools/generate_api_inventory.escript \
  --init-mappings --output _checkout/inventory/NEW_MAPPINGS
escript tools/generate_api_inventory.escript \
  --check-mappings INVENTORY tools/mappings.json --output _checkout/inventory/NEW_AUDIT
escript tools/generate_api_inventory.escript \
  --check-mappings INVENTORY tools/mappings.json --registry ACTIVE_TASKS_JSON \
  --output _checkout/inventory/NEW_OWNER_AUDIT
```

`REFERENCE_DIR` is the saved Anthropic snapshot with `manifest.json` and `source/`. Generation writes `inventory.json` and `inventory.md`. Manifest mode adds `reference.json` with the declared identity, per-file hashes and the inventory digest. If `REFERENCE_DIR/go-mock-spec.json.gz` is present, the inventory compares it with the bundled Python spec. The inventory verifies selected bytes against the local manifest. Independent Git authentication remains separate.

The package catalog records declarations, class annotations and defaults, assignments, import bindings, and lexical scopes across the saved sources. It uses a bounded Python grammar with opaque strings and comments. Branch selection, wildcard imports and dynamic exports carry explicit diagnostics. The detailed operation inventory covers stable Messages/Batches, selected Bedrock and Vertex wrappers, two Messages aliases and stable OpenAPI reference closure. Diff writes `diff.json` and ignores source line movement.

Manual mappings use a versioned `entries` envelope. Audit writes `mappings-report.json` and checks pinned source anchors and actual Erlang exports. Supply the active registry explicitly to verify each owner against its operation and source definition. Unknown or mismatched owners, malformed entries and duplicates fail the audit. Missing and stale entries appear in the report. The audit leaves mapping and task state untouched.

Generic helper mappings and descriptor mappings document the corresponding
implemented mechanism. A descriptor binding does not enable a resource wrapper.
See the [public mapping](../docs/PYTHON-ERLANG-API-MAPPING.md#generic-representations).

Descriptor mappings can specify `descriptor_id` when a source-local alias has a
qualified Erlang descriptor ID. The mapping must include
`anthropic_schema:descriptor/1` and the documentation row must show the qualified ID.

Outputs use fresh relative directories under `_checkout/` with existing parents. Traversal, symlink parents and overwrites are rejected.

## Tests and HTTP comparison

```sh
escript tools/test_inventory.escript
escript tools/test_inventory.escript --reference REFERENCE_DIR
escript tools/test_http_comparison.escript
escript tools/compare_http.escript \
  --reference REFERENCE_DIR --python PYTHON --adapter ADAPTER --flavor async \
  --output _checkout/tmp/NEW_COMPARISON
```

The inventory tests exercise lexical boundaries, wrapper and factory validation, reference closure, semantic diffs and mapping audit. With `--reference`, they also read the pinned slice and check its manual mappings. The native HTTP regression suite uses loopback fixtures and synthetic cross-SDK observations.

An explicit HTTP comparison uses `rebar3 as test compile` and runs the two SDKs against separate instances of the native buffered Messages fixture. Supply the unchanged reference, an interpreter with the pinned dependencies already available, and the minimal adapter kept under the ignored workspace. The runner writes `report.json`, `erlang.json` and `python.json` as those observations become available. A failed adapter produces a sanitized report and preserves completed captures, including an observed Python fixture exchange if available. The runner retains wire bytes and redacted auth markers, distinguishes fixture sends from client metadata, and separates matching observations, behavioral mismatches and unsupported coverage. The public Erlang call exposes no successful response metadata. Native regression results leave Python behavior unverified.
