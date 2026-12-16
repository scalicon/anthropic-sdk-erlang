%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(resource_modes_example).

-moduledoc "Use typed Messages and Batches resource modes against a loopback fixture.".

-export([run/1]).

-type options() :: #{
    base_url := string(),
    batch_id := binary(),
    cacertfile => file:filename(),
    protocols => [http | http2, ...]
}.
-type result() :: #{
    tokens := non_neg_integer(),
    buffered_id := binary(),
    parsed_value := binary(),
    streamed_text := binary(),
    page_items := [json:decode_value()],
    records := non_neg_integer()
}.

-doc "Use buffered, parsed and streaming Messages, then read Batches with explicit cleanup.".
-spec run(options()) -> {ok, result()}.
run(#{base_url := Base, batch_id := BatchId} = Options) ->
    #{host := Host} = uri_string:parse(Base),
    true = lists:member(Host, ["localhost", "127.0.0.1", "::1"]),
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, Client} = anthropic_client:new((maps:remove(batch_id, Options))#{
        api_key => "fixture", max_retries => 0
    }),
    try
        {ok, #{<<"input_tokens">> := Tokens}} = anthropic_client_messages:count_tokens(
            Client, #{
                model => <<"fixture">>,
                messages => [
                    #{
                        role => <<"user">>,
                        content => [
                            #{
                                type => <<"document">>,
                                source => #{
                                    type => <<"base64">>,
                                    media_type => <<"application/pdf">>,
                                    data => #{bytes => <<"%PDF-fixture">>}
                                }
                            }
                        ]
                    }
                ]
            }
        ),
        Message = #{model => <<"fixture">>, messages => [], max_tokens => 16},
        {ok, #{<<"id">> := MessageId}} = anthropic_client_messages:create(Client, Message),
        Output = #{output_format => #{descriptor => <<"BrowserMemberName">>}},
        {ok, #{parsed_output := [#{index := 0, value := Value}]}} =
            anthropic_client_messages:parse(Client, Message, Output),
        {ok, Stream} = anthropic_client_messages:stream(Client, Message, Output),
        Text =
            try
                {ok, Streamed} = anthropic_message_stream:get_final_text(Stream),
                Streamed
            after
                ok = anthropic_message_stream:close(Stream)
            end,
        {ok, Page} = anthropic_client_messages_batches:list(Client, #{}, #{mode => page}),
        {ok, Pages} = anthropic_page:fold_pages(
            Page,
            #{
                'fun' => fun(Current, Acc) -> {cont, [anthropic_page:items(Current) | Acc]} end,
                acc => []
            },
            #{}
        ),
        {ok, Body} = anthropic_client_messages_batches:results(Client, BatchId, #{mode => lazy}),
        try
            {ok, Count} = anthropic_body:fold_jsonl(Body, fun(_, N) -> {cont, N + 1} end, 0),
            {ok, #{
                tokens => Tokens,
                buffered_id => MessageId,
                parsed_value => Value,
                streamed_text => Text,
                page_items => lists:append(lists:reverse(Pages)),
                records => Count
            }}
        after
            ok = anthropic_body:close(Body)
        end
    after
        ok = anthropic_client:close(Client)
    end.
