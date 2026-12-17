## Contributing to documentation

The documentation for this SDK lives in [`docs/`](docs): [`docs/README.md`](docs/README.md) is the overview and [`docs/API.md`](docs/API.md) is the reference. To suggest changes, open an issue or a pull request.

## Setting up the environment

You need [Erlang/OTP](https://www.erlang.org/downloads) 27 or later (the modules use `-moduledoc`) and [rebar3](https://rebar3.org/docs/getting-started/).

```sh
$ git clone git@github.com:scalicon/anthropic-sdk-erlang.git
$ cd anthropic-sdk-erlang
$ rebar3 compile
```

Gun and Cowlib are runtime dependencies. Cowboy and Ranch are used by tests.

To try the SDK in a shell:

```sh
$ rebar3 shell
```

## Modifying/Adding code

The SDK is written by hand; there is no code generator. Keep in mind:

- Scalicon-owned source files use the `Copyright (c) 2026 SCALICON INC.` and `SPDX-License-Identifier: Apache-2.0` header. Preserve third-party notices.
- Every module has a `-moduledoc` and every exported function a `-doc` and a `-spec`.
- Document each function's actual result shape, including stream termination (`eos`) and close results.
- Link related Python APIs to their definitions at the commit recorded in the [Python to Erlang mapping](docs/PYTHON-ERLANG-API-MAPPING.md). Document generic support and resource wrapper support separately.
- User-facing changes are documented in [`docs/API.md`](docs/API.md).

## Adding and running examples

See the [example commands and environment](examples/README.md). Use local fixtures and fake credentials for development. An example that opens a Client or stream should close it when the operation fails as well as when it succeeds.

## Using the repository from source

To use the SDK from git, add it to the `deps` of your `rebar.config`:

```erlang
{deps, [
    {anthropic, {git, "https://github.com/scalicon/anthropic-sdk-erlang.git", {branch, "main"}}}
]}.
```

Or point to a local clone through a `_checkouts` directory of your project:

```sh
$ mkdir -p _checkouts
$ ln -s /path/to/anthropic-sdk-erlang _checkouts/anthropic
```

## Running tests

The tests are [Common Test](https://www.erlang.org/doc/apps/common_test/introduction.html) suites in [`test/`](test). They use the loopback Cowboy fixture `anthropic_https_fixture` and certificates in `test/anthropic_https_SUITE_data`. They need no real API key or external network access once dependencies are available.

```sh
$ rebar3 ct
```

To run a single suite:

```sh
$ rebar3 ct --suite test/anthropic_client_messages_SUITE
```

Requests and answers used by the tests are written inline in the suite, not in data files.

> [!NOTE]
> If a suite that was removed or renamed still shows up as `cannot be compiled or loaded`, delete the stale copy with `rm -rf _build/test`.

## Linting and type checking

This repository uses [xref](https://www.erlang.org/doc/apps/tools/xref.html) and [Dialyzer](https://www.erlang.org/doc/apps/dialyzer/dialyzer.html). Both run with:

```sh
$ rebar3 fmt --check
$ rebar3 as test do check, ct
$ escript tools/test_inventory.escript
$ escript tools/test_http_comparison.escript
```

The workflow runs these checks on OTP 27, 28 and 29.

## Build the HexDocs preview

The SDK builds and runs with Erlang/OTP and rebar3. A separate Elixir installation is unnecessary. The HexDocs tooling uses Erlang/OTP and takes no additional language runtime.

Run these commands from the repository root.

```sh
escript tools/hexdocs.escript prepare
rebar3 hex build docs
escript tools/hexdocs.escript check
```

Open `doc/index.html` for the HTML preview. The build also writes the `*-docs.tar` archive under `_build/default/lib/anthropic/hex/`.
