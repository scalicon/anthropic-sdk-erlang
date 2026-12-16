%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_mcp).

-moduledoc """
Project MCP content, prompt messages, resources and tool results into native
Anthropic structures. Converters consume supplied values without opening,
discovering or closing an MCP session.
""".

-export([mcp_content/1, mcp_content/2, mcp_message/1, mcp_message/2]).
-export([mcp_resource_to_content/1, mcp_resource_to_content/2, mcp_resource_to_file/1]).
-export([tool_result/1, mcp_tool/3, call_tool/3, definition/1]).
-export_type([
    content/0,
    content_options/0,
    resource/0,
    resource_result/0,
    mcp_error/0,
    projected_content/0,
    prompt/0,
    file_value/0,
    tool_value/0,
    tool_definition/0,
    tool_options/0,
    session/0,
    runnable_tool/0,
    call_options/0,
    adapter_request/0,
    adapter_reply/0
]).

-type mime_type() :: binary() | null.
-type resource() ::
    #{
        uri := binary(), mime_type => mime_type(), text := binary()
    }
    | #{
        uri := binary(), mime_type => mime_type(), blob := binary()
    }.
-type resource_result() :: #{contents := [resource()]}.
-type content() ::
    #{type := text, text := binary()}
    | #{type := image, data := binary(), mime_type := binary()}
    | #{type := resource, resource := resource()}
    | #{type := audio | resource_link}.
-type cache_control() :: #{type := binary(), ttl => binary()}.
-type content_options() :: #{cache_control => cache_control() | null}.
-type projected_options() :: #{cache_control => cache_control()}.
-type projected_content() ::
    #{type := text, text := binary(), cache_control => cache_control()}
    | projected_media().
-type projected_media() :: #{
    type := image | document, source := source(), cache_control => cache_control()
}.
-type source() :: #{type := base64 | text, data := binary(), media_type := binary()}.
-type role() :: <<_:32>> | <<_:72>>.
-type prompt() :: #{role := role(), content := content()}.
-type file_value() :: #{bytes := binary(), filename => binary(), media_type => binary()}.
-type tool_value() :: #{
    content := [content()],
    is_error := boolean(),
    structured_content => #{binary() => json:decode_value()} | null
}.
-type unsupported_reason() ::
    audio | resource_link | content_type | mime_type | empty_contents | no_supported_resource.
-type invalid_reason() :: shape | options | base64 | utf8 | uri | resource_payload.
-type conversion_error() ::
    {unsupported_mcp_value, unsupported_reason()} | {invalid_mcp_value, invalid_reason()}.
-type mcp_error() :: conversion_error() | {tool_error, [projected_content()]}.
-type content_result() :: {ok, projected_content()} | {error, conversion_error()}.
-type media_result() :: {ok, projected_media()} | {error, conversion_error()}.

-type json_object() :: #{binary() => json:decode_value()}.
-type tool_definition() :: #{
    name := binary(), input_schema := json_object(), description => binary() | null
}.
-type allowed_caller() ::
    direct | code_execution_20250825 | code_execution_20260120 | code_execution_20260521.
-type tool_options() :: #{
    cache_control => cache_control() | null,
    defer_loading => boolean() | null,
    allowed_callers => [allowed_caller()] | null,
    eager_input_streaming => boolean() | null,
    input_examples => [json_object()] | null,
    strict => boolean() | null
}.
-type wire_options() :: #{
    cache_control => cache_control(),
    defer_loading => boolean(),
    allowed_callers => [allowed_caller()],
    eager_input_streaming => boolean(),
    input_examples => [json_object()],
    strict => boolean()
}.
-type session() :: #{adapter := pid()}.
-type runnable_tool() :: #{
    definition := tool_definition(), options := wire_options(), session := session()
}.
-type call_options() :: #{deadline => integer() | infinity, cancel_ref => reference()}.
-type call_context() :: #{ref := reference(), reply_to := pid(), deadline := integer() | infinity}.
-type cancel_reason() :: cancelled | deadline | owner_down | runner_closed.
-type session_error() ::
    session_closed
    | session_unavailable
    | deadline
    | {protocol_error, integer()}
    | invalid_result
    | adapter_failed.
-type adapter_request() ::
    {mcp_call_tool, #{name := binary(), arguments := json_object()}, call_context()}
    | {mcp_cancel, reference(), cancel_reason()}.
-type adapter_reply() ::
    {mcp_result, reference(), {ok, tool_value()} | {error, session_error()}}
    | {mcp_cancelled, reference(), confirmed | unconfirmed}.
-type definition_error() :: {invalid_mcp_tool, name | input_schema | description}.
-type option_error() :: {invalid_mcp_option, atom()}.
-type registration_error() :: definition_error() | option_error() | invalid_mcp_session.
-type cancellation_error() :: #{reason := cancel_reason(), cleanup := confirmed | unconfirmed}.
-type invocation_result() ::
    {ok, binary() | [projected_content()]}
    | {error,
        mcp_error()
        | session_error()
        | invalid_call_options
        | cancellation_error()}.
-type invocation() :: #{
    adapter := pid(),
    owner := pid(),
    tag := reference(),
    request := #{name := binary(), arguments := json_object()},
    deadline := integer() | infinity
}.

-doc "Validate the MCP definition and options and bind them to a borrowed local adapter.".
-spec mcp_tool(tool_definition(), session(), tool_options()) ->
    {ok, runnable_tool()} | {error, registration_error()}.
mcp_tool(Definition, #{adapter := Adapter} = Session, Options) when
    is_pid(Adapter), node(Adapter) =:= node()
->
    case validate_definition(Definition) of
        ok ->
            case validate_tool_options(Options) of
                ok ->
                    {ok, #{
                        definition => Definition,
                        options => maps:filter(fun(_, V) -> V =/= null end, Options),
                        session => Session
                    }};
                {error, _} = Error ->
                    Error
            end;
        {error, _} = Error ->
            Error
    end;
mcp_tool(_, _, _) ->
    {error, invalid_mcp_session}.

-doc "Return the tool definition and options, representing an absent MCP description as an empty string.".
-spec definition(runnable_tool()) -> #{atom() => json:encode_value()}.
definition(#{definition := Definition, options := Options}) ->
    Callers =
        case maps:find(allowed_callers, Options) of
            {ok, Values} -> Options#{allowed_callers := [atom_to_binary(Value) || Value <- Values]};
            error -> Options
        end,
    Description =
        case maps:get(description, Definition, null) of
            null -> <<>>;
            Value -> Value
        end,
    maps:merge(Definition#{description => Description}, Callers).

-doc "Run one tools/call through the borrowed adapter with an absolute deadline and optional cancellation reference.".
-spec call_tool(runnable_tool(), json_object(), call_options()) -> invocation_result().
call_tool(
    #{definition := #{name := Name}, session := #{adapter := Adapter}}, Arguments, Options
) when
    is_map(Arguments), is_map(Options)
->
    Deadline = maps:get(deadline, Options, infinity),
    CancelRef = maps:get(cancel_ref, Options, make_ref()),
    case {Deadline, CancelRef, maps:keys(Options) -- [deadline, cancel_ref]} of
        {Value, Ref, []} when is_reference(Ref), (is_integer(Value) orelse Value =:= infinity) ->
            case anthropic_callback:check(Ref, Value) of
                ok ->
                    Tag = make_ref(),
                    Invocation = #{
                        adapter => Adapter,
                        owner => self(),
                        tag => Tag,
                        deadline => Deadline,
                        request => #{name => Name, arguments => Arguments}
                    },
                    {Relay, Monitor} = spawn_monitor(fun() -> relay(Invocation) end),
                    wait_relay(Relay, Monitor, Tag, Ref);
                {error, timeout} ->
                    {error, deadline};
                {error, cancelled} ->
                    {error, #{reason => cancelled, cleanup => confirmed}}
            end;
        _ ->
            {error, invalid_call_options}
    end;
call_tool(_, _, _) ->
    {error, invalid_result}.

-doc "Reject a malformed definition before allowing adapter calls.".
-spec validate_definition(term()) -> ok | {error, definition_error()}.
validate_definition(#{name := Name, input_schema := Schema} = Definition) when
    is_binary(Name), byte_size(Name) > 0, is_map(Schema)
->
    case maps:get(description, Definition, null) of
        Description when is_binary(Description); Description =:= null -> ok;
        _ -> {error, {invalid_mcp_tool, description}}
    end;
validate_definition(#{name := Name}) when is_binary(Name), byte_size(Name) > 0 ->
    {error, {invalid_mcp_tool, input_schema}};
validate_definition(_) ->
    {error, {invalid_mcp_tool, name}}.

-doc "Return the first invalid tool option and preserve explicit false values in valid options.".
-spec validate_tool_options(term()) -> ok | {error, option_error()}.
validate_tool_options(Options) when is_map(Options) ->
    case [Key || {Key, Value} <- maps:to_list(Options), not valid_tool_option(Key, Value)] of
        [] -> ok;
        [Key | _] when is_atom(Key) -> {error, {invalid_mcp_option, Key}};
        _ -> {error, {invalid_mcp_option, options}}
    end;
validate_tool_options(_) ->
    {error, {invalid_mcp_option, options}}.

-doc "Validate supported named options with their native Erlang values.".
-spec valid_tool_option(term(), term()) -> boolean().
valid_tool_option(Key, null) ->
    lists:member(Key, [
        cache_control, defer_loading, allowed_callers, eager_input_streaming, input_examples, strict
    ]);
valid_tool_option(cache_control, Value) ->
    valid_options(#{cache_control => Value});
valid_tool_option(Key, Value) when
    Key =:= strict; Key =:= defer_loading; Key =:= eager_input_streaming
->
    is_boolean(Value);
valid_tool_option(input_examples, Values) when is_list(Values) ->
    lists:all(fun is_map/1, Values);
valid_tool_option(allowed_callers, Values) when is_list(Values) ->
    Values -- [direct, code_execution_20250825, code_execution_20260120, code_execution_20260521] =:=
        [];
valid_tool_option(_, _) ->
    false.

-doc "Collect the invocation or forward cancellation and await its independent cleanup report.".
-spec wait_relay(pid(), reference(), reference(), reference()) -> invocation_result().
wait_relay(Relay, Monitor, Tag, CancelRef) ->
    receive
        {Tag, Result} ->
            _ = demonitor(Monitor, [flush]),
            Result;
        {'DOWN', Monitor, process, Relay, _} ->
            {error, adapter_failed};
        {anthropic_cancel, CancelRef} ->
            Relay ! {cancel, Tag},
            wait_relay(Relay, Monitor, Tag, CancelRef)
    end.

-doc "Monitor both ends before dispatching a single invocation on the borrowed session.".
-spec relay(invocation()) -> ok.
relay(#{owner := Owner, adapter := Adapter, deadline := Deadline, tag := Tag, request := Request}) ->
    OwnerMonitor = monitor(process, Owner),
    AdapterMonitor = monitor(process, Adapter),
    Ref = make_ref(),
    Outcome =
        case ready(OwnerMonitor, AdapterMonitor, Tag, Deadline) of
            ok ->
                Adapter !
                    {mcp_call_tool, Request, #{
                        ref => Ref, reply_to => self(), deadline => Deadline
                    }},
                relay_wait(#{
                    adapter => Adapter,
                    ref => Ref,
                    owner_monitor => OwnerMonitor,
                    adapter_monitor => AdapterMonitor,
                    tag => Tag,
                    deadline => Deadline
                });
            {error, Reason} ->
                {error, Reason}
        end,
    _ = Owner ! {Tag, Outcome},
    ok.

-doc "Check monitors, queued cancellation and the deadline before dispatch.".
-spec ready(reference(), reference(), reference(), integer() | infinity) ->
    ok | {error, session_error() | cancel_reason()}.
ready(OwnerMonitor, AdapterMonitor, Tag, Deadline) ->
    receive
        {'DOWN', OwnerMonitor, process, _, _} -> {error, owner_down};
        {'DOWN', AdapterMonitor, process, _, _} -> {error, session_closed};
        {cancel, Tag} -> {error, cancelled}
    after 0 ->
        case wait_ms(Deadline) of
            0 -> {error, deadline};
            _ -> ok
        end
    end.

-type relay_context() :: #{
    adapter := pid(),
    ref := reference(),
    owner_monitor := reference(),
    adapter_monitor := reference(),
    tag := reference(),
    deadline := integer() | infinity
}.

-doc "Associate a result or cancellation with this invocation only.".
-spec relay_wait(relay_context()) -> invocation_result().
relay_wait(
    #{
        owner_monitor := OwnerMonitor,
        adapter_monitor := AdapterMonitor,
        tag := Tag,
        deadline := Deadline,
        ref := Ref
    } = Context
) ->
    receive
        {mcp_result, Ref, Result} ->
            case ready(OwnerMonitor, AdapterMonitor, Tag, Deadline) of
                ok -> result_value(Result);
                {error, session_closed} -> result_value(Result);
                {error, Reason} -> {error, #{reason => Reason, cleanup => confirmed}}
            end;
        {'DOWN', OwnerMonitor, process, _, _} ->
            cancel(owner_down, Context);
        {'DOWN', AdapterMonitor, process, _, _} ->
            {error, adapter_failed};
        {cancel, Tag} ->
            cancel(cancelled, Context)
    after wait_ms(Deadline) ->
        cancel(deadline, Context)
    end.

-doc "Ask the borrowed adapter to cancel only this call and await local completion.".
-spec cancel(cancelled | deadline | owner_down, relay_context()) -> {error, cancellation_error()}.
cancel(Reason, #{adapter := Adapter, ref := Ref, adapter_monitor := AdapterMonitor}) ->
    Adapter ! {mcp_cancel, Ref, Reason},
    Cleanup =
        receive
            {mcp_cancelled, Ref, Status} when Status =:= confirmed; Status =:= unconfirmed ->
                Status;
            {mcp_result, Ref, _} ->
                confirmed;
            {'DOWN', AdapterMonitor, process, Adapter, _} ->
                unconfirmed
        after 5000 ->
            unconfirmed
        end,
    {error, #{reason => Reason, cleanup => Cleanup}}.

-doc "Convert terminal results and strip unrecognised adapter error payloads.".
-spec result_value(term()) -> invocation_result().
result_value({ok, #{is_error := IsError, content := Content} = Value}) when
    is_boolean(IsError), is_list(Content)
->
    tool_result(Value);
result_value({error, {protocol_error, Code}}) when is_integer(Code) ->
    {error, {protocol_error, Code}};
result_value({error, Reason}) when
    Reason =:= session_closed;
    Reason =:= session_unavailable;
    Reason =:= deadline;
    Reason =:= invalid_result;
    Reason =:= adapter_failed
->
    {error, Reason};
result_value(_) ->
    {error, invalid_result}.

-doc "Compute the remaining monotonic milliseconds used by the relay.".
-spec wait_ms(integer() | infinity) -> non_neg_integer() | infinity.
wait_ms(infinity) ->
    infinity;
wait_ms(Deadline) when is_integer(Deadline) ->
    max(0, Deadline - erlang:monotonic_time(millisecond)).

-doc "Convert one MCP content block using default cache options.".
-spec mcp_content(content()) -> content_result().
mcp_content(Content) ->
    mcp_content(Content, #{}).

-doc "Convert text, supported images and embedded resources into Anthropic blocks.".
-spec mcp_content(content(), content_options()) -> content_result().
mcp_content(Content, Options) ->
    case valid_options(Options) of
        true -> content_block(Content, projected_options(Options));
        false -> invalid(options)
    end.

-doc "Convert one MCP prompt message with default cache options.".
-spec mcp_message(prompt()) ->
    {ok, #{role := role(), content := [projected_content(), ...]}} | {error, mcp_error()}.
mcp_message(Message) ->
    mcp_message(Message, #{}).

-doc "Keep the prompt role and wrap the projected MCP content in a list.".
-spec mcp_message(prompt(), content_options()) ->
    {ok, #{role := role(), content := [projected_content(), ...]}} | {error, mcp_error()}.
mcp_message(#{role := Role, content := Content}, Options) when
    Role =:= <<"user">>; Role =:= <<"assistant">>
->
    case mcp_content(Content, Options) of
        {ok, Block} -> {ok, #{role => Role, content => [Block]}};
        {error, _} = Error -> Error
    end;
mcp_message(_, _) ->
    invalid(shape).

-doc "Project the first supported resource with default cache options.".
-spec mcp_resource_to_content(resource_result()) -> media_result().
mcp_resource_to_content(Result) ->
    mcp_resource_to_content(Result, #{}).

-doc "Choose the first resource with a supported MIME type before validating its payload.".
-spec mcp_resource_to_content(resource_result(), content_options()) -> media_result().
mcp_resource_to_content(#{contents := []}, _) ->
    unsupported(empty_contents);
mcp_resource_to_content(#{contents := Contents}, Options) when is_list(Contents) ->
    case valid_options(Options) of
        true -> select_resource(Contents, projected_options(Options));
        false -> invalid(options)
    end;
mcp_resource_to_content(_, _) ->
    invalid(shape).

-doc "Read bytes and filename metadata from the first resource, with no MIME filtering.".
-spec mcp_resource_to_file(resource_result()) -> {ok, file_value()} | {error, mcp_error()}.
mcp_resource_to_file(#{contents := []}) ->
    unsupported(empty_contents);
mcp_resource_to_file(#{contents := [#{uri := Uri} = Resource | _]}) when is_binary(Uri) ->
    case {resource_bytes(Resource), uri_string:parse(Uri)} of
        {{ok, Bytes}, Parsed} when is_map(Parsed) ->
            WithName = optional_name(maps:get(path, Parsed, <<>>), #{bytes => Bytes}),
            WithMime = optional_mime(maps:get(mime_type, Resource, null), WithName),
            {ok, WithMime};
        {{error, _} = Error, _} ->
            Error;
        _ ->
            invalid(uri)
    end;
mcp_resource_to_file(_) ->
    invalid(shape).

-doc "Preserve tool error blocks and prefer normal content over a structured fallback.".
-spec tool_result(tool_value()) -> {ok, binary() | [projected_content()]} | {error, mcp_error()}.
tool_result(#{is_error := true, content := Content}) when is_list(Content) ->
    case convert_blocks(Content, []) of
        {ok, Blocks} -> {error, {tool_error, Blocks}};
        {error, _} = Error -> Error
    end;
tool_result(#{is_error := false, content := [], structured_content := Value}) when is_map(Value) ->
    {ok, iolist_to_binary(json:encode(Value))};
tool_result(#{is_error := false, content := Content}) when is_list(Content) ->
    convert_blocks(Content, []);
tool_result(_) ->
    invalid(shape).

-doc "Validate cache options without applying them to a wire source prematurely.".
-spec valid_options(term()) -> boolean().
valid_options(Options) when is_map(Options) ->
    case maps:to_list(Options) of
        [] -> true;
        [{cache_control, null}] -> true;
        [{cache_control, #{type := Type}}] -> is_binary(Type);
        _ -> false
    end;
valid_options(_) ->
    false.

-doc "Treat an explicit null cache option as absent, matching the pinned helpers.".
-spec projected_options(content_options()) -> projected_options().
projected_options(#{cache_control := null}) ->
    #{};
projected_options(Options) ->
    Options.

-doc "Convert the supported protocol content variants.".
-spec content_block(content(), projected_options()) -> content_result().
content_block(#{type := text, text := Text}, Options) when is_binary(Text) ->
    case unicode:characters_to_binary(Text) of
        Text -> {ok, maps:merge(#{type => text, text => Text}, Options)};
        _ -> invalid(utf8)
    end;
content_block(#{type := image, mime_type := Mime, data := Data}, Options) when is_binary(Data) ->
    case is_image(Mime) of
        true -> document(image, base64, Mime, Data, Options);
        false -> unsupported(mime_type)
    end;
content_block(#{type := resource, resource := Resource}, Options) when is_map(Resource) ->
    resource_block(Resource, maps:get(mime_type, Resource, null), Options);
content_block(#{type := Type}, _) when Type =:= audio; Type =:= resource_link ->
    unsupported(Type);
content_block(#{type := _}, _) ->
    unsupported(content_type);
content_block(_, _) ->
    invalid(shape).

-doc "Select by MIME type without retrying another resource after a conversion failure.".
-spec select_resource([resource()], projected_options()) -> media_result().
select_resource([], _) ->
    unsupported(no_supported_resource);
select_resource([Resource | Rest], Options) when is_map(Resource) ->
    Mime = maps:get(mime_type, Resource, null),
    case resource_kind(Mime) of
        unsupported -> select_resource(Rest, Options);
        _ -> resource_block(Resource, Mime, Options)
    end;
select_resource(_, _) ->
    invalid(shape).

-doc "Classify a resource's MIME type according to the MCP helper contract.".
-spec resource_kind(mime_type()) -> text | image | pdf | unsupported.
resource_kind(null) ->
    text;
resource_kind(<<"text/", _/binary>>) ->
    text;
resource_kind(<<"application/pdf">>) ->
    pdf;
resource_kind(Mime) ->
    case is_image(Mime) of
        true -> image;
        false -> unsupported
    end.

-doc "Retain supported binary media as base64 and decode text resources as UTF-8.".
-spec resource_block(resource(), mime_type(), projected_options()) -> media_result().
resource_block(Resource, Mime, Options) ->
    case {resource_kind(Mime), Resource} of
        {image, #{blob := Data}} when is_binary(Data) ->
            document(image, base64, Mime, Data, Options);
        {pdf, #{blob := Data}} when is_binary(Data) ->
            document(document, base64, Mime, Data, Options);
        {text, _} ->
            case resource_bytes(Resource) of
                {ok, Bytes} ->
                    case unicode:characters_to_binary(Bytes) of
                        Bytes -> document(document, text, <<"text/plain">>, Bytes, Options);
                        _ -> invalid(utf8)
                    end;
                {error, _} = Error ->
                    Error
            end;
        {unsupported, _} ->
            unsupported(mime_type);
        _ ->
            invalid(resource_payload)
    end.

-doc "Construct a media projection while preserving the original base64 for binary media.".
-spec document(image | document, base64 | text, binary(), binary(), projected_options()) ->
    {ok, projected_media()}.
document(Type, Encoding, Mime, Data, Options) ->
    {ok,
        maps:merge(
            #{type => Type, source => #{type => Encoding, data => Data, media_type => Mime}},
            Options
        )}.

-doc "Return decoded blob bytes or the text bytes of a supplied MCP resource.".
-spec resource_bytes(resource()) -> {ok, binary()} | {error, mcp_error()}.
resource_bytes(#{blob := Blob}) when is_binary(Blob) ->
    case anthropic_base64:decode(Blob) of
        {ok, Value} -> {ok, Value};
        {error, invalid_base64} -> invalid(base64)
    end;
resource_bytes(#{text := Text}) when is_binary(Text) ->
    case unicode:characters_to_binary(Text) of
        Text -> {ok, Text};
        _ -> invalid(utf8)
    end;
resource_bytes(_) ->
    invalid(resource_payload).

-doc "Extract a URI path's last component as metadata only.".
-spec optional_name(binary(), #{bytes := binary()}) -> #{bytes := binary(), filename => binary()}.
optional_name(<<>>, File) -> File;
optional_name(Path, File) -> File#{filename => lists:last(binary:split(Path, <<"/">>, [global]))}.

-doc "Keep an explicit MIME value in the returned file metadata.".
-spec optional_mime(mime_type(), file_value()) -> file_value().
optional_mime(null, File) -> File;
optional_mime(Mime, File) -> File#{media_type => Mime}.

-doc "Convert content in order, aborting at the first invalid or unsupported value.".
-spec convert_blocks([content()], [projected_content()]) ->
    {ok, [projected_content()]} | {error, mcp_error()}.
convert_blocks([], Acc) ->
    {ok, lists:reverse(Acc)};
convert_blocks([Content | Rest], Acc) ->
    case mcp_content(Content) of
        {ok, Block} -> convert_blocks(Rest, [Block | Acc]);
        {error, _} = Error -> Error
    end.

-doc "Check the four image MIME values supported by the conversion contract.".
-spec is_image(mime_type()) -> boolean().
is_image(Mime) ->
    lists:member(Mime, [<<"image/jpeg">>, <<"image/png">>, <<"image/gif">>, <<"image/webp">>]).

-doc "Return an unsupported protocol value without echoing its body.".
-spec unsupported(unsupported_reason()) -> {error, {unsupported_mcp_value, unsupported_reason()}}.
unsupported(Reason) -> {error, {unsupported_mcp_value, Reason}}.

-doc "Return a malformed MCP value error with a bounded reason.".
-spec invalid(invalid_reason()) -> {error, {invalid_mcp_value, invalid_reason()}}.
invalid(Reason) -> {error, {invalid_mcp_value, Reason}}.
