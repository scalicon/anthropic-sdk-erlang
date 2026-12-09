%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT

-module(anthropic_client_stream_SUITE).

-moduledoc """
Common Test suite for the streaming Messages API.

The requests go to a local `anthropic_stream_server` that answers with a canned
`text/event-stream` body over TLS, with the certificate of
`anthropic_https_SUITE`; answers the API does not stream come from
`anthropic_https_server`.

Cases:
  `get_final_message` - `get_final_message/1` of `stream/2` reads the whole stream
    back into the message it describes, from a streaming request.
  `raw_events` - `create/2` with `stream => true` gives every event but
    `ping`, in order, then `eos`, from a streaming request.
  `close_early` - the body is not read ahead of `next/1`, and `close/1` ends a
    raw stream and leaves nothing of it in the mailbox.
  `stream_message` - the snapshot of a message stream follows every item.
  `derived_events` - the events built on top of the raw ones, in order.
  `stream_message_close_early` - a message stream closed early keeps the
    message as far as it got.
  `text_stream` - `text_stream/3` sees the text and nothing else.
  `text_stream_fun_raises` - an exception of the fun of `text_stream/3` closes
    the stream and reaches the caller as it was raised.
  `text_and_final_message` - the text is printed while it arrives and the
    message is taken from the same stream, without a second request.
  `input_json_snapshot` - the `snapshot` of `input_json` is the JSON text of
    the tool call so far, and `content_block_stop` carries the decoded input.
  `final_text` - `get_final_text/1` joins the text blocks of the message.
  `no_text_content` - a message with no text block gives an error, not `<<>>`.
  `api_error_event` - an `error` event gives `{error, {api_error, Body}}`.
  `http_error` - a non-2xx answer, which the API does not stream, gives
    `{error, {http_error, ...}}`.
  `wrong_content_type` - a 200 that is not a `text/event-stream` does not open
    a stream.
  `content_type_parameters` - `text/event-stream; charset=utf-8` opens a stream.
  `redirect` - a 301, 302, 303, 307 or 308 to another origin does not open a
    stream: it gives `{http_error, ...}` and the server it points to gets no request.
  `missing_fields` - `{error, _}` is returned and the server gets no request.
  `sse_split_chunks` - the decoder keeps a half-received event until the rest
    of it arrives.
  `accumulate_without_message_start` - an event before `message_start` is an
    error rather than a half-built message, and a repeated `message_start`
    keeps the snapshot.
  `mismatched_delta` - a delta sent to a block of another type is ignored and
    derives no event; one sent to a block that never started is an error.
  `only_message_start` - an answer that ends after `message_start` is
    `{error, {incomplete_message, Snapshot}}`, not a final message.
  `cut_after_text_delta` - an answer cut after a text delta is an error for
    `get_final_message/1` and `get_final_text/1`, and the partial text stays in
    the snapshot of the error and of the stream.
  `cut_before_tool_input_complete` - an answer cut inside a tool call is an
    error too.
  `message_stop_with_open_tool_input` - `message_stop` before the
    `content_block_stop` of a tool call is `{error, {incomplete_tool_input, Index}}`.

Network cases, with the parts of the answer delivered as the server is told:
  `timeout_before_start` - an answer that does not start within `recv_timeout`
    gives `{error, timeout}` and the connection is closed.
  `idle_timeout` - a pause between two parts longer than `recv_timeout` gives
    `{error, timeout}` after the events before it, the connection is closed
    and nothing of the request is left in the mailbox.
  `slow_stream` - a stream that lasts longer than `recv_timeout` is read to
    the end while every part arrives in time.
  `split_parts` - SSE lines, the blank line that ends an event and a UTF-8
    character split across network parts decode to the same events.
  `malformed_event` - an event whose data is not JSON gives
    `{error, {invalid_event, Data}}` after the events before it.
  `closed_before_start` - a connection closed before the answer starts gives
    `{error, socket_closed_remotely}`, not `{error, timeout}`.
  `connection_interrupted` - a connection closed before the body has ended
    gives `{error, socket_closed_remotely}` after the events before it,
    rather than `eos`.
  `untrusted_ca` - a certificate the client's CA did not sign is refused,
    streamed or not.
  `hostname_mismatch` - a certificate of the CA for another host is refused.
  `cancel_then_new_stream` - a stream closed early and a late message of
    another request do not reach the stream opened next.
""".

-export([
    accumulate_without_message_start/1,
    all/0,
    api_error_event/1,
    cancel_then_new_stream/1,
    close_early/1,
    closed_before_start/1,
    connection_interrupted/1,
    content_type_parameters/1,
    cut_after_text_delta/1,
    cut_before_tool_input_complete/1,
    derived_events/1,
    end_per_suite/1,
    end_per_testcase/2,
    final_text/1,
    get_final_message/1,
    hostname_mismatch/1,
    http_error/1,
    idle_timeout/1,
    init_per_suite/1,
    init_per_testcase/2,
    input_json_snapshot/1,
    malformed_event/1,
    message_stop_with_open_tool_input/1,
    mismatched_delta/1,
    missing_fields/1,
    no_text_content/1,
    only_message_start/1,
    raw_events/1,
    redirect/1,
    slow_stream/1,
    split_parts/1,
    sse_split_chunks/1,
    stream_message/1,
    stream_message_close_early/1,
    text_and_final_message/1,
    text_stream/1,
    text_stream_fun_raises/1,
    timeout_before_start/1,
    untrusted_ca/1,
    wrong_content_type/1
]).

all() ->
    [
        timeout_before_start,
        idle_timeout,
        slow_stream,
        split_parts,
        malformed_event,
        closed_before_start,
        connection_interrupted,
        untrusted_ca,
        hostname_mismatch,
        cancel_then_new_stream,
        get_final_message,
        raw_events,
        close_early,
        stream_message,
        derived_events,
        stream_message_close_early,
        text_stream,
        text_stream_fun_raises,
        text_and_final_message,
        input_json_snapshot,
        final_text,
        no_text_content,
        api_error_event,
        http_error,
        wrong_content_type,
        content_type_parameters,
        redirect,
        missing_fields,
        sse_split_chunks,
        accumulate_without_message_start,
        mismatched_delta,
        only_message_start,
        cut_after_text_delta,
        cut_before_tool_input_complete,
        message_stop_with_open_tool_input
    ].

init_per_suite(Config) ->
    {ok, _} = application:ensure_all_started(anthropic),
    Config.

end_per_suite(_) ->
    ok.

init_per_testcase(Case, Config) ->
    CertsDir = filename:join(filename:dirname(code:which(?MODULE)), "anthropic_https_SUITE_data"),
    {ok, Server, Port} = start_server(Case, CertsDir),
    {ok, Client} = anthropic_client:new(#{
        api_key => "sk-ant-test",
        base_url => "https://127.0.0.1:" ++ integer_to_list(Port),
        cacertfile => filename:join(CertsDir, "ca.pem"),
        recv_timeout => recv_timeout(Case)
    }),
    [{server, Server}, {client, Client} | Config].

%% The timeout cases wait for it, so it is short there.
recv_timeout(timeout_before_start) ->
    200;
recv_timeout(idle_timeout) ->
    200;
recv_timeout(slow_stream) ->
    300;
recv_timeout(_) ->
    5000.

end_per_testcase(_, Config) ->
    anthropic_stream_server:stop(proplists:get_value(server, Config)).

%% ===================
%% Cases
%% ===================

-doc "`get_final_message/1` of `stream/2` reads the whole stream back into the message it describes, from a streaming request.".
get_final_message(Config) ->
    {ok, Message} = read_message(client(Config)),
    #{
        <<"id">> := <<"msg_011Cg7Y2g7E7nBAqVAqpNQau">>,
        <<"role">> := <<"assistant">>,
        <<"stop_reason">> := <<"tool_use">>,
        <<"stop_sequence">> := null,
        <<"content">> := [Text, ToolUse],
        <<"usage">> := Usage
    } = Message,
    #{<<"type">> := <<"text">>, <<"text">> := <<"Hello there!">>} = Text,
    #{
        <<"type">> := <<"tool_use">>,
        <<"name">> := <<"get_weather">>,
        <<"input">> := #{<<"city">> := <<"Lviv">>}
    } = ToolUse,
    %% output_tokens comes from message_delta, input_tokens survives from message_start.
    #{<<"input_tokens">> := 13, <<"output_tokens">> := 42} = Usage,
    assert_stream_request(Config).

-doc "`create/2` with `stream => true` gives every event but `ping`, in order, then `eos`, from a streaming request.".
raw_events(Config) ->
    {ok, Stream} = anthropic_client_messages:create(client(Config), stream_params()),
    {eos, Events} = drain(fun anthropic_stream:next/1, Stream),
    [
        <<"message_start">>,
        <<"content_block_start">>,
        <<"content_block_delta">>,
        <<"content_block_delta">>,
        <<"content_block_stop">>,
        <<"content_block_start">>,
        <<"content_block_delta">>,
        <<"content_block_delta">>,
        <<"content_block_stop">>,
        <<"message_delta">>,
        <<"message_stop">>
    ] = [Type || #{<<"type">> := Type} <- Events],
    assert_stream_request(Config).

-doc "the body is not read ahead of `next/1`, and `close/1` ends a raw stream and leaves nothing of it in the mailbox.".
close_early(Config) ->
    {ok, Stream} = anthropic_client_messages:create(client(Config), stream_params()),
    %% The body is read only when asked for, so none of it waits in the mailbox.
    timer:sleep(100),
    {messages, []} = process_info(self(), messages),
    {ok, #{<<"type">> := <<"message_start">>}, Stream1} = anthropic_stream:next(Stream),
    ok = anthropic_stream:close(Stream1),
    {messages, []} = process_info(self(), messages).

-doc "the snapshot of a message stream follows every item.".
stream_message(Config) ->
    %% Every text fragment comes with the text of its block so far, and the
    %% snapshot is a message from the first event on.
    {ok, Stream} = anthropic_client_messages:stream(client(Config), params()),
    undefined = anthropic_message_stream:current_message_snapshot(Stream),
    {eos, Items} = drain(fun anthropic_message_stream:next/1, Stream),
    [{<<"Hello">>, <<"Hello">>}, {<<" there!">>, <<"Hello there!">>}] =
        [{Text, Block} || #{type := text, text := Text, snapshot := Block} <- Items],
    #{type := message_stop, message := Message} = lists:last(Items),
    #{<<"id">> := <<"msg_011Cg7Y2g7E7nBAqVAqpNQau">>} = Message,
    %% The message is the one `get_final_message/1` gives.
    {ok, Message} = read_message(client(Config)).

-doc "the events built on top of the raw ones, in order.".
derived_events(Config) ->
    %% A derived event has atom keys and type, a raw one binary keys and type.
    %% Each stop is handed out once, as a derived event.
    {ok, Stream} = anthropic_client_messages:stream(client(Config), params()),
    {eos, Items} = drain(fun anthropic_message_stream:next/1, Stream),
    [
        <<"message_start">>,
        <<"content_block_start">>,
        <<"content_block_delta">>,
        text,
        <<"content_block_delta">>,
        text,
        content_block_stop,
        <<"content_block_start">>,
        <<"content_block_delta">>,
        input_json,
        <<"content_block_delta">>,
        input_json,
        content_block_stop,
        <<"message_delta">>,
        message_stop
    ] = [item_type(Item) || Item <- Items],
    %% The input of a tool call is JSON text until its block is complete.
    Snapshot = #{<<"content">> => [#{<<"type">> => <<"tool_use">>, partial_json => <<"{\"ci">>}]},
    Delta = json_delta(0, <<"{\"ci">>),
    [Delta, #{type := input_json, partial_json := <<"{\"ci">>, snapshot := <<"{\"ci">>}] =
        anthropic_message_accumulator:build_events(Delta, Snapshot).

-doc "a message stream closed early keeps the message as far as it got.".
stream_message_close_early(Config) ->
    {ok, Stream} = anthropic_client_messages:stream(client(Config), params()),
    Stream1 = skip_to_text(Stream),
    ok = anthropic_message_stream:close(Stream1),
    #{<<"content">> := [#{<<"text">> := <<"Hello">>}], <<"stop_reason">> := null} =
        anthropic_message_stream:current_message_snapshot(Stream1).

-doc "`text_stream/3` sees the text and nothing else.".
text_stream(Config) ->
    {ok, Stream} = anthropic_client_messages:stream(client(Config), params()),
    Append = fun(Text, Acc) ->
        [Text | Acc]
    end,
    {ok, Reversed} = anthropic_message_stream:text_stream(Append, [], Stream),
    [<<"Hello">>, <<" there!">>] = lists:reverse(Reversed).

-doc "an exception of the fun of `text_stream/3` closes the stream and reaches the caller as it was raised.".
text_stream_fun_raises(Config) ->
    {ok, Stream} = anthropic_client_messages:stream(client(Config), params()),
    %% The request is cancelled before the exception leaves `text_stream/3`.
    %% A process cannot trace itself, so another one passes the call on.
    Self = self(),
    Tracer = spawn_link(fun() ->
        receive
            {trace, _, call, Call} -> Self ! {traced, Call}
        end
    end),
    erlang:trace_pattern({anthropic_http, cancel_request, 1}, true, [local]),
    erlang:trace(self(), true, [call, {tracer, Tracer}]),
    Stop = fun
        (<<"Hello">>, _) -> throw(stop);
        (_, Acc) -> Acc
    end,
    try anthropic_message_stream:text_stream(Stop, ok, Stream) of
        Result -> ct:fail({no_exception, Result})
    catch
        throw:stop -> ok
    end,
    erlang:trace(self(), false, [call]),
    receive
        {traced, {anthropic_http, cancel_request, [_]}} -> ok
    after 1000 ->
        ct:fail(not_closed)
    end,
    %% The connection is released: the server sees it closed.
    peer_closed(),
    {messages, []} = process_info(self(), messages).

-doc "an answer that does not start within `recv_timeout` gives `{error, timeout}` and the connection is closed.".
timeout_before_start(Config) ->
    {error, timeout} = anthropic_client_messages:create(client(Config), stream_params()),
    peer_closed().

-doc "a pause between two parts longer than `recv_timeout` gives `{error, timeout}` after the events before it, the connection is closed and nothing of the request is left in the mailbox.".
idle_timeout(Config) ->
    {ok, Stream} = anthropic_client_messages:create(client(Config), stream_params()),
    {{error, timeout}, [
        #{<<"type">> := <<"message_start">>}, #{<<"type">> := <<"content_block_start">>}
    ]} =
        drain(fun anthropic_stream:next/1, Stream),
    peer_closed(),
    {messages, []} = process_info(self(), messages).

-doc "a stream that lasts longer than `recv_timeout` is read to the end while every part arrives in time.".
slow_stream(Config) ->
    {ok, Message} = read_message(client(Config)),
    #{<<"stop_reason">> := <<"tool_use">>} = Message.

-doc "SSE lines, the blank line that ends an event and a UTF-8 character split across network parts decode to the same events.".
split_parts(Config) ->
    {ok, Stream} = anthropic_client_messages:stream(client(Config), params()),
    {ok, <<"Café costs €5"/utf8>>} = anthropic_message_stream:get_final_text(Stream).

-doc "an event whose data is not JSON gives `{error, {invalid_event, Data}}` after the events before it.".
malformed_event(Config) ->
    {ok, Stream} = anthropic_client_messages:create(client(Config), stream_params()),
    {{error, {invalid_event, <<"{not json">>}}, [#{<<"type">> := <<"message_start">>}]} =
        drain(fun anthropic_stream:next/1, Stream).

-doc "a connection closed before the answer starts gives `{error, socket_closed_remotely}`, not `{error, timeout}`.".
closed_before_start(Config) ->
    {error, socket_closed_remotely} = anthropic_client_messages:create(
        client(Config), stream_params()
    ).

-doc "a connection closed before the body has ended gives `{error, socket_closed_remotely}` after the events before it, rather than `eos`.".
connection_interrupted(Config) ->
    {ok, Stream} = anthropic_client_messages:create(client(Config), stream_params()),
    {{error, socket_closed_remotely}, [#{<<"type">> := <<"message_start">>}]} =
        drain(fun anthropic_stream:next/1, Stream).

-doc "a certificate the client's CA did not sign is refused, streamed or not.".
untrusted_ca(Config) ->
    unknown_ca = tls_alert(anthropic_client_messages:create(client(Config), params())),
    unknown_ca = tls_alert(anthropic_client_messages:create(client(Config), stream_params())).

-doc "Reject the trusted certificate for a different hostname before reaching the fixture.".
hostname_mismatch(Config) ->
    lists:foreach(
        fun(Params) ->
            {error, {failed_connect, Details}} = anthropic_client_messages:create(
                client(Config), Params
            ),
            [{Alert, Reason}] = [TLS || {inet, _, {tls_alert, TLS}} <- Details],
            true = lists:member(Alert, [bad_certificate, handshake_failure]),
            true = string:find(Reason, "hostname_check_failed") =/= nomatch
        end,
        [params(), stream_params()]
    ),
    [] = anthropic_https_server:requests(proplists:get_value(server, Config)).

-doc "a stream closed early and a late message of another request do not reach the stream opened next.".
cancel_then_new_stream(Config) ->
    {ok, Stream} = anthropic_client_messages:create(client(Config), stream_params()),
    {ok, #{<<"type">> := <<"message_start">>}, Stream1} = anthropic_stream:next(Stream),
    ok = anthropic_stream:close(Stream1),
    {messages, []} = process_info(self(), messages),
    %% A message of a request this process knows nothing about, as one that
    %% `httpc` delivers late would be, is left alone.
    Late =
        {http, {make_ref(), stream, event(<<"message_stop">>, #{<<"type">> => <<"message_stop">>})}},
    self() ! Late,
    {ok, Stream2} = anthropic_client_messages:create(client(Config), stream_params()),
    {eos, Events} = drain(fun anthropic_stream:next/1, Stream2),
    11 = length(Events),
    {messages, [Late]} = process_info(self(), messages).

-doc "the text is printed while it arrives and the message is taken from the same stream, without a second request.".
text_and_final_message(Config) ->
    {ok, Stream} = anthropic_client_messages:stream(client(Config), params()),
    {ok, Texts, Message} = text_and_message(Stream, []),
    [<<"Hello">>, <<" there!">>] = Texts,
    {ok, Message} = read_message(client(Config)).

-doc "the `snapshot` of `input_json` is the JSON text of the tool call so far, and `content_block_stop` carries the decoded input.".
input_json_snapshot(Config) ->
    {ok, Stream} = anthropic_client_messages:stream(client(Config), params()),
    {eos, Items} = drain(fun anthropic_message_stream:next/1, Stream),
    [
        {<<"{\"city\":">>, <<"{\"city\":">>},
        {<<" \"Lviv\"}">>, <<"{\"city\": \"Lviv\"}">>}
    ] = [
        {Json, Snapshot}
     || #{type := input_json, partial_json := Json, snapshot := Snapshot} <- Items
    ],
    [#{<<"input">> := #{<<"city">> := <<"Lviv">>}}] =
        [
            Block
         || #{type := content_block_stop, content_block := #{<<"type">> := <<"tool_use">>} = Block} <-
                Items
        ].

-doc "`get_final_text/1` joins the text blocks of the message.".
final_text(Config) ->
    {ok, Stream} = anthropic_client_messages:stream(client(Config), params()),
    {ok, <<"Hello there!">>} = anthropic_message_stream:get_final_text(Stream).

-doc "a message with no text block gives an error, not `<<>>`.".
no_text_content(Config) ->
    %% A turn that carries no text at all is not an empty answer.
    {ok, Stream} = anthropic_client_messages:stream(client(Config), params()),
    {error, no_text_content} = anthropic_message_stream:get_final_text(Stream).

-doc "an `error` event gives `{error, {api_error, Body}}`.".
api_error_event(Config) ->
    %% The events that arrived before the error are handed out first.
    {ok, Stream} = anthropic_client_messages:create(client(Config), stream_params()),
    {{error, {api_error, #{<<"error">> := #{<<"type">> := <<"overloaded_error">>}}}}, [
        #{<<"type">> := <<"message_start">>}
    ]} = drain(fun anthropic_stream:next/1, Stream).

-doc "a non-2xx answer, which the API does not stream, gives `{error, {http_error, ...}}`.".
http_error(Config) ->
    {error,
        {http_error, #{
            status := 401,
            body := #{<<"error">> := #{<<"type">> := <<"authentication_error">>}}
        }}} = anthropic_client_messages:create(client(Config), stream_params()),
    {error, {http_error, #{status := 401}}} = anthropic_client_messages:stream(
        client(Config), params()
    ).

-doc "a 200 that is not a `text/event-stream` does not open a stream.".
wrong_content_type(Config) ->
    {error, {invalid_content_type, "text/html"}} =
        anthropic_client_messages:create(client(Config), stream_params()),
    {error, {invalid_content_type, "text/html"}} =
        anthropic_client_messages:stream(client(Config), params()).

-doc "`text/event-stream; charset=utf-8` opens a stream.".
content_type_parameters(Config) ->
    {ok, Stream} = anthropic_client_messages:create(client(Config), stream_params()),
    {_, [#{<<"type">> := <<"message_start">>} | _]} = drain(fun anthropic_stream:next/1, Stream).

%% A redirect is returned as an error, never followed: the server in `Location`
%% (the one of the case) gets neither the API key nor the body.
-doc "a 301, 302, 303, 307 or 308 to another origin does not open a stream: it gives `{http_error, ...}` and the server it points to gets no request.".
redirect(Config) ->
    Target = proplists:get_value(server, Config),
    CertsDir = filename:join(filename:dirname(code:which(?MODULE)), "anthropic_https_SUITE_data"),
    Location = (maps:get(base_url, client(Config))) ++ "/v1/messages",
    lists:foreach(
        fun(Code) ->
            {ok, Redirector, Port} =
                anthropic_https_server:start(CertsDir, {Code, [{"location", Location}], <<>>}),
            Client = (client(Config))#{base_url := "https://127.0.0.1:" ++ integer_to_list(Port)},
            {error, {http_error, #{status := Code}}} =
                anthropic_client_messages:create(Client, stream_params()),
            {error, {http_error, #{status := Code}}} =
                anthropic_client_messages:stream(Client, params()),
            ok = anthropic_https_server:stop(Redirector)
        end,
        [301, 302, 303, 307, 308]
    ),
    [] = anthropic_https_server:requests(Target).

-doc "`{error, _}` is returned and the server gets no request.".
missing_fields(Config) ->
    lists:foreach(
        fun(Field) ->
            {error, _} = anthropic_client_messages:stream(
                client(Config), maps:remove(Field, params())
            ),
            ok
        end,
        [model, max_tokens, messages]
    ),
    [] = anthropic_https_server:requests(proplists:get_value(server, Config)).

-doc "the decoder keeps a half-received event until the rest of it arrives.".
sse_split_chunks(_) ->
    Decoder = anthropic_sse:new(),
    {[], Half} = anthropic_sse:decode(<<"event: message_stop\ndata: {\"ty">>, Decoder),
    {[Event], Empty} = anthropic_sse:decode(<<"pe\": \"message_stop\"}\n\n">>, Half),
    #{event := <<"message_stop">>, data := <<"{\"type\": \"message_stop\"}">>} = Event,
    %% A comment and a `\r\n` line ending are understood, and the buffer is empty again.
    {[#{event := <<"ping">>, data := <<>>}], _} =
        anthropic_sse:decode(<<": keep alive\r\nevent: ping\r\n\r\n">>, Empty),
    %% A bare `\r` ends a line too, once the next chunk shows no `\n` follows it.
    {[], CrPending} = anthropic_sse:decode(<<"event: ping\r\r">>, Empty),
    {[#{event := <<"ping">>}], _} = anthropic_sse:decode(<<"event: next">>, CrPending),
    %% A `\r\n` split over two chunks is a single line end, not an empty line.
    {[], CrLfPending} = anthropic_sse:decode(<<"event: ping\r">>, Empty),
    {[], _} = anthropic_sse:decode(<<"\n">>, CrLfPending).

-doc "an event before `message_start` is an error rather than a half-built message, and a repeated `message_start` keeps the snapshot.".
accumulate_without_message_start(_) ->
    Event = #{<<"type">> => <<"content_block_stop">>, <<"index">> => 0},
    {error, {unexpected_event, <<"content_block_stop">>}} =
        anthropic_message_accumulator:accumulate(Event, undefined),
    %% A repeated message_start does not throw away what was accumulated.
    {ok, Snapshot} = anthropic_message_accumulator:accumulate(message_start(), undefined),
    Started = Snapshot#{<<"content">> => [#{<<"type">> => <<"text">>, <<"text">> => <<"Hi">>}]},
    {ok, Started} = anthropic_message_accumulator:accumulate(message_start(), Started).

-doc "a delta sent to a block of another type is ignored and derives no event; one sent to a block that never started is an error.".
mismatched_delta(_) ->
    Snapshot = #{<<"content">> => [#{<<"type">> => <<"tool_use">>, <<"input">> => #{}}]},
    Delta = text_delta(0, <<"Hello">>),
    {ok, Snapshot} = anthropic_message_accumulator:accumulate(Delta, Snapshot),
    [Delta] = anthropic_message_accumulator:build_events(Delta, Snapshot),
    %% A delta for a block that never started is an error, whatever its index.
    lists:foreach(
        fun(Index) ->
            {error, {unknown_content_block, Index}} =
                anthropic_message_accumulator:accumulate(text_delta(Index, <<"Hello">>), Snapshot),
            ok
        end,
        [1, -1]
    ).

-doc "an answer that ends after `message_start` is `{error, {incomplete_message, Snapshot}}`, not a final message.".
only_message_start(Config) ->
    {ok, Stream} = anthropic_client_messages:stream(client(Config), params()),
    {error, {incomplete_message, #{<<"content">> := [], <<"stop_reason">> := null}}} =
        anthropic_message_stream:get_final_message(Stream).

-doc "an answer cut after a text delta is an error for `get_final_message/1` and `get_final_text/1`, and the partial text stays in the snapshot of the error and of the stream.".
cut_after_text_delta(Config) ->
    {ok, Stream} = anthropic_client_messages:stream(client(Config), params()),
    {{error, {incomplete_message, #{<<"content">> := [#{<<"text">> := <<"Hello">>}]}}}, _} =
        drain(fun anthropic_message_stream:next/1, Stream),
    {ok, Stream1} = anthropic_client_messages:stream(client(Config), params()),
    {error, {incomplete_message, _}} = anthropic_message_stream:get_final_text(Stream1),
    %% Cancelling keeps the partial snapshot readable.
    {ok, Stream2} = anthropic_client_messages:stream(client(Config), params()),
    Stream3 = skip_to_text(Stream2),
    ok = anthropic_message_stream:close(Stream3),
    #{<<"content">> := [#{<<"text">> := <<"Hello">>}]} =
        anthropic_message_stream:current_message_snapshot(Stream3).

-doc "an answer cut inside a tool call is an error too.".
cut_before_tool_input_complete(Config) ->
    {ok, Stream} = anthropic_client_messages:stream(client(Config), params()),
    {error, {incomplete_message, #{<<"content">> := [#{partial_json := <<"{\"city\":">>}]}}} =
        anthropic_message_stream:get_final_message(Stream).

-doc "`message_stop` before the `content_block_stop` of a tool call is `{error, {incomplete_tool_input, Index}}`.".
message_stop_with_open_tool_input(Config) ->
    {ok, Stream} = anthropic_client_messages:stream(client(Config), params()),
    {error, {incomplete_tool_input, 0}} = anthropic_message_stream:get_final_message(Stream).

%% ===================
%% Helpers
%% ===================

client(Config) ->
    proplists:get_value(client, Config).

params() ->
    #{
        model => <<"claude-haiku-4-5-20251001">>,
        max_tokens => 1024,
        messages => [#{role => <<"user">>, content => <<"What is the weather?">>}]
    }.

stream_params() ->
    (params())#{stream => true}.

%% The one request the server got is a streaming `POST /v1/messages`: `accept`
%% is `text/event-stream` and the JSON body is `stream_params()`.
assert_stream_request(Config) ->
    [#{method := "POST", uri := "/v1/messages", headers := Headers, body := Body}] =
        anthropic_https_server:requests(proplists:get_value(server, Config)),
    "application/json" = proplists:get_value("content-type", Headers),
    "text/event-stream" = proplists:get_value("accept", Headers),
    "sk-ant-test" = proplists:get_value("x-api-key", Headers),
    "2023-06-01" = proplists:get_value("anthropic-version", Headers),
    %% Decoded, so the order of the keys does not matter. Bound first, so a
    %% mismatch shows both sides in the badmatch.
    Expected = json:decode(iolist_to_binary(json:encode(stream_params()))),
    Expected = json:decode(Body),
    ok.

read_message(Client) ->
    {ok, Stream} = anthropic_client_messages:stream(Client, params()),
    anthropic_message_stream:get_final_message(Stream).

%% Reads a stream with `Next` to its end: `{eos | Error, Items}`.
drain(Next, Stream) ->
    drain(Next, Stream, []).

drain(Next, Stream, Acc) ->
    case Next(Stream) of
        {ok, Item, Stream1} -> drain(Next, Stream1, [Item | Acc]);
        End -> {End, lists:reverse(Acc)}
    end.

%% The type of a message stream item: an atom if derived, a binary if raw.
item_type(#{type := Type}) ->
    Type;
item_type(#{<<"type">> := Type}) ->
    Type.

%% Reads a message stream to its end, as the example in API.md does:
%% `{ok, Texts, Message}`.
text_and_message(Stream, Texts) ->
    case anthropic_message_stream:next(Stream) of
        {ok, #{type := text, text := Text}, Next} ->
            text_and_message(Next, [Text | Texts]);
        {ok, _, Next} ->
            text_and_message(Next, Texts);
        eos ->
            {ok, lists:reverse(Texts), anthropic_message_stream:current_message_snapshot(Stream)};
        {error, _} = Error ->
            Error
    end.

%% Waits for the server to see the connection closed by the client.
peer_closed() ->
    receive
        {anthropic_stream_server, peer_closed} -> ok
    after 3000 ->
        ct:fail(connection_not_closed)
    end.

%% The TLS alert a request failed with, whichever way `httpc` reports it.
tls_alert({error, {failed_connect, Details}}) ->
    [Alert] = [Alert || {inet, _, {tls_alert, {Alert, _}}} <- Details],
    Alert.

%% Reads a message stream up to and with its first `text` event.
skip_to_text(Stream) ->
    case anthropic_message_stream:next(Stream) of
        {ok, #{type := text}, Stream1} -> Stream1;
        {ok, _, Stream1} -> skip_to_text(Stream1)
    end.

%% ===================
%% Canned answers
%% ===================

%% Each case gets the answer it needs. The streamed ones come from
%% `anthropic_stream_server`, the others, which the API does not stream, from
%% `anthropic_https_server`.
start_server(api_error_event, CertsDir) ->
    anthropic_stream_server:start(CertsDir, [
        event(<<"message_start">>, message_start()),
        event(<<"error">>, #{
            <<"type">> => <<"error">>,
            <<"error">> => #{
                <<"type">> => <<"overloaded_error">>, <<"message">> => <<"Overloaded">>
            }
        })
    ]);
start_server(no_text_content, CertsDir) ->
    anthropic_stream_server:start(CertsDir, [
        event(<<"message_start">>, message_start()),
        event(<<"content_block_start">>, #{
            <<"type">> => <<"content_block_start">>,
            <<"index">> => 0,
            <<"content_block">> => #{
                <<"type">> => <<"tool_use">>, <<"name">> => <<"get_weather">>, <<"input">> => #{}
            }
        }),
        event(<<"content_block_stop">>, #{<<"type">> => <<"content_block_stop">>, <<"index">> => 0}),
        event(<<"message_stop">>, #{<<"type">> => <<"message_stop">>})
    ]);
start_server(only_message_start, CertsDir) ->
    anthropic_stream_server:start(CertsDir, [event(<<"message_start">>, message_start())]);
start_server(cut_after_text_delta, CertsDir) ->
    anthropic_stream_server:start(CertsDir, lists:sublist(message_events(), 3));
start_server(cut_before_tool_input_complete, CertsDir) ->
    anthropic_stream_server:start(CertsDir, tool_events());
start_server(message_stop_with_open_tool_input, CertsDir) ->
    anthropic_stream_server:start(
        CertsDir, tool_events() ++ [event(<<"message_stop">>, #{<<"type">> => <<"message_stop">>})]
    );
start_server(http_error, CertsDir) ->
    anthropic_https_server:start(
        CertsDir,
        json_response(401, #{
            <<"type">> => <<"error">>,
            <<"error">> => #{
                <<"type">> => <<"authentication_error">>, <<"message">> => <<"invalid x-api-key">>
            }
        })
    );
start_server(wrong_content_type, CertsDir) ->
    anthropic_https_server:start(
        CertsDir, {200, [{content_type, "text/html"}], <<"<html>proxy error</html>">>}
    );
start_server(content_type_parameters, CertsDir) ->
    anthropic_https_server:start(CertsDir, {
        200,
        [{content_type, "Text/Event-Stream; charset=utf-8"}],
        iolist_to_binary(message_events())
    });
start_server(Case, CertsDir) when Case =:= redirect; Case =:= missing_fields ->
    anthropic_https_server:start(CertsDir, json_response(200, #{}));
start_server(text_stream_fun_raises, CertsDir) ->
    anthropic_stream_server:start(CertsDir, message_events() ++ [await_close]);
start_server(timeout_before_start, CertsDir) ->
    anthropic_stream_server:start(CertsDir, [{delay, 500}, await_close]);
start_server(idle_timeout, CertsDir) ->
    [Start, BlockStart | _] = message_events(),
    anthropic_stream_server:start(CertsDir, [headers, {delay, 100}, Start, BlockStart, await_close]);
start_server(slow_stream, CertsDir) ->
    anthropic_stream_server:start(CertsDir, [
        Step
     || Event <- message_events(), Step <- [{delay, 100}, Event]
    ]);
start_server(split_parts, CertsDir) ->
    anthropic_stream_server:start(CertsDir, split_events());
start_server(malformed_event, CertsDir) ->
    anthropic_stream_server:start(CertsDir, [
        event(<<"message_start">>, message_start()),
        <<"event: content_block_start\ndata: {not json\n\n">>
    ]);
start_server(closed_before_start, CertsDir) ->
    anthropic_stream_server:start(CertsDir, [close]);
start_server(connection_interrupted, CertsDir) ->
    %% The pauses let the client read `message_start` before the close.
    anthropic_stream_server:start(CertsDir, [
        headers, {delay, 100}, event(<<"message_start">>, message_start()), {delay, 300}, close
    ]);
start_server(untrusted_ca, CertsDir) ->
    anthropic_stream_server:start(CertsDir, "untrusted-cert.pem", message_events());
start_server(hostname_mismatch, CertsDir) ->
    anthropic_stream_server:start(CertsDir, "mismatch-cert.pem", message_events());
start_server(cancel_then_new_stream, CertsDir) ->
    [Start | Rest] = message_events(),
    anthropic_stream_server:start(CertsDir, [Start, {delay, 100} | Rest]);
start_server(_, CertsDir) ->
    anthropic_stream_server:start(CertsDir, message_events()).

%% A text answer sent in parts that cut an SSE line, the blank line that ends
%% an event and a UTF-8 character, with a pause between them.
split_events() ->
    Delta = event(<<"content_block_delta">>, text_delta(0, <<"Café costs €5"/utf8>>)),
    {Pos, _} = binary:match(Delta, <<"€"/utf8>>),
    %% `Pos + 1` is inside the three bytes of `€`, `byte_size - 1` between the two `\n`.
    Cuts = [10, Pos + 1, byte_size(Delta) - 1],
    Parts = [
        binary:part(Delta, From, To - From)
     || {From, To} <- lists:zip([0 | Cuts], Cuts ++ [byte_size(Delta)])
    ],
    [
        event(<<"message_start">>, message_start()),
        event(<<"content_block_start">>, #{
            <<"type">> => <<"content_block_start">>,
            <<"index">> => 0,
            <<"content_block">> => #{<<"type">> => <<"text">>, <<"text">> => <<>>}
        })
    ] ++ [Step || Part <- Parts, Step <- [{delay, 50}, Part]] ++
        [
            event(<<"content_block_stop">>, #{
                <<"type">> => <<"content_block_stop">>, <<"index">> => 0
            }),
            event(<<"message_stop">>, #{<<"type">> => <<"message_stop">>})
        ].

%% The events of one answer: a text block, a tool call and the final usage,
%% with a `ping` in between, which the SDK drops.
message_events() ->
    [
        event(<<"message_start">>, message_start()),
        event(<<"content_block_start">>, #{
            <<"type">> => <<"content_block_start">>,
            <<"index">> => 0,
            <<"content_block">> => #{<<"type">> => <<"text">>, <<"text">> => <<>>}
        }),
        event(<<"content_block_delta">>, text_delta(0, <<"Hello">>)),
        event(<<"ping">>, #{<<"type">> => <<"ping">>}),
        event(<<"content_block_delta">>, text_delta(0, <<" there!">>)),
        event(<<"content_block_stop">>, #{<<"type">> => <<"content_block_stop">>, <<"index">> => 0}),
        event(<<"content_block_start">>, #{
            <<"type">> => <<"content_block_start">>,
            <<"index">> => 1,
            <<"content_block">> => #{
                <<"type">> => <<"tool_use">>,
                <<"id">> => <<"toolu_01T1x1fJ34qAmk2tNTrN7Up6">>,
                <<"name">> => <<"get_weather">>,
                <<"input">> => #{}
            }
        }),
        event(<<"content_block_delta">>, json_delta(1, <<"{\"city\":">>)),
        event(<<"content_block_delta">>, json_delta(1, <<" \"Lviv\"}">>)),
        event(<<"content_block_stop">>, #{<<"type">> => <<"content_block_stop">>, <<"index">> => 1}),
        event(<<"message_delta">>, #{
            <<"type">> => <<"message_delta">>,
            <<"delta">> => #{
                <<"stop_reason">> => <<"tool_use">>,
                <<"stop_sequence">> => null,
                <<"container">> => null
            },
            %% Only the counts that apply are sent; input_tokens must survive.
            <<"usage">> => #{<<"output_tokens">> => 42, <<"input_tokens">> => null}
        }),
        event(<<"message_stop">>, #{<<"type">> => <<"message_stop">>})
    ].

%% A tool call that started and got half of its input, with no stop.
tool_events() ->
    [
        event(<<"message_start">>, message_start()),
        event(<<"content_block_start">>, #{
            <<"type">> => <<"content_block_start">>,
            <<"index">> => 0,
            <<"content_block">> => #{
                <<"type">> => <<"tool_use">>, <<"name">> => <<"get_weather">>, <<"input">> => #{}
            }
        }),
        event(<<"content_block_delta">>, json_delta(0, <<"{\"city\":">>))
    ].

message_start() ->
    #{
        <<"type">> => <<"message_start">>,
        <<"message">> => #{
            <<"id">> => <<"msg_011Cg7Y2g7E7nBAqVAqpNQau">>,
            <<"type">> => <<"message">>,
            <<"role">> => <<"assistant">>,
            <<"model">> => <<"claude-haiku-4-5-20251001">>,
            <<"content">> => [],
            <<"stop_reason">> => null,
            <<"stop_sequence">> => null,
            <<"usage">> => #{<<"input_tokens">> => 13, <<"output_tokens">> => 1}
        }
    }.

text_delta(Index, Text) ->
    #{
        <<"type">> => <<"content_block_delta">>,
        <<"index">> => Index,
        <<"delta">> => #{<<"type">> => <<"text_delta">>, <<"text">> => Text}
    }.

json_delta(Index, Json) ->
    #{
        <<"type">> => <<"content_block_delta">>,
        <<"index">> => Index,
        <<"delta">> => #{<<"type">> => <<"input_json_delta">>, <<"partial_json">> => Json}
    }.

event(Name, Data) ->
    iolist_to_binary([<<"event: ">>, Name, <<"\ndata: ">>, json:encode(Data), <<"\n\n">>]).

json_response(Code, Body) ->
    {Code, [{content_type, "application/json"}], json:encode(Body)}.
