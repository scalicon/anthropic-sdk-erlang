## Contributing to documentation

The documentation for this SDK lives in [`docs/`](docs): [`docs/README.md`](docs/README.md)
is the overview and [`docs/API.md`](docs/API.md) is the reference. To suggest
changes, open an issue or a pull request.

## Setting up the environment

You need [Erlang/OTP](https://www.erlang.org/downloads) 27 or later (the modules
use `-moduledoc`) and [rebar3](https://rebar3.org/docs/getting-started/).

```sh
$ git clone git@github.com:scalicon/anthropic-sdk-erlang.git
$ cd anthropic-sdk-erlang
$ rebar3 compile
```

The SDK has no external runtime dependencies: it uses only `kernel`, `stdlib`,
`inets` and `ssl`.

To try the SDK in a shell:

```sh
$ export ANTHROPIC_API_KEY="sk-ant-..."
$ rebar3 shell
```

## Modifying/Adding code

The SDK is written by hand; there is no code generator. Keep in mind:

- Every source file starts with the copyright and `SPDX-License-Identifier: MIT` header.
- Every module has a `-moduledoc` and every exported function a `-doc` and a `-spec`.
- Public functions return `{ok, Result}` or `{error, Reason}` instead of raising.
- Names and behaviour follow the [Python SDK](https://github.com/anthropics/anthropic-sdk-python)
  where it makes sense, so link the related Python API in the docs.
- User-facing changes are documented in [`docs/API.md`](docs/API.md).

## Adding and running examples

Files in the [`examples/`](examples) directory are complete programs that can be
freely edited or added to.

```erlang
%% add an example to examples/<your_example>.erl
-module(<your_example>).
-export([run/0]).

run() ->
    {ok, Client} = anthropic_client:new(#{}),
    ...
```

Run it from the root of the project, with `ANTHROPIC_API_KEY` set:

```sh
$ rebar3 shell
1> c("examples/<your_example>").
2> <your_example>:run().
```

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

The tests are [Common Test](https://www.erlang.org/doc/apps/common_test/introduction.html)
suites in [`test/`](test). They run against local HTTPS servers
(`anthropic_https_server` and `anthropic_stream_server`) with the self-signed
certificates in `test/anthropic_https_SUITE_data`, so no API key or network
access is needed.

```sh
$ rebar3 ct
```

To run a single suite:

```sh
$ rebar3 ct --suite test/anthropic_client_messages_SUITE
```

Requests and answers used by the tests are written inline in the suite, not in
data files.

> [!NOTE]
> If a suite that was removed or renamed still shows up as
> `cannot be compiled or loaded`, delete the stale copy with `rm -rf _build/test`.

## Linting and type checking

This repository uses [xref](https://www.erlang.org/doc/apps/tools/xref.html) and
[Dialyzer](https://www.erlang.org/doc/apps/dialyzer/dialyzer.html). Both run
with:

```sh
$ rebar3 check
```

Please make sure `rebar3 ct` and `rebar3 check` pass before opening a pull request.