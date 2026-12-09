%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT

-module(anthropic_http).

-moduledoc """
Thin HTTP layer over `httpc`.

Redirects are never followed: `request/3`, `request_raw/3` and
`stream_request/3` set `{autoredirect, false}`, so a 3xx answer is returned as an
`{http_error, #{status, ...}}` and the `x-api-key` header and the body are
never resent to the `Location` of a redirect, whatever its scheme or host.
""".

-export([build_request/4, request/3, request_raw/3]).
-export([stream_request/3, stream_next/1, cancel_request/1, process_response/1]).

-doc "The `httpc` request tuple; without `ContentType` and `Body` for `get` and `delete`.".
-type request() ::
    {Url :: string(), Headers :: [{string(), string()}]}
    | {
        Url :: string(),
        Headers :: [{string(), string()}],
        ContentType :: string(),
        Body :: iodata()
    }.

-doc """
Sends an HTTP request with `httpc:request/4` and decodes the JSON response.

`Request` is the `httpc` request tuple of `build_request/4`.

`HttpOpts` are the `httpc` HTTP options, for example `{timeout, Ms}` and
`{connect_timeout, Ms}`.

Returns `{ok, Decoded}` for a 2xx status, where `Decoded` is the response body
decoded into a map with binary keys. A 2xx body that is not a JSON object gives
`{error, {invalid_response, Body}}`. Any other status gives
`{error, {http_error, #{status, request_id, headers, body}}}`, see
`process_response/1`.
""".
-spec request(
    Method :: get | post | delete,
    Request :: request(),
    HttpOpts :: [{atom(), term()}]
) -> {ok, map()} | {error, term()}.
request(Method, Request, HttpOpts) ->
    process_response(
        httpc:request(Method, Request, [{autoredirect, false} | HttpOpts], [{body_format, binary}])
    ).

-doc """
Same as `request/3`, but a 2xx response body is returned as the raw binary,
for answers that are not a JSON object, such as JSON Lines.
""".
-spec request_raw(
    Method :: get | post | delete,
    Request :: request(),
    HttpOpts :: [{atom(), term()}]
) -> {ok, binary()} | {error, term()}.
request_raw(Method, Request, HttpOpts) ->
    case
        httpc:request(Method, Request, [{autoredirect, false} | HttpOpts], [{body_format, binary}])
    of
        {ok, {{_, Code, _}, _, Body}} when Code >= 200, Code =< 299 -> {ok, Body};
        Response -> process_response(Response)
    end.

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
    Request :: request(),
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
Builds the `httpc` request from the client settings, the URL and the request body.

Returns `{Request, HttpOpts}`:

  * `Request` is `{Url, Headers, ContentType, Body}`, or `{Url, Headers}` when
    `Body` is `none`. `Url` is `base_url ++ Endpoint`, or `Endpoint` itself when
    it is an absolute URL. `Headers` holds
    `ExtraHeaders`, `anthropic-version`, `x-api-key`, and
    `anthropic-user-profile-id` and `anthropic-workspace-id` when they are not
    empty. `ContentType` is `"application/json"`.
  * `HttpOpts` is `[{timeout, RecvTimeout}, {connect_timeout, ConnectTimeout}]`,
    followed by the `ssl` option when the client has a `cacertfile`.
""".
-spec build_request(
    Client :: anthropic_client:client(),
    Endpoint :: string(),
    Body :: map() | none,
    ExtraHeaders :: [{string(), string()}]
) ->
    {
        request(),
        HttpOpts :: [{timeout | connect_timeout, timeout()} | {ssl, [tuple()]}]
    }.
build_request(
    #{
        api_key := ApiKey,
        base_url := BaseUrl,
        version := Version,
        recv_timeout := Timeout,
        connect_timeout := ConnTimeout
    } = Client,
    Endpoint,
    Body,
    ExtraHeaders
) ->
    Headers =
        ExtraHeaders ++
            [{"anthropic-version", Version}, {"x-api-key", ApiKey} | optional_headers(Client)],
    HttpOpts = [{timeout, Timeout}, {connect_timeout, ConnTimeout} | ssl_opts(Client)],
    Url =
        case uri_string:parse(Endpoint) of
            #{scheme := _} -> Endpoint;
            _ -> BaseUrl ++ Endpoint
        end,
    case Body of
        none -> {{Url, Headers}, HttpOpts};
        _ -> {{Url, Headers, "application/json", json:encode(Body)}, HttpOpts}
    end.

-doc """
The `ssl` HTTP option built from `cacertfile`, or `[]` when it is `undefined`.

A `cacertfile` is verified against: `httpc` is given `{verify, verify_peer}`,
that file as the trusted store and the hostname check of `https`. Without one
no `ssl` option is passed, so the defaults of `httpc` apply, which verify the
server against the trust store of the operating system.
""".
-spec ssl_opts(Client :: anthropic_client:client()) -> [{ssl, [{atom(), term()}, ...]}].
ssl_opts(#{cacertfile := [_ | _] = CaCertFile}) ->
    [
        {ssl, [
            {verify, verify_peer},
            {cacertfile, CaCertFile},
            {customize_hostname_check, [
                {match_fun, public_key:pkix_verify_hostname_match_fun(https)}
            ]}
        ]}
    ];
ssl_opts(_) ->
    [].

-doc "Headers set from client keys; a key that is missing or `\"\"` adds no header.".
-spec optional_headers(Client :: anthropic_client:client()) -> [{string(), string()}].
optional_headers(Client) ->
    [
        {Header, Value}
     || {Key, Header} <- [
            {anthropic_user_profile_id, "anthropic-user-profile-id"},
            {anthropic_workspace_id, "anthropic-workspace-id"}
        ],
        Value <- [maps:get(Key, Client, "")],
        Value =/= ""
    ].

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
