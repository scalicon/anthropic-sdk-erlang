%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT
%%
%% Licensed under the MIT License. See LICENSE in the project root.

-module(anthropic_http_client).

-moduledoc "Thin HTTP layer over `httpc`.".

-export([request/2, request/3, request/4, process_response/1]).

-doc """
Sends an HTTP request with no `httpc` HTTP options.

Same as `request(Method, Request, [])`, see `request/3`.
""".
-spec request(
    Method :: post,
    {
        Url :: string(),
        Headers :: [{string(), string()}],
        ContentType :: string(),
        Body :: iodata()
    }
) -> {ok, map()} | {error, term()}.
request(Method, Request) ->
    request(Method, Request, []).

-doc """
Sends an HTTP request with no `httpc` options.

Same as `request(Method, Request, HttpOpts, [])`, see `request/4`.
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
    request(Method, Request, HttpOpts, []).

-doc """
Sends an HTTP request with `httpc:request/4` and decodes the JSON response.

`Request` is the `httpc` request tuple `{Url, Headers, ContentType, Body}`.

`HttpOpts` are the `httpc` HTTP options, for example `{timeout, Ms}` and
`{connect_timeout, Ms}`.

`Opts` are the `httpc` options; the body is always asked for as a binary.

Returns `{ok, Decoded}` for a 2xx status, where `Decoded` is the response body
decoded into a map with binary keys, or `{ok, RequestId}` for an asynchronous
request. Any other status gives
`{error, {http_error, #{status, request_id, body}}}`, see `process_response/1`.
""".
-spec request(
    Method :: post,
    {
        Url :: string(),
        Headers :: [{string(), string()}],
        ContentType :: string(),
        Body :: iodata()
    },
    HttpOpts :: [{atom(), term()}],
    Opts :: [{atom(), term()}]
) -> {ok, map() | reference()} | {error, term()}.
request(Method, Request, HttpOpts, Opts) ->
    process_response(httpc:request(Method, Request, HttpOpts, [{body_format, binary} | Opts])).

-doc """
Decodes the body of an `httpc` response.

Takes the `{ok, {{HttpVersion, Code, Reason}, Headers, Body}}` result of
`httpc:request/4` and returns:

  * `{ok, DecodedBody}` for a 2xx status code;
  * `{ok, RequestId}` unchanged for an asynchronous request, which has no body
    to decode yet. `anthropic_stream` calls this function again with each
    response `httpc` then delivers to it;
  * `{error, {http_error, #{status, request_id, body}}}` for any other status.
    `request_id` is the `request-id` response header (or `undefined`); `body` is
    the decoded JSON error, or the raw binary when it is not JSON;
  * `{error, Reason}` when `httpc` itself failed.
""".
-spec process_response(
    {ok, {
        {HttpVersion :: string(), Code :: integer(), Reason :: string()},
        Headers :: [{string(), string()}],
        Body :: binary()
    }}
    | {ok, reference()}
    | {error, term()}
) ->
    {ok, map() | reference()}
    | {error,
        {http_error, #{
            status := integer(),
            request_id := string() | undefined,
            body := json:decode_value() | binary()
        }}}
    | {error, term()}.
process_response({ok, RequestId}) when is_reference(RequestId) ->
    {ok, RequestId};
process_response({ok, {{_, Code, _}, _, Body}}) when Code >= 200, Code =< 299 ->
    {ok, decode_response_body(Body)};
process_response({ok, {{_, Code, _}, Headers, Body}}) ->
    {error,
        {http_error, #{
            status => Code,
            request_id => proplists:get_value("request-id", Headers),
            body => decode_response_body(Body)
        }}};
process_response({error, Reason}) ->
    {error, Reason}.

-doc "Decodes an response body; a body that is not JSON is returned as is.".
-spec decode_response_body(binary()) -> json:decode_value() | binary().
decode_response_body(Body) ->
    try
        json:decode(Body)
    catch
        error:_ -> Body
    end.
