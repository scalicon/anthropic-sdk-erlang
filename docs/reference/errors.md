# Errors and retries

Check transport, HTTP status, validation and cleanup outcomes at the operation that produced them.

### Redirects

Redirects are never followed, for streamed requests too. A `301`, `302`, `303`, `307` or `308` answer is returned as `{error, {http_error, #{status => 307, ...}}}` and nothing is sent to its `Location`, so the credential header and the request body cannot reach another host, or be sent over plain `http://`. If your `base_url` sits behind a redirect, set it to the final URL.

### Retries

`create/2` and `stream/2` retry a request up to `max_retries` more times, with rules based on the [pinned Python retry policy](https://github.com/anthropics/anthropic-sdk-python/blob/c7000d81a2ebb2c449b4b46d4aa70718e1ee5df5/src/anthropic/_base_client.py#L1014):

  * retried: a failed or timed out connection, and an answer with status `408`, `409`, `429` or `5xx`. The header `x-should-retry: true` or `false` overrides the status;
  * a wire `401` from the first attempt using provider credentials invalidates the rejected cached token. The SDK can fetch a fresh token and send one retry within the same `max_retries` and total deadline. Static credentials do not trigger a refresh;
  * unexpected response content (`invalid_response`, `invalid_content_type`) does not trigger retry;
  * the wait is `retry-after-ms`, or `retry-after` in seconds or as an HTTP date, when the answer has a positive one; otherwise `0.5 * 2^Retry` seconds, at most 8, lowered by up to 25% at random.

Streams are retried only while they are being opened. Once `{ok, Stream}` has been returned, an error of the stream is handed to the caller and the request is never sent again.

Gun's built-in retry setting is zero. For a valid request with `max_retries => 0`, the SDK sends at most one HTTP request. Validation, deadline expiry and middleware short-circuiting can stop it before sending.

### HTTP errors

`Error` is a map:

| Key | Type | Description |
|-----|------|-------------|
| `status` | `integer()` | HTTP status code, for example `400`, `401`, `429`, `529`. |
| `request_id` | `string()` \| `undefined` | Value of the `request-id` response header. Quote it when you report a problem to Anthropic. |
| `headers` | `[{string(), string()}]` | All response headers, names in lowercase. |
| `body` | `json:decode_value()` \| `binary()` | The response body decoded from JSON. A body that is not JSON is returned as a binary. |

For an error returned by the API, `body` looks like this:

Illustrative Erlang result.

```erlang
{error, {http_error, #{
    status => 401,
    request_id => "req_011CgDb556GVvArpMegdsJ5N",
    body => #{<<"type">> => <<"error">>,
              <<"error">> => #{<<"type">> => <<"authentication_error">>,
                               <<"message">> => <<"invalid x-api-key">>},
              <<"request_id">> => <<"req_011CgDb556GVvArpMegdsJ5N">>}}}}
```

### Error families

Check errors at the API boundary that produced them. Constructor errors are `{error, Binary}`. Generic and resource options can fail locally with `{error, {invalid_option, Field}}`, while strict input or response validation reports the relevant validation error. An HTTP status failure carries the response, and a transport failure can happen without one. The [typed stream](streaming.md#reading-a-stream), [Body](response-and-body.md#lazy-body) and [Page](pagination.md#generic-page) sections describe their own envelopes and partial results. Keep the primary reason and any separate cleanup status when logging or reporting a failure.

## Distinguish a service response from a local failure

Add `src/errors_guide.erl` to your application. Its caller owns the Client.

```erlang
-module(errors_guide).
-export([run/1]).

run(Client) ->
    case anthropic_client_models:list(Client, #{limit => 1}) of
        {ok, Models} -> {ok, Models};
        {error, {http_error, #{status := Status, body := Body}}} ->
            {error, {service_rejected, Status, Body}};
        {error, Reason} -> {error, Reason}
    end.
```

## Related documentation

- [Claude API errors](https://platform.claude.com/docs/en/api/errors)

- [Stop reasons and fallback](https://platform.claude.com/docs/en/build-with-claude/handling-stop-reasons)
- [Erlang documentation index](../README.md)
- [Pinned API mapping](../PYTHON-ERLANG-API-MAPPING.md)
