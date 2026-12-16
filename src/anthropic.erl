%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic).

-moduledoc "Compatibility module for constructing an Anthropic API client.".

-export([new/1]).

-export_type([client/0, options/0]).

-doc "Client configuration accepted by the resource modules.".
-type client() :: anthropic_client:client().

-doc "Client options, including credentials and transport settings.".
-type options() :: anthropic_client:opts().

-doc """
Constructs a client configuration using the supplied options.

An explicit API key takes precedence over the environment fallback. Returns
`{ok, Client}` or `{error, Reason}` when the configuration is invalid.
""".
-spec new(Options :: options()) -> {ok, client()} | {error, binary()}.
new(Options) ->
    anthropic_client:new(Options).
