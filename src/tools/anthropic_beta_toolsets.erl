%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_beta_toolsets).

-moduledoc "Construct beta browser and computer toolsets backed by application drivers.".

-export([browser/2, computer/2]).

-doc "Validate browser members and policies without starting a browser or issuing I/O.".
-spec browser(anthropic_beta_toolset:driver(), anthropic_beta_toolset:options()) ->
    {ok, anthropic_beta_toolset:toolset()} | {error, anthropic_beta_toolset:reason()}.
browser(Driver, Options) ->
    anthropic_beta_toolset:new(browser, Driver, Options).

-doc "Validate computer members and policies without opening a desktop session.".
-spec computer(anthropic_beta_toolset:driver(), anthropic_beta_toolset:options()) ->
    {ok, anthropic_beta_toolset:toolset()} | {error, anthropic_beta_toolset:reason()}.
computer(Driver, Options) ->
    anthropic_beta_toolset:new(computer, Driver, Options).
