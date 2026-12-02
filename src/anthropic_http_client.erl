%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT
%%
%% Licensed under the MIT License. See LICENSE in the project root.

-module(anthropic_http_client).

-moduledoc """
Thin HTTP layer over `httpc`.

Redirects are never followed: both `request/3` and `stream_request/3` set
`{autoredirect, false}`, so a 3xx answer is returned as an
`{http_error, #{status, ...}}` and the `x-api-key` header and the body are
never resent to the `Location` of a redirect, whatever its scheme or host.
""".

-export([request/3, stream_request/3, stream_next/1, cancel_request/1, process_response/1]).

-doc """
Sends an HTTP request with `httpc:request/4` and decodes the JSON response.

`Request` is the `httpc` request tuple `{Url, Headers, ContentType, Body}`.

`HttpOpts` are the `httpc` HTTP options, for example `{timeout, Ms}` and
`{connect_timeout, Ms}`.

Returns `{ok, Decoded}` for a 2xx status, where `Decoded` is the response body
decoded into a map with binary keys. A 2xx body that is not a JSON object gives
`{error, {invalid_response, Body}}`. Any other status gives
`{error, {http_error, #{status, request_id, headers, body}}}`, see
`process_response/1`.
""".
-spec request(
    Method :: post,
    {
        Url :: string(),
        Headers :: [{string(), string()}],
        ContentType :: string(),
        Body :: iodata()
    },
    HttpOpts :: [{atom(), term()}]
) -> {ok, map()} | {error, term()}.
request(Method, Request, HttpOpts) ->
    process_response(
        httpc:request(Method, Request, [{autoredirect, false} | HttpOpts], [{body_format, binary}])
    ).

-doc """
Sends an HTTP request whose answer is read part by part, and returns without
waiting for it.

`Request` and `HttpOpts` are the same as for `request/3`.

Returns `{ok, RequestId}`, or `{error, Reason}` when `httpc` could not send
the request. The answer then comes to the calling process as `httpc`
messages tagged with `RequestId`:

  * `{http, {RequestId, stream_start, Headers, Handler}}` when a `200` answer
    starts. Nothing of its body is sent until `stream_next(Handler)` asks for
    the next part;
  * `{http, {RequestId, stream, BodyPart}}` for each part asked for;
  * `{http, {RequestId, stream_end, Headers}}` once the body is complete;
  * `{http, {RequestId, Response}}` for any other answer, sent in full, to be
    passed to `process_response/1` as `{ok, Response}`;
  * `{http, {RequestId, {error, Reason}}}` when the request failed.
""".
-spec stream_request(
    Method :: post,
    {
        Url :: string(),
        Headers :: [{string(), string()}],
        ContentType :: string(),
        Body :: iodata()
    },
    HttpOpts :: [{atom(), term()}]
) -> {ok, reference()} | {error, term()}.
stream_request(Method, Request, HttpOpts) ->
    Opts = [{sync, false}, {stream, {self, once}}, {body_format, binary}],
    httpc:request(Method, Request, [{autoredirect, false} | HttpOpts], Opts).

-doc """
Asks `Handler`, from the `stream_start` message of `stream_request/3`, to send
the next part of the body.
""".
-spec stream_next(Handler :: pid()) -> ok.
stream_next(Handler) ->
    httpc:stream_next(Handler).

-doc """
Cancels a request sent with `stream_request/3`.

The messages `httpc` already sent for it stay in the mailbox of the caller.
""".
-spec cancel_request(RequestId :: reference()) -> ok.
cancel_request(RequestId) ->
    httpc:cancel_request(RequestId).

-doc """
Decodes the body of an `httpc` response.

Takes the `{ok, {{HttpVersion, Code, Reason}, Headers, Body}}` result of
`httpc:request/4` and returns:

  * `{ok, DecodedBody}` for a 2xx status code whose body is a JSON object;
  * `{error, {invalid_response, Body}}` for a 2xx status code whose body is
    empty, is not JSON or is JSON other than an object, for example the HTML
    page of a proxy. `Body` is the raw binary;
  * `{error, {http_error, #{status, request_id, headers, body}}}` for any other
    status. `request_id` is the `request-id` response header (or `undefined`);
    `headers` are all the response headers, names in lowercase; `body` is
    the decoded JSON error, or the raw binary when it is not JSON;
  * `{error, Reason}` when `httpc` itself failed.
""".
-spec process_response(
    {ok, {
        {HttpVersion :: string(), Code :: integer(), Reason :: string()},
        Headers :: [{string(), string()}],
        Body :: binary()
    }}
    | {error, term()}
) ->
    {ok, map()}
    | {error, {invalid_response, binary()}}
    | {error,
        {http_error, #{
            status := integer(),
            request_id := string() | undefined,
            headers := [{string(), string()}],
            body := json:decode_value() | binary()
        }}}
    | {error, term()}.
process_response({ok, {{_, Code, _}, _, Body}}) when Code >= 200, Code =< 299 ->
    case decode_response_body(Body) of
        Decoded when is_map(Decoded) -> {ok, Decoded};
        _ -> {error, {invalid_response, Body}}
    end;
process_response({ok, {{_, Code, _}, Headers, Body}}) ->
    {error,
        {http_error, #{
            status => Code,
            request_id => proplists:get_value("request-id", Headers),
            headers => Headers,
            body => decode_response_body(Body)
        }}};
process_response({error, Reason}) ->
    {error, Reason}.

%% ===================
%% Internal functions
%% ===================

-doc "Decodes a response body; a body that is not JSON is returned as is.".
-spec decode_response_body(binary()) -> json:decode_value() | binary().
decode_response_body(Body) ->
    try
        json:decode(Body)
    catch
        error:_ -> Body
    end.
