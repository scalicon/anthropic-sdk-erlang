%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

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
    malformed_block_release/1,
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
    raw_wire_metadata/1,
    malformed_utf8/1,
    observer_read/1,
    observer_failed/1,
    observer_closed/1,
    sse_middleware/1,
    sse_short_circuit/1,
    message_close_owner/1,
    parsed_metadata_only/1,
    partial_json_prefixes/1,
    beta_resource_event_replay/1,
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
        partial_json_prefixes,
        beta_resource_event_replay,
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
        malformed_block_release,
        get_final_message,
        raw_events,
        raw_wire_metadata,
        malformed_utf8,
        observer_read,
        observer_failed,
        observer_closed,
        sse_middleware,
        sse_short_circuit,
        message_close_owner,
        parsed_metadata_only,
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
    Options =
        case Case of
            malformed_block_release ->
                #{transport_limits => #{max_requests => 1}, max_retries => 0};
            _ ->
                #{}
        end,
    {ok, Client} = anthropic_client:new(Options#{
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
    anthropic_https_fixture:stop(proplists:get_value(server, Config)).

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
    erlang:trace_pattern({anthropic_http, close_stream, 1}, true, [local]),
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
        {traced, {anthropic_http, close_stream, [_]}} -> ok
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
    [] = anthropic_https_fixture:requests(proplists:get_value(server, Config)).

-doc "a stream closed early and a late message of another request do not reach the stream opened next.".
cancel_then_new_stream(Config) ->
    {ok, Stream} = anthropic_client_messages:create(client(Config), stream_params()),
    {ok, #{<<"type">> := <<"message_start">>}, Stream1} = anthropic_stream:next(Stream),
    ok = anthropic_stream:close(Stream1),
    {messages, []} = process_info(self(), messages),
    %% A message of a request this process knows nothing about, such as a late transport delivery, is left alone.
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
    Location = (maps:get(base_url, anthropic_client:config(client(Config)))) ++ "/v1/messages",
    lists:foreach(
        fun(Code) ->
            {ok, Redirector, Port} =
                anthropic_https_fixture:start_response(
                    CertsDir, {Code, [{"location", Location}], <<>>}
                ),
            {ok, Client} = anthropic_client:with_options(client(Config), #{
                base_url => "https://127.0.0.1:" ++ integer_to_list(Port)
            }),
            {error, {http_error, #{status := Code}}} =
                anthropic_client_messages:create(Client, stream_params()),
            {error, {http_error, #{status := Code}}} =
                anthropic_client_messages:stream(Client, params()),
            ok = anthropic_https_fixture:stop(Redirector)
        end,
        [301, 302, 303, 307, 308]
    ),
    [] = anthropic_https_fixture:requests(Target).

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
    [] = anthropic_https_fixture:requests(proplists:get_value(server, Config)).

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
        anthropic_https_fixture:requests(proplists:get_value(server, Config)),
    "application/json" = proplists:get_value("content-type", Headers),
    "text/event-stream" = proplists:get_value("accept", Headers),
    "Bearer sk-ant-test" = proplists:get_value("authorization", Headers),
    undefined = proplists:get_value("x-api-key", Headers),
    "2026-10-21" = proplists:get_value("anthropic-version", Headers),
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
        {anthropic_https_fixture, peer_closed} -> ok
    after 3000 ->
        ct:fail(connection_not_closed)
    end.

%% The TLS alert a request failed with, as retained by the Gun error boundary.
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
start_server(sse_middleware, CertsDir) ->
    anthropic_https_fixture:start_stream(CertsDir, [
        <<"event: fixture\ndata: {}\n\n">>, await_close
    ]);
start_server(observer_read, CertsDir) ->
    anthropic_https_fixture:start_stream(CertsDir, [
        <<"event: ping\ndata: {}\n\nevent: fixture\ndata: {}\n\n">>
    ]);
start_server(observer_failed, CertsDir) ->
    anthropic_https_fixture:start_stream(CertsDir, [
        <<"event: fixture\ndata: malformed\n\n">>, await_close
    ]);
start_server(observer_closed, CertsDir) ->
    anthropic_https_fixture:start_stream(CertsDir, [headers, await_close]);
start_server(malformed_utf8, CertsDir) ->
    anthropic_https_fixture:start_stream(CertsDir, [
        <<"event: fixture\ndata: ", 195>>,
        <<169, "\n\n: invalid", 255, "\n\n">>,
        await_close
    ]);
start_server(parsed_metadata_only, CertsDir) ->
    anthropic_https_fixture:start_stream(CertsDir, [
        <<"id: first\nretry: 25\n\n">>,
        event(<<"message_stop">>, #{<<"type">> => <<"message_stop">>})
    ]);
start_server(raw_wire_metadata, CertsDir) ->
    anthropic_https_fixture:start_stream(CertsDir, [
        <<": fixture\r\nid: first\r\nretry: 25\r\nevent: ping\r">>,
        <<"\n\r\nevent: fixture\rdata: not-json\runknown: retained\r\r">>
    ]);
start_server(api_error_event, CertsDir) ->
    anthropic_https_fixture:start_stream(CertsDir, [
        event(<<"message_start">>, message_start()),
        event(<<"error">>, #{
            <<"type">> => <<"error">>,
            <<"error">> => #{
                <<"type">> => <<"overloaded_error">>, <<"message">> => <<"Overloaded">>
            }
        })
    ]);
start_server(no_text_content, CertsDir) ->
    anthropic_https_fixture:start_stream(CertsDir, [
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
    anthropic_https_fixture:start_stream(CertsDir, [event(<<"message_start">>, message_start())]);
start_server(cut_after_text_delta, CertsDir) ->
    anthropic_https_fixture:start_stream(CertsDir, lists:sublist(message_events(), 3));
start_server(cut_before_tool_input_complete, CertsDir) ->
    anthropic_https_fixture:start_stream(CertsDir, tool_events());
start_server(message_stop_with_open_tool_input, CertsDir) ->
    anthropic_https_fixture:start_stream(
        CertsDir, tool_events() ++ [event(<<"message_stop">>, #{<<"type">> => <<"message_stop">>})]
    );
start_server(http_error, CertsDir) ->
    anthropic_https_fixture:start_response(
        CertsDir,
        json_response(401, #{
            <<"type">> => <<"error">>,
            <<"error">> => #{
                <<"type">> => <<"authentication_error">>, <<"message">> => <<"invalid x-api-key">>
            }
        })
    );
start_server(wrong_content_type, CertsDir) ->
    anthropic_https_fixture:start_response(
        CertsDir, {200, [{content_type, "text/html"}], <<"<html>proxy error</html>">>}
    );
start_server(content_type_parameters, CertsDir) ->
    anthropic_https_fixture:start_response(CertsDir, {
        200,
        [{content_type, "Text/Event-Stream; charset=utf-8"}],
        iolist_to_binary(message_events())
    });
start_server(Case, CertsDir) when Case =:= redirect; Case =:= missing_fields ->
    anthropic_https_fixture:start_response(CertsDir, json_response(200, #{}));
start_server(text_stream_fun_raises, CertsDir) ->
    anthropic_https_fixture:start_stream(CertsDir, message_events() ++ [await_close]);
start_server(timeout_before_start, CertsDir) ->
    anthropic_https_fixture:start_stream(CertsDir, [{delay, 500}, await_close]);
start_server(idle_timeout, CertsDir) ->
    [Start, BlockStart | _] = message_events(),
    anthropic_https_fixture:start_stream(CertsDir, [
        headers, {delay, 100}, Start, BlockStart, await_close
    ]);
start_server(slow_stream, CertsDir) ->
    anthropic_https_fixture:start_stream(CertsDir, [
        Step
     || Event <- message_events(), Step <- [{delay, 100}, Event]
    ]);
start_server(split_parts, CertsDir) ->
    anthropic_https_fixture:start_stream(CertsDir, split_events());
start_server(malformed_event, CertsDir) ->
    anthropic_https_fixture:start_stream(CertsDir, [
        event(<<"message_start">>, message_start()),
        <<"event: content_block_start\ndata: {not json\n\n">>
    ]);
start_server(closed_before_start, CertsDir) ->
    anthropic_https_fixture:start_stream(CertsDir, [close]);
start_server(connection_interrupted, CertsDir) ->
    %% The pauses let the client read `message_start` before the close.
    anthropic_https_fixture:start_stream(CertsDir, [
        headers, {delay, 100}, event(<<"message_start">>, message_start()), {delay, 300}, close
    ]);
start_server(untrusted_ca, CertsDir) ->
    anthropic_https_fixture:start_stream(CertsDir, "untrusted-cert.pem", message_events());
start_server(hostname_mismatch, CertsDir) ->
    anthropic_https_fixture:start_stream(CertsDir, "mismatch-cert.pem", message_events());
start_server(cancel_then_new_stream, CertsDir) ->
    [Start | Rest] = message_events(),
    anthropic_https_fixture:start_stream(CertsDir, [Start, {delay, 100} | Rest]);
start_server(malformed_block_release, CertsDir) ->
    Bad = #{
        <<"type">> => <<"content_block_start">>,
        <<"index">> => 0,
        <<"content_block">> => #{<<"type">> => <<"text">>, <<"text">> => null}
    },
    anthropic_https_fixture:start_stream(CertsDir, [
        event(<<"message_start">>, message_start()),
        event(<<"content_block_start">>, Bad),
        await_close
    ]);
start_server(_, CertsDir) ->
    anthropic_https_fixture:start_stream(CertsDir, message_events()).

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

-doc "Raw pull keeps ping, non-JSON data, id/retry and original lines across mixed delimiters.".
-spec raw_wire_metadata(list()) -> ok.
raw_wire_metadata(Config) ->
    {ok, Stream} = anthropic_client_messages:create(client(Config), stream_params()),
    {ok,
        #{
            event := <<"ping">>,
            id := <<"first">>,
            retry := 25,
            data := <<>>,
            raw := [<<": fixture">>, <<"id: first">>, <<"retry: 25">>, <<"event: ping">>]
        },
        Next} =
        anthropic_stream:next_raw(Stream),
    {ok,
        #{
            event := <<"fixture">>,
            id := <<"first">>,
            retry := undefined,
            data := <<"not-json">>,
            raw := [<<"event: fixture">>, <<"data: not-json">>, <<"unknown: retained">>]
        },
        Last} =
        anthropic_stream:next_raw(Next),
    eos = anthropic_stream:next_raw(Last),
    ok = anthropic_stream:close(Last).

-doc "A split UTF-8 character is valid, but malformed bytes in a comment terminate the stream and release the peer.".
-spec malformed_utf8(list()) -> ok.
malformed_utf8(Config) ->
    {ok, Stream} = anthropic_client_messages:create(client(Config), stream_params()),
    {ok, #{data := <<195, 169>>}, Next} = anthropic_stream:next_raw(Stream),
    {error, invalid_utf8} = anthropic_stream:next_raw(Next),
    peer_closed().

-doc "Observe begin, decoded items and read in order, with no extra terminal event on close.".
-spec observer_read(list()) -> ok.
observer_read(Config) ->
    Stream = observed_stream(Config),
    {ok, #{<<"type">> := <<"fixture">>}, Next} = anthropic_stream:next(Stream),
    eos = anthropic_stream:next(Next),
    ok = anthropic_stream:close(Next),
    expect_observer([
        #{event => stream_start}, #{event => stream_item}, #{event => stream_stop, outcome => read}
    ]).

-doc "Observe a parsed failure only after the lease was released.".
-spec observer_failed(list()) -> ok.
observer_failed(Config) ->
    Stream = observed_stream(Config),
    {error, {invalid_event, <<"malformed">>}} = anthropic_stream:next(Stream),
    peer_closed(),
    expect_observer([#{event => stream_start}, #{event => stream_stop, outcome => failed}]).

-doc "Closing without reading emits one closed outcome and no start or item.".
-spec observer_closed(list()) -> ok.
observer_closed(Config) ->
    Stream = observed_stream(Config),
    ok = anthropic_stream:close(Stream),
    peer_closed(),
    expect_observer([#{event => stream_stop, outcome => closed}]).

-doc "Open a real TLS fixture stream with a hook that records only trace metadata.".
-spec observed_stream(list()) -> anthropic_stream:stream().
observed_stream(Config) ->
    Test = self(),
    Hook = fun
        (#{event := Kind} = Event) when
            Kind =:= stream_start; Kind =:= stream_item; Kind =:= stream_stop
        ->
            Test ! {observe, Event},
            ok;
        (_) ->
            ok
    end,
    {ok, Client} = anthropic_client:copy(client(Config), #{tracing => Hook}),
    {ok, Stream} = anthropic_client_messages:create(Client, stream_params()),
    Stream.

-doc "Check event order, identity and absence of a duplicate terminal notification.".
-spec expect_observer([
    #{event := stream_start | stream_item | stream_stop, outcome => read | failed | closed}, ...
]) -> ok.
expect_observer(Expected) ->
    Events = [
        receive
            {observe, Event} -> Event
        after 1000 -> error(missing_trace)
        end
     || _ <- Expected
    ],
    [#{request_id := Ref} | _] = Events,
    true = lists:all(fun(#{request_id := Id, method := post}) -> Id =:= Ref end, Events),
    Expected = [maps:without([request_id, method], Event) || Event <- Events],
    receive
        {observe, Extra} -> error({extra_trace, Extra})
    after 0 -> ok
    end.

-doc "Run SSE middleware with a one-shot continuation and apply URL/default/rewrite query layers.".
-spec sse_middleware(list()) -> ok.
sse_middleware(Config) ->
    Test = self(),
    Hook = fun(#{retries_taken := 0} = Request, Next) ->
        Changed = Request#{
            path := <<"/v1/messages?existing=yes">>,
            query => [
                #{name => <<"repeat">>, value => <<"one">>},
                #{name => <<"repeat">>, value => <<"two">>},
                #{name => <<"remove">>, value => omit}
            ]
        },
        {ok, #{status := 200, body := {stream, _}}} = Response = Next(Changed),
        {error, {callback_failed, middleware}} = Next(Changed),
        Test ! sse_opened,
        Response
    end,
    #{base_url := Base} = anthropic_client:config(client(Config)),
    {ok, Client} = anthropic_client:copy(client(Config), #{
        base_url => Base ++ "/prefix",
        middleware => [Hook],
        default_query => [
            #{name => <<"default">>, value => <<"yes">>},
            #{name => <<"remove">>, value => <<"no">>}
        ]
    }),
    {ok, Stream} = anthropic_client_messages:create(Client, stream_params()),
    receive
        sse_opened -> ok
    after 0 -> error(sse_middleware_not_called)
    end,
    {ok, #{<<"type">> := <<"fixture">>}, Next} = anthropic_stream:next(Stream),
    ok = anthropic_stream:close(Next),
    [#{uri := "/prefix/v1/messages?existing=yes&default=yes&repeat=one&repeat=two"}] =
        anthropic_https_fixture:requests(proplists:get_value(server, Config)),
    ok.

-doc "Use an explicit middleware SSE response without wire I/O, and reject protected rewrites.".
-spec sse_short_circuit(list()) -> ok.
sse_short_circuit(Config) ->
    Test = self(),
    Synthetic = fun(_, _) ->
        {ok, #{
            status => 200,
            headers => [#{name => <<"content-type">>, value => <<"text/event-stream">>}],
            body => <<"event: fixture\ndata: {}\n\n">>
        }}
    end,
    Trace = fun(Event) ->
        Test ! {sse_trace, Event},
        ok
    end,
    {ok, View} = anthropic_client:copy(client(Config), #{
        middleware => [Synthetic], tracing => Trace
    }),
    {ok, Stream} = anthropic_client_messages:create(View, stream_params()),
    {ok, #{<<"type">> := <<"fixture">>}, Next} = anthropic_stream:next(Stream),
    eos = anthropic_stream:next(Next),
    ok = anthropic_stream:close(Next),
    receive
        {sse_trace, #{event := attempt_stop, wire := false}} -> ok
    after 1000 -> error(short_circuit_marked_as_wire)
    end,
    Invalid = fun(R, Continue) ->
        Continue(R#{headers => [#{name => <<"Authorization">>, value => <<"bad">>}]})
    end,
    {ok, Rejected} = anthropic_client:copy(client(Config), #{middleware => [Invalid]}),
    {error, {invalid_option, headers}} = anthropic_client_messages:create(
        Rejected, stream_params()
    ),
    Closing = fun(R, Continue) ->
        ok = anthropic_client:close(client(Config)),
        Continue(R)
    end,
    {ok, ClosingView} = anthropic_client:copy(client(Config), #{middleware => [Closing]}),
    {error, cancelled} = anthropic_client_messages:create(ClosingView, stream_params()),
    [] = anthropic_https_fixture:requests(proplists:get_value(server, Config)),
    ok.

-doc "The public accumulated stream close returns an ownership error to a foreign process.".
-spec message_close_owner(list()) -> ok.
message_close_owner(Config) ->
    {ok, Stream} = anthropic_client_messages:stream(client(Config), params()),
    Test = self(),
    spawn(fun() -> Test ! {foreign_close, anthropic_message_stream:close(Stream)} end),
    receive
        {foreign_close, {error, invalid_stream_owner}} -> ok
    after 1000 -> error(no_ownership_error)
    end,
    ok = anthropic_message_stream:close(Stream).

-doc "Parsed mode skips frames that contain only SSE metadata.".
-spec parsed_metadata_only(list()) -> ok.
parsed_metadata_only(Config) ->
    {ok, Stream} = anthropic_client_messages:create(client(Config), stream_params()),
    {ok, #{<<"type">> := <<"message_stop">>}, Last} = anthropic_stream:next(Stream),
    eos = anthropic_stream:next(Last),
    ok.

-doc "Release the only admission slot on malformed input and replay the error without reading again.".
-spec malformed_block_release(list()) -> ok.
malformed_block_release(Config) ->
    Client = client(Config),
    {ok, Stream} = anthropic_client_messages:stream(Client, params()),
    Failure =
        {error,
            {stream_error, #{
                reason := {invalid_stream_event, <<"content_block_start">>}, cleanup := confirmed
            }}} = anthropic_message_stream:get_final_message(Stream),
    Failure = anthropic_message_stream:next(Stream),
    {ok, Next} = anthropic_client_messages:stream(Client, params()),
    Failure = anthropic_message_stream:get_final_message(Next),
    ok.

-doc "Compare native text and tool prefix decoding with pinned jiter observations and limits.".
-spec partial_json_prefixes(list()) -> ok.
partial_json_prefixes(_) ->
    Error = {error, invalid_partial_json},
    Vectors = [
        {<<>>, Error, Error},
        {<<"{">>, {ok, #{}}, {ok, #{}}},
        {<<"{\"s\":\"abc">>, {ok, #{<<"s">> => <<"abc">>}}, {ok, #{}}},
        {<<"{\"s\":\"abc\\">>, {ok, #{<<"s">> => <<"abc">>}}, {ok, #{}}},
        {<<"{\"s\":\"abc\\u12">>, {ok, #{<<"s">> => <<"abc">>}}, {ok, #{}}},
        {<<"{\"n\":12e">>, {ok, #{}}, {ok, #{}}},
        {<<"[\"a\",\"b">>, {ok, [<<"a">>, <<"b">>]}, {ok, [<<"a">>]}},
        {<<"\"abc">>, {ok, <<"abc">>}, Error},
        {<<"42">>, {ok, 42}, {ok, 42}},
        {<<"1+">>, {ok, 1}, {ok, 1}},
        {<<"2-1">>, {ok, 2}, {ok, 2}},
        {<<"2e-1+">>, {ok, 0.2}, {ok, 0.2}},
        {<<"2e-">>, Error, Error},
        {<<"[1+,2]">>, {ok, [1]}, {ok, [1]}},
        {<<"[\"x\\:">>, Error, Error},
        {<<"false">>, {ok, false}, {ok, false}},
        {<<"no">>, Error, Error},
        {<<"{\"a\":1} junk">>, {ok, #{<<"a">> => 1}}, {ok, #{<<"a">> => 1}}},
        {<<"{\"nested\":[{\"k\":\"é"/utf8>>, {ok, #{<<"nested">> => [#{<<"k">> => <<"é"/utf8>>}]}},
            {ok, #{<<"nested">> => [#{}]}}}
    ],
    lists:foreach(
        fun({Prefix, Text, Tool}) ->
            Text = anthropic_message_stream:parsed_snapshot(#{type => text, snapshot => Prefix}),
            Tool = anthropic_partial_json:decode(Prefix, partial, 1048576)
        end,
        Vectors
    ),
    {error, snapshot_limit} = anthropic_message_stream:parsed_snapshot(
        #{type => text, snapshot => <<"0">>}, #{max_parse_bytes => 0}
    ),
    {error, snapshot_limit} = anthropic_partial_json:decode(
        binary:copy(<<"[">>, 129), partial, 129
    ),
    ok.

-doc "Replay pinned beta fallback, compaction and tool prefixes through the shared stream helpers.".
-spec beta_resource_event_replay(list()) -> ok.
beta_resource_event_replay(_) ->
    Frames = [
        #{type => <<"message_start">>, message => #{content => [], model => <<"selected">>}},
        #{
            type => <<"content_block_start">>,
            index => 0,
            content_block =>
                #{type => <<"fallback">>, to => #{model => <<"fallback">>}}
        },
        #{
            type => <<"content_block_start">>,
            index => 1,
            content_block => #{type => <<"compaction">>}
        },
        #{
            type => <<"content_block_delta">>,
            index => 1,
            delta => #{
                type => <<"compaction_delta">>,
                content => <<"summary">>,
                encrypted_content => <<"sealed">>
            }
        },
        #{
            type => <<"content_block_start">>,
            index => 2,
            content_block =>
                #{type => <<"mcp_tool_use">>, input => #{}}
        },
        #{
            type => <<"content_block_delta">>,
            index => 2,
            delta => #{
                type => <<"input_json_delta">>, partial_json => <<"{\"s\":\"abc">>
            }
        },
        #{
            type => <<"content_block_delta">>,
            index => 2,
            delta => #{
                type => <<"input_json_delta">>, partial_json => <<"\"}">>
            }
        },
        #{type => <<"content_block_stop">>, index => 2},
        #{
            type => <<"message_delta">>,
            context_management => #{status => <<"applied">>},
            usage => #{iterations => []}
        },
        #{type => <<"message_stop">>}
    ],
    Bytes = iolist_to_binary([[<<"data: ">>, json:encode(Frame), <<"\n\n">>] || Frame <- Frames]),
    Raw = anthropic_stream:from_bytes(Bytes, #{hook => disabled, ref => make_ref()}),
    {ok, Stream} = anthropic_message_stream:new(
        Raw,
        #{},
        omit,
        #{dialect => beta, tool_mode => trailing_strings}
    ),
    undefined = anthropic_message_stream:current_message_snapshot(Stream),
    {ok, #{<<"type">> := <<"message_start">>}, Started} = anthropic_message_stream:next(Stream),
    #{<<"model">> := <<"selected">>, <<"content">> := []} =
        anthropic_message_stream:current_message_snapshot(Started),
    {eos, Items} = drain(fun anthropic_message_stream:next/1, Started),
    [#{content := <<"summary">>, encrypted_content := <<"sealed">>}] =
        [Item || #{type := compaction} = Item <- Items],
    [#{snapshot := <<"{\"s\":\"abc">>, parsed_snapshot := #{<<"s">> := <<"abc">>}}, _] =
        [Item || #{type := input_json} = Item <- Items],
    [
        #{
            message := #{
                <<"model">> := <<"fallback">>,
                <<"context_management">> := #{<<"status">> := <<"applied">>},
                <<"usage">> := #{<<"iterations">> := []}
            }
        }
    ] = [Item || #{type := message_stop} = Item <- Items],
    {ok, #{<<"model">> := <<"fallback">>}} = anthropic_message_stream:get_final_message(Stream),
    {error, no_text_content} = anthropic_message_stream:get_final_text(Stream),
    ok = anthropic_message_stream:until_done(Stream),
    ok = anthropic_message_stream:close(Stream),
    ok = anthropic_message_stream:close(Stream),
    {error, stream_closed} = anthropic_message_stream:next(Stream),
    [FirstFrame | _] = Frames,
    Truncated = iolist_to_binary([<<"data: ">>, json:encode(FirstFrame), <<"\n\n">>]),
    Short = anthropic_stream:from_bytes(Truncated, #{hook => disabled, ref => make_ref()}),
    {ok, NoStop} = anthropic_message_stream:new(
        Short, #{}, omit, #{dialect => beta, tool_mode => partial}
    ),
    Failure =
        {error, {incomplete_message, #{<<"model">> := <<"selected">>}}} =
        anthropic_message_stream:until_done(NoStop),
    Failure = anthropic_message_stream:get_final_message(NoStop),
    ok = anthropic_message_stream:close(NoStop),
    BadDelta = #{<<"type">> => <<"content_block_delta">>, <<"index">> => 0, <<"delta">> => #{}},
    {error, {invalid_stream_event, <<"content_block_delta">>}} =
        anthropic_message_accumulator:accumulate(BadDelta, #{<<"content">> => []}, beta),
    Future = #{<<"type">> => <<"future_event">>},
    EmptySnapshot = #{<<"content">> => []},
    {ok, EmptySnapshot} = anthropic_message_accumulator:accumulate(Future, EmptySnapshot, beta),
    [Future] = anthropic_message_accumulator:build_events(Future, EmptySnapshot, beta),
    ok = beta_resource_wire(Bytes),
    ok.

-doc "Open the public beta stream and verify that its wire beta header activates the beta accumulator and prefix mode.".
-spec beta_resource_wire(binary()) -> ok.
beta_resource_wire(Bytes) ->
    {ok, _} = application:ensure_all_started(anthropic),
    {ok, _} = application:ensure_all_started(cowboy),
    Headers = #{<<"anthropic-beta">> => <<"fine-grained-tool-streaming-2025-05-14">>},
    Fixture = anthropic_https_fixture:start(#{
        plain_http => true,
        routes => #{
            <<"/v1/messages">> => [
                #{
                    expect => #{method => <<"POST">>, headers => Headers},
                    response => #{
                        status => 200,
                        headers => #{<<"content-type">> => <<"text/event-stream">>},
                        body => Bytes
                    }
                }
            ]
        }
    }),
    try
        {ok, Client} = anthropic_client:new(#{
            base_url => binary_to_list(maps:get(url, Fixture)), api_key => "fixture"
        }),
        try
            Params = #{
                model => <<"model-fixture">>,
                max_tokens => 12,
                messages => [],
                betas => [<<"fine-grained-tool-streaming-2025-05-14">>]
            },
            {ok, Stream} = anthropic_client_beta_messages:stream(Client, Params),
            try
                {eos, Items} = drain(fun anthropic_message_stream:next/1, Stream),
                [#{content := <<"summary">>}] = [Item || #{type := compaction} = Item <- Items],
                [#{parsed_snapshot := #{<<"s">> := <<"abc">>}}, _] =
                    [Item || #{type := input_json} = Item <- Items],
                {ok, #{<<"model">> := <<"fallback">>}} = anthropic_message_stream:get_final_message(
                    Stream
                ),
                ok = anthropic_https_fixture:assert_complete(Fixture)
            after
                ok = anthropic_message_stream:close(Stream)
            end
        after
            ok = anthropic_client:close(Client)
        end
    after
        ok = anthropic_https_fixture:stop(Fixture)
    end.
