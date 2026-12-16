%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(representations_example).

-moduledoc "Read observed response metadata, pull a lazy entity, and follow an immutable Page locally.".

-export([run/1]).

-type options() :: #{base_url := string(), cacertfile => file:filename()}.
-type result() :: #{
    status := pos_integer(),
    value := json:decode_value() | anthropic_model:model(),
    first_chunk := binary(),
    page_items := [json:decode_value() | anthropic_model:model()]
}.

-doc "Use a loopback fixture and release the Body and Client even if an example step fails.".
-spec run(options()) -> {ok, result()}.
run(#{base_url := Url} = Options) ->
    #{host := Host} = uri_string:parse(Url),
    true = lists:member(Host, ["localhost", "127.0.0.1", "::1"]),
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, Client} = anthropic_client:new(Options#{api_key => "fixture", max_retries => 0}),
    try
        {ok, Raw} = anthropic_client:get(Client, #{path => <<"/entity">>, mode => raw}),
        #{status := Status} = anthropic_response:metadata(Raw),
        {ok, Value, _} = anthropic_response:parse(Raw, json),
        {ok, Body} = anthropic_client:get(Client, #{path => <<"/entity">>, mode => lazy}),
        Chunk =
            try
                {ok, Bytes, _} = anthropic_body:read(Body, 16),
                Bytes
            after
                ok = anthropic_body:close(Body)
            end,
        {ok, Page} = anthropic_client:get_api_list(Client, #{
            kind => cursor,
            request => #{method => get, path => <<"/page">>}
        }),
        {ok, Last} = anthropic_page:next(Page),
        eos = anthropic_page:next(Last),
        {ok, #{
            status => Status,
            value => Value,
            first_chunk => Chunk,
            page_items => anthropic_page:items(Page) ++ anthropic_page:items(Last)
        }}
    after
        ok = anthropic_client:close(Client)
    end.
