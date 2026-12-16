%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(catalog_and_files).

-moduledoc """
List available models and read a downloadable Files object into a binary.

Supply a downloadable service-generated File ID and scoped access. An ordinary upload is not necessarily downloadable. This example does not mutate Files.

From the project root:

```text
$ export ANTHROPIC_API_KEY='your-api-key'
$ rebar3 shell
1> {ok, _} = application:ensure_all_started(anthropic).
2> c("examples/sdk/catalog_and_files.erl").
3> catalog_and_files:run(<<"file_replace_me">>).
```

Copy the Erlang commands into the shell:

```erlang
{ok, _} = application:ensure_all_started(anthropic).
c("examples/sdk/catalog_and_files.erl").
catalog_and_files:run(<<"file_replace_me">>).
```

Example output (expected shape, live NOT RUN)

```erlang
% Model metadata shortened. The file field contains the downloaded bytes.
{ok, #{models => [#{<<"type">> => <<"model">>}],
       file => <<"example file bytes">>}}
```
""".

-export([run/1]).

-doc "List available models and read a downloadable Files object into a binary.".
-spec run(binary()) ->
    {ok, #{models := [json:decode_value() | anthropic_model:model()], file := binary()}}.
run(FileId) ->
    {ok, Client} = anthropic_client:new(#{
        api_key => os:getenv("ANTHROPIC_API_KEY") % Default; this option can be omitted.
    }),
    {ok, Page} = anthropic_client_models:list(Client, #{limit => 3}, #{mode => page}),
    {ok, Body} = anthropic_client_files:download(Client, #{file_id => FileId}, #{mode => lazy}),
    {ok, Response} = anthropic_body:buffer(Body),
    Bytes = anthropic_response:body(Response),
    ok = anthropic_body:close(Body),
    ok = anthropic_client:close(Client),
    {ok, #{models => anthropic_page:items(Page), file => Bytes}}.
