%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(catalog_and_files_example).

-moduledoc "List models and download file bytes from a local fixture using one Client.".

-export([run/1]).

-type options() :: #{base_url := string(), file_id := binary()}.
-type result() :: #{models := [json:decode_value() | anthropic_model:model()], file := binary()}.

-doc "Read a Models Page and a Files Body and close the Body and Client after success or failure.".
-spec run(options()) -> {ok, result()}.
run(#{base_url := BaseUrl, file_id := FileId}) ->
    #{host := Host} = uri_string:parse(BaseUrl),
    true = lists:member(Host, ["localhost", "127.0.0.1", "::1"]),
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, Client} = anthropic_client:new(#{
        base_url => BaseUrl, api_key => "fixture", max_retries => 0
    }),
    try
        {ok, Page} = anthropic_client_models:list(Client, #{}, #{mode => page}),
        {ok, Body} = anthropic_client_files:download(Client, #{file_id => FileId}, #{mode => lazy}),
        try
            {ok, Buffered} = anthropic_body:buffer(Body),
            Bytes = anthropic_response:body(Buffered),
            {ok, #{models => anthropic_page:items(Page), file => Bytes}}
        after
            ok = anthropic_body:close(Body)
        end
    after
        ok = anthropic_client:close(Client)
    end.
