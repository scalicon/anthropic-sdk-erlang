%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT
%%
%% Licensed under the MIT License. See LICENSE in the project root.

-module(anthropic_http_client).

-moduledoc "Thin HTTP layer over `httpc`.".

-export([request/2, request/3]).

-doc """
Sends an HTTP request with no `httpc` HTTP options.

Same as `request(Method, Request, [])`, see `request/3`.
""".
-spec request(
    Method :: get | post,
    {
        Url :: string(),
        Headers :: [{string(), string()}],
        ContentType :: string(),
        Body :: iodata()
    }
) -> {ok, map()}.
request(Method, Request) ->
    request(Method, Request, []).

-doc """
Sends an HTTP request with `httpc:request/4` and decodes the JSON response.

`Request` is the `httpc` request tuple `{Url, Headers, ContentType, Body}`.

`HttpOpts` are the `httpc` HTTP options, for example `{timeout, Ms}` and
`{connect_timeout, Ms}`.

Returns `{ok, Decoded}` for a 2xx status, where `Decoded` is the response body
decoded into a map with binary keys.
""".
-spec request(
    Method :: get | post,
    {
        Url :: string(),
        Headers :: [{string(), string()}],
        ContentType :: string(),
        Body :: iodata()
    },
    HttpOpts :: [{atom(), term()}]
) -> {ok, map()}.
request(Method, Request, HttpOpts) ->
    process_response(httpc:request(Method, Request, HttpOpts, [{body_format, binary}])).

%% ===================
%% Internal functions
%% ===================

-doc """
Decodes the body of an `httpc` response.

Takes the `{ok, {{HttpVersion, Code, Reason}, Headers, Body}}` result of
`httpc:request/4` and returns `{ok, DecodedBody}` for a 2xx status code.
""".
-spec process_response({
    ok,
    {
        {HttpVersion :: string(), Code :: integer(), Reason :: string()},
        Headers :: [{string(), string()}],
        Body :: binary()
    }
}) -> {ok, map()}.
process_response({ok, {{_, Code, _}, _, Body}}) when Code >= 200, Code =< 299 ->
    DecodedBody = json:decode(Body),
    {ok, DecodedBody}.