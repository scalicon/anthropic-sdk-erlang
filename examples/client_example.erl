%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(client_example).

-moduledoc "Demonstrates shared Client lifetime and generic requests to a local test endpoint.".

-export([lifecycle/0, request/1]).

-type metadata_result() :: anthropic_http:dispatch_result().

-doc "Derive two views and demonstrate that closing either view closes the shared context.".
-spec lifecycle() -> ok.
lifecycle() ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, Client} = anthropic_client:new(#{api_key => "fixture"}),
    try
        {ok, Copy} = anthropic_client:copy(Client, #{max_retries => 0}),
        {ok, View} = anthropic_client:with_options(Copy, #{timeout => #{total_ms => 500}}),
        false = anthropic_client:is_closed(Client),
        ok = anthropic_client:close(View),
        true = anthropic_client:is_closed(Copy),
        true = anthropic_client:is_closed(Client),
        ok
    after
        ok = anthropic_client:close(Client)
    end.

-doc "POST ordered query and JSON to /echo on a local TLS fixture and return response metadata.".
-spec request(file:filename()) -> metadata_result().
request(CAFile) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, Client} = anthropic_client:new(#{
        api_key => "fixture",
        base_url => os:getenv("ANTHROPIC_EXAMPLE_URL", "https://localhost:8443"),
        cacertfile => CAFile,
        protocols => [http2],
        max_retries => 0
    }),
    try
        anthropic_client:post(Client, #{
            path => <<"/echo">>,
            query => [
                #{name => <<"tag">>, value => <<"one">>},
                #{name => <<"tag">>, value => <<"two">>}
            ],
            body => #{json => #{sample => true}},
            timeout => #{connect_ms => 2000, receive_ms => 3000, total_ms => 5000},
            mode => with_metadata
        })
    after
        ok = anthropic_client:close(Client)
    end.
