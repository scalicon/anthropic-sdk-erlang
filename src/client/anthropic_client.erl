%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_client).

-behaviour(gen_server).

-moduledoc """
Client configuration for the Anthropic API.
""".

-export([new/0, new/1, auth_header/1, default_headers/1]).
-export([config/1, snapshot/2, request_total/2, without_profile_header/1]).
-export([
    start_link/2, init/1, handle_call/3, handle_cast/2, handle_info/2, format_status/1, terminate/2
]).
-export([run/4, run_buffered/3, control/3]).
-export([request/2, get/2, delete/2, post/2, put/2, patch/2, copy_request/2]).
-export([get_api_list/2]).
-export([with_options/2, copy/2, close/1, is_closed/1]).
-export([authorize/3, reject_token/3]).
-export([platform_headers/1]).
-export([webhook_key/1]).

-export_type([
    opts/0,
    client/0,
    config/0,
    header/0,
    credentials/0,
    profiles/0,
    credential_config/0,
    token/0,
    cache_key/0
]).

-type header() :: #{name := binary(), value := binary() | omit}.
-type credential_context() :: #{base_url := binary(), deadline_ms := integer() | undefined}.
-type token() :: #{token := binary(), expires_at_ms := integer()}.
-type fetch_token() :: fun((credential_context()) -> {ok, token()} | {error, atom()}).
-type cache_key() :: #{
    provider := fetch_token(), scheme := binary(), host := binary(), port := inet:port_number()
}.
-type credentials() :: #{
    fetch := fun((credential_context()) -> {ok, token()} | {error, atom()}),
    close => fun(() -> ok),
    ownership => owned | borrowed
}.
-type credential_config() :: #{
    credentials := credentials(), base_url => string(), headers => [header()]
}.
-type profiles() :: #{binary() => credential_config()}.
-doc "A view of a supervised Client context and its immutable settings.".
-opaque client() :: #{
    coordinator := pid(),
    context := reference(),
    overrides := overrides(),
    close_status := atomics:atomics_ref(),
    total_ms := timeout() | undefined
}.

-type identity() :: #{coordinator := pid(), context := reference()}.
-type overrides() :: #{
    set := config() | #{anthropic_user_profile_id := string()} | #{},
    removed := [api_key | auth_token | credentials | profile | config | profiles]
}.
-define(CALL_MS, 5000).
-doc "Normalized configuration used only within the SDK.".
-type config() :: #{
    api_key => string(),
    auth_token => string(),
    credentials => credentials(),
    profiles => profiles(),
    base_url_source := default | selected | credential,
    credential_headers := [binary()],
    client_context => identity(),
    request_started => integer(),
    protocols => [http | http2, ...],
    transport_limits => anthropic_limits:settings(),
    body_limits => anthropic_body:limits(),
    inline_source_limits => anthropic_inline_source:limits(),
    transport => anthropic_transport_adapter:adapter(),
    tracing => anthropic_http:tracing(),
    strict_response_validation => boolean(),
    middleware => [anthropic_http:middleware()],
    auth_mode := bearer | legacy_x_api_key,
    default_headers := [header()],
    default_query := anthropic_http:query(),
    timeout => anthropic_http:timeouts(),
    webhook_key => string() | undefined,
    base_url := string(),
    version := string(),
    connect_timeout := non_neg_integer(),
    recv_timeout := non_neg_integer(),
    max_retries := non_neg_integer(),
    anthropic_user_profile_id := string(),
    anthropic_workspace_id := string(),
    cacertfile := file:filename() | undefined
}.

-doc "Options accepted by `new/1`.".
-type opts() :: #{
    api_key => string() | undefined,
    auth_token => string() | undefined,
    credentials => credentials() | undefined,
    config => credential_config() | undefined,
    profile => binary() | undefined,
    profiles => profiles(),
    protocols => [http | http2, ...],
    transport_limits => anthropic_limits:options(),
    body_limits => anthropic_body:limits(),
    inline_source_limits => anthropic_inline_source:limits(),
    transport => anthropic_transport_adapter:adapter(),
    tracing => anthropic_http:tracing(),
    strict_response_validation => boolean(),
    middleware => [anthropic_http:middleware()],
    webhook_key => string() | undefined,
    auth_mode => bearer | legacy_x_api_key,
    default_headers => [header()],
    default_query => anthropic_http:query(),
    timeout => anthropic_http:timeouts(),
    base_url => string(),
    version => string(),
    connect_timeout => non_neg_integer(),
    recv_timeout => non_neg_integer(),
    max_retries => non_neg_integer(),
    anthropic_user_profile_id => string(),
    anthropic_workspace_id => string(),
    cacertfile => file:filename() | undefined
}.

-doc "Equivalent to new(#{}).".
-spec new() -> {ok, client()} | {error, binary()}.
new() ->
    new(#{}).

-doc """
Starts a supervised Client context and returns an opaque handle.

`Opts` is merged over the defaults. Use either `api_key` or `auth_token`.
An absent or undefined option allows environment fallback. Both credentials
use Bearer authentication by default. Set `auth_mode => legacy_x_api_key`
to send an API key using the previous header.

Opts:
  `api_key` - API key, a string. If missing, falls back to the `ANTHROPIC_API_KEY`
    OS environment variable, then to `ANTHROPIC_AUTH_TOKEN`.
  `auth_token` - static Bearer token, mutually exclusive with other explicit sources.
  `credentials` - portable token-fetch callback and optional cleanup.
  `config` - portable credential configuration with optional URL and headers.
  `profile`, `profiles` - case-sensitive UTF-8 name and explicit profile registry.
    The registry is not itself a credential source.
  `auth_mode` - `bearer` (default) or `legacy_x_api_key`.
  `default_headers`, `default_query` - ordered entry maps. Explicit headers overlay
    compatible environment custom headers. Defaults are empty.
  `timeout` - optional typed phase and total deadline in milliseconds.
  `transport` - optional buffered adapter; the default is the Client-owned Gun pool.
  `middleware` - buffered and SSE opening attempt hooks, outermost first, default empty.
  `tracing` - optional operation/attempt callback, default disabled.
  `webhook_key` - optional signing key retained in configuration for webhook consumers.
  `base_url` - API base URL. Explicit option, then environment, then selected
    profile configuration, then `"https://api.anthropic.com"`.
  `version` - `anthropic-version` header, default `"2026-10-21"`.
  `connect_timeout` - connect timeout in ms, default `5000`.
  `recv_timeout` - request timeout in ms, default `60000`.
  `max_retries` - attempts after the first request for transient errors,
    default `2`; `0` allows at most one wire request.
  `protocols` - `[http]` by default, or configure strict `[http2]` or dual
    `[http2,http]` for TLS. Both orders of dual mode are equivalent.
  `transport_limits` - bounded pool options for a new context.
  `body_limits` - defaults inherited by raw, lazy and multipart requests.
  `anthropic_user_profile_id` - the user profile ID to attribute this request to.
    Use when acting on behalf of a party other than your organization.
  `anthropic_workspace_id` - header to select the Workspace for this request.
  `cacertfile` - path to a PEM file with the CA certificates used to verify the
    server, default `undefined`. When set, requests are made with
    `{verify, verify_peer}`, that file as the trusted store and a hostname
    check. When `undefined`, Gun verifies the peer against the system trust
    store and checks the hostname.

Requires the anthropic application to be started. Returns `{ok, Client}` or
`{error, Reason}` when no API key can be found, the API key is not a non-empty
string of visible ASCII characters (binaries are rejected), or `connect_timeout`,
`recv_timeout` or `max_retries` has a value of the wrong shape.
""".
-spec new(Opts :: opts()) -> {ok, client()} | {error, binary()}.
new(Opts) ->
    case is_map(Opts) of
        true ->
            case valid_timeouts(Opts) of
                true -> open_lifecycle(validate_configuration(Opts));
                false -> {error, <<"Invalid or conflicting timeout settings">>}
            end;
        false ->
            {error, <<"Options MUST be a map">>}
    end.

-doc "Start the shared context for validated settings without opening a connection.".
-spec open_lifecycle({ok, config()} | {error, binary()}) -> {ok, client()} | {error, binary()}.
open_lifecycle({ok, Settings}) ->
    Context = make_ref(),
    CloseStatus = atomics:new(1, []),
    case whereis(anthropic_sup) of
        undefined ->
            {error, <<"Start the anthropic application before creating a Client">>};
        Supervisor ->
            case anthropic_sup:start_client(Supervisor, Context, CloseStatus) of
                {ok, Coordinator} ->
                    initialize_view(
                        #{
                            coordinator => Coordinator,
                            context => Context,
                            overrides => #{set => #{}, removed => []},
                            close_status => CloseStatus,
                            total_ms => total_setting(Settings)
                        },
                        Settings
                    );
                {error, _} ->
                    {error, <<"Could not start Client context">>}
            end
    end;
open_lifecycle({error, _} = Error) ->
    Error.

-doc "Install settings over a redacted call before publishing the newly supervised handle.".
-spec initialize_view(client(), config()) -> {ok, client()} | {error, binary()}.
initialize_view(#{coordinator := Coordinator} = Client, Settings) ->
    case control(Client, {initialize, Settings}, infinity) of
        ok ->
            {ok, Client};
        _ ->
            exit(Coordinator, kill),
            {error, <<"Could not initialize Client context">>}
    end.

-doc "Return the effective SDK configuration for a live view.".
-spec config(client()) -> config().
config(Client) ->
    {ok, Config} = snapshot(Client, infinity),
    Config.

-doc "Obtain coordinator-owned configuration and apply the view before the given deadline.".
-spec snapshot(client(), integer() | infinity) -> {ok, config()} | {error, client_closed | timeout}.
snapshot(
    #{
        coordinator := Coordinator,
        context := Context,
        overrides := #{set := Set, removed := Removed}
    } = Client,
    Deadline
) ->
    case control(Client, settings, Deadline) of
        {ok, Base} ->
            Effective = maps:merge(maps:without(Removed, Base), Set),
            {ok, Effective#{client_context => #{coordinator => Coordinator, context => Context}}};
        {error, _} = Error ->
            Error
    end.

-doc "Read the validated view's deadline default before waiting for its coordinator.".
-spec request_total(client(), anthropic_http:timeouts()) -> timeout() | undefined.
request_total(#{total_ms := Default}, Options) -> maps:get(total_ms, Options, Default).

-doc "Extract the timeout budget without placing resolved credentials in the handle.".
-spec total_setting(config()) -> timeout() | undefined.
total_setting(Settings) -> maps:get(total_ms, maps:get(timeout, Settings, #{}), undefined).

-doc "Internal view omitting the profile header for Batches operations other than create.".
-spec without_profile_header(client()) -> client().
without_profile_header(#{overrides := #{set := Set} = Overrides} = Client) ->
    Client#{overrides := Overrides#{set := Set#{anthropic_user_profile_id => ""}}}.

-doc """
Close the shared context. Return {error, cleanup_timeout} unless cleanup is
confirmed. From the request's own callback, ok acknowledges cancellation.
""".
-spec close(client()) -> ok | {error, cleanup_timeout}.
close(#{coordinator := Coordinator, context := Context, close_status := Mark} = Client) ->
    OwnOperation =
        case get(anthropic_operation) of
            {{Coordinator, Context}, Ref} -> Ref;
            _ -> undefined
        end,
    case control(Client, {close, OwnOperation}, infinity) of
        ok ->
            ok;
        _ ->
            case atomics:get(Mark, 1) of
                1 -> ok;
                _ -> {error, cleanup_timeout}
            end
    end.

-doc "Report whether the shared context has stopped admitting work.".
-spec is_closed(client()) -> boolean().
is_closed(Client) -> control(Client, is_closed, infinity) =/= false.

-doc "Derive immutable settings on the same context; adapter and limits remain context-owned.".
-spec with_options(client(), opts()) -> {ok, client()} | {error, binary()}.
with_options(Client, Options) when is_map(Options) ->
    case
        {snapshot(Client, infinity), control(Client, settings, infinity), valid_timeouts(Options)}
    of
        {{ok, Effective}, {ok, Base}, true} ->
            case copy_configuration(maps:remove(client_context, Effective), Options) of
                {ok, Updated} ->
                    Removed = [
                        K
                     || K <- [api_key, auth_token, credentials, profile, config, profiles],
                        maps:is_key(K, Base),
                        not maps:is_key(K, Updated)
                    ],
                    Set = maps:filter(fun(K, V) -> maps:find(K, Base) =/= {ok, V} end, Updated),
                    {ok, Client#{
                        overrides := #{set => Set, removed => Removed},
                        total_ms := total_setting(Updated)
                    }};
                {error, _} = Error ->
                    Error
            end;
        {_, _, false} ->
            {error, <<"Invalid or conflicting timeout settings">>};
        _ ->
            {error, <<"Client is closed">>}
    end;
with_options(_, _) ->
    {error, <<"Options MUST be a map">>}.

-doc "Derive a view of the same context with the supplied options.".
-spec copy(client(), opts()) -> {ok, client()} | {error, binary()}.
copy(Client, Options) -> with_options(Client, Options).

-doc "Preserve context-owned components and retain resolved credentials unless overridden.".
-spec copy_configuration(config(), opts()) -> {ok, config()} | {error, binary()}.
copy_configuration(Settings, Input) ->
    Options = maps:filter(
        fun(Key, Value) ->
            Value =/= undefined orelse
                not lists:member(Key, [api_key, auth_token, credentials, config, profile])
        end,
        Input
    ),
    case
        {
            maps:is_key(transport, Options),
            maps:is_key(transport_limits, Options),
            anthropic_body:valid_limits(maps:get(body_limits, Options, #{})),
            anthropic_inline_source:valid_limits(maps:get(inline_source_limits, Options, #{})),
            anthropic_credentials:credential_sources(Options)
        }
    of
        {true, _, _, _, _} -> {error, <<"Transport belongs to the shared Client context">>};
        {_, true, _, _, _} -> {error, <<"Transport limits belong to the shared Client context">>};
        {false, false, false, _, _} -> {error, <<"Invalid body_limits">>};
        {false, false, true, false, _} -> {error, <<"Invalid inline_source_limits">>};
        {false, false, true, true, []} -> copy_resolved(merge_view(Settings, Options));
        {false, false, true, true, _} -> copy_auth(Settings, Options)
    end.

-doc "An explicit view override replaces any provenance inherited from the credential.".
-spec merge_view(config(), opts()) -> config().
merge_view(Settings, Options) ->
    Merged = maps:merge(Settings, Options),
    Merged#{
        timeout => view_timeout(Settings, Options),
        body_limits => maps:merge(
            maps:get(body_limits, Settings, #{}),
            maps:get(body_limits, Options, #{})
        ),
        inline_source_limits => anthropic_inline_source:merge_limits(
            maps:get(inline_source_limits, Settings, #{}),
            maps:get(inline_source_limits, Options, #{})
        ),
        base_url_source :=
            case maps:is_key(base_url, Options) of
                true -> selected;
                false -> maps:get(base_url_source, Settings)
            end,
        credential_headers :=
            case maps:is_key(default_headers, Options) of
                true -> [];
                false -> maps:get(credential_headers, Settings)
            end
    }.

-doc "Overlay the supplied timeout phases; a legacy override replaces its inherited typed phase.".
-spec view_timeout(config(), opts()) -> anthropic_http:timeouts().
view_timeout(Settings, Options) ->
    Legacy = [{connect_timeout, connect_ms}, {recv_timeout, receive_ms}],
    Removed = [Phase || {Key, Phase} <- Legacy, maps:is_key(Key, Options)],
    Inherited = maps:without(Removed, maps:get(timeout, Settings, #{})),
    maps:merge(Inherited, maps:get(timeout, Options, #{})).

-doc "Validate a replacement credential source without creating a new context.".
-spec copy_auth(config(), opts()) -> {ok, config()} | {error, binary()}.
copy_auth(Settings, Options) ->
    case maps:get(credentials, Settings, undefined) of
        #{ownership := owned} ->
            {error, <<"Owned credentials belong to the shared Client context">>};
        _ ->
            Base = detach_credential(Settings),
            Merged = (maps:merge(Base, Options))#{timeout => view_timeout(Settings, Options)},
            case validate_configuration(Merged) of
                {ok, #{credentials := #{ownership := owned}}} ->
                    {error, <<"Owned credentials require a new Client context">>};
                {ok, Updated} ->
                    {ok, Updated#{transport_limits := maps:get(transport_limits, Settings)}};
                {error, _} = Error ->
                    Error
            end
    end.

-doc "Remove the previous provider's origin and headers before applying replacement credentials.".
-spec detach_credential(config()) -> opts().
detach_credential(#{base_url_source := Origin, credential_headers := Names} = Settings) ->
    Removed = [
        api_key, auth_token, credentials, transport_limits, base_url_source, credential_headers
    ],
    Base = maps:without(Removed, Settings),
    Filtered = [
        H
     || #{name := Name} = H <- maps:get(default_headers, Settings), not lists:member(Name, Names)
    ],
    case Origin of
        selected -> Base#{default_headers := Filtered};
        _ -> maps:remove(base_url, Base#{default_headers := Filtered})
    end.

-doc "Check copied settings and replace headers without rereading configuration from the environment.".
-spec copy_resolved(config()) -> {ok, config()} | {error, binary()}.
copy_resolved(#{default_headers := Headers} = Client) ->
    case
        {
            anthropic_http:valid_headers(Headers),
            anthropic_credentials:valid_profiles(maps:get(profiles, Client, #{}))
        }
    of
        {true, true} ->
            case Client of
                #{auth_mode := legacy_x_api_key} when not is_map_key(api_key, Client) ->
                    {error, <<"legacy_x_api_key requires an API key">>};
                _ ->
                    check_opts(Client#{
                        default_headers := maps:values(
                            anthropic_credentials:normalize_headers(Headers)
                        )
                    })
            end;
        {false, _} ->
            {error, <<"Invalid or protected custom header">>};
        {_, false} ->
            {error, <<"Invalid profiles registry">>}
    end.

-doc "Validate merged settings before loading custom headers or resolving credentials.".
-spec validate_configuration(opts()) -> {ok, config()} | {error, binary()}.
validate_configuration(Opts) ->
    case anthropic_limits:normalize(maps:get(transport_limits, Opts, #{})) of
        {ok, Limits} ->
            case check_opts((merge_defaults(Opts))#{transport_limits => Limits}) of
                {ok, Client} -> configure_headers(Client, Opts);
                {error, _} = Error -> Error
            end;
        {error, _} ->
            {error, <<"Invalid transport_limits">>}
    end.

-doc "Apply environment and explicit custom headers before resolving authentication.".
-spec configure_headers(config(), opts()) -> {ok, config()} | {error, binary()}.
configure_headers(Client, Opts) ->
    case anthropic_credentials:resolve_headers(maps:get(default_headers, Client)) of
        {ok, Headers} ->
            anthropic_credentials:configure_auth(Client#{default_headers := Headers}, Opts);
        {error, _} = Error ->
            Error
    end.

-doc "Check integer timeout settings and reject two values for the same phase.".
-spec valid_timeouts(opts()) -> boolean().
valid_timeouts(Opts) ->
    Timeout = maps:get(timeout, Opts, #{}),
    anthropic_http:valid_timeout(Timeout) andalso
        not (maps:is_key(connect_timeout, Opts) andalso maps:is_key(connect_ms, Timeout)) andalso
        not (maps:is_key(recv_timeout, Opts) andalso maps:is_key(receive_ms, Timeout)).

-doc "Return the single authentication header selected by the Client.".
-spec auth_header(client() | config()) -> {string(), string()}.
auth_header(#{coordinator := _} = Client) -> auth_header(config(Client));
auth_header(#{api_key := Key, auth_mode := legacy_x_api_key}) -> {"x-api-key", Key};
auth_header(#{api_key := Key}) -> {"authorization", "Bearer " ++ Key};
auth_header(#{auth_token := Token}) -> {"authorization", "Bearer " ++ Token}.

-doc "Resolve authentication for a validated request, with bounded execution for a credential provider.".
-spec authorize(config(), reference(), integer() | infinity) ->
    {ok, config()} | {error, timeout | cancelled | {callback_failed, credentials}}.
authorize(#{credentials := #{fetch := Fetch}} = Client, Ref, Deadline) ->
    Origin = list_to_binary(maps:get(base_url, Client)),
    Key = cache_key(Fetch, Origin),
    Operation = #{ref => Ref, origin => Origin, key => Key, deadline => Deadline},
    cached_or_fetch(Client, Fetch, Operation);
authorize(Client, Ref, Deadline) ->
    case anthropic_callback:check(Ref, Deadline) of
        ok -> {ok, Client};
        {error, _} = Error -> Error
    end.

-doc "Share an in-flight cache miss with other requests in the same credential scope.".
-spec cached_or_fetch(config(), fetch_token(), credential_operation()) ->
    {ok, config()} | {error, timeout | cancelled | {callback_failed, credentials}}.
cached_or_fetch(Client, Fetch, #{ref := Ref, key := Key, deadline := Deadline} = Operation) ->
    case lookup_token(Client, Ref, Key, Deadline) of
        {ok, #{token := Token}} ->
            {ok, Client#{auth_token => binary_to_list(Token)}};
        missing ->
            try
                fetch_token(Client, Fetch, Operation)
            after
                release_refresh(Client, Ref, Key)
            end;
        retry_token ->
            cached_or_fetch(Client, Fetch, Operation);
        {error, client_closed} ->
            {error, cancelled};
        {error, _} = Error ->
            Error
    end.

-doc "Wake other callers even when the refresh failed or its own deadline expired.".
-spec release_refresh(config(), reference(), cache_key()) -> ok.
release_refresh(#{client_context := Identity}, Ref, Key) ->
    _ = control(Identity, {release_refresh, Ref, Key}, infinity),
    ok;
release_refresh(_, _, _) ->
    ok.

-type credential_operation() :: #{
    ref := reference(), origin := binary(), key := cache_key(), deadline := integer() | infinity
}.

-doc "Separate shared-context tokens by provider callback and normalized network origin.".
-spec cache_key(fetch_token(), binary()) -> cache_key().
cache_key(Fetch, Base) ->
    #{scheme := Scheme, host := Host} = Url = uri_string:parse(Base),
    DefaultPort =
        case string:lowercase(Scheme) of
            <<"https">> -> 443;
            <<"http">> -> 80
        end,
    #{
        provider => Fetch,
        scheme => string:lowercase(Scheme),
        host => string:lowercase(Host),
        port => maps:get(port, Url, DefaultPort)
    }.

-doc "Read a token only within its provider and network-origin scope.".
-spec lookup_token(config(), reference(), cache_key(), integer() | infinity) ->
    {ok, token()} | missing | retry_token | {error, client_closed | timeout | cancelled}.
lookup_token(#{client_context := Identity}, Ref, Origin, Deadline) ->
    control(Identity, {cached_token, Ref, Origin}, Deadline);
lookup_token(_, _, _, _) ->
    missing.

-doc "Fetch a token in a cancellable worker and reject invalid or expired values before caching.".
-spec fetch_token(
    config(),
    fun((credential_context()) -> {ok, token()} | {error, atom()}),
    credential_operation()
) -> {ok, config()} | {error, timeout | cancelled | {callback_failed, credentials}}.
fetch_token(Client, Fetch, #{ref := Ref, origin := Origin, deadline := Deadline} = Operation) ->
    Context = #{
        base_url => Origin,
        deadline_ms =>
            case Deadline of
                infinity -> undefined;
                _ -> Deadline
            end
    },
    case anthropic_callback:run(Ref, Deadline, fun() -> Fetch(Context) end) of
        {ok, {ok, #{token := Token, expires_at_ms := Expiry} = Entry}} when
            is_binary(Token), is_integer(Expiry)
        ->
            Value = binary_to_list(Token),
            case
                anthropic_credentials:is_header_value(Value) andalso
                    Expiry > erlang:system_time(millisecond)
            of
                true -> store_token(Client, Operation, Entry);
                false -> {error, {callback_failed, credentials}}
            end;
        {error, Reason} = Error when Reason =:= timeout; Reason =:= cancelled -> Error;
        _ ->
            {error, {callback_failed, credentials}}
    end.

-doc "Publish a validated token only when the live Client still admits this operation.".
-spec store_token(config(), credential_operation(), token()) ->
    {ok, config()} | {error, cancelled | timeout}.
store_token(
    #{client_context := Identity} = Client,
    #{ref := Ref, key := Key, deadline := Deadline},
    #{token := Token} = Entry
) ->
    case anthropic_callback:check(Ref, Deadline) of
        ok ->
            case control(Identity, {store_token, Ref, Key, Entry, Deadline}, Deadline) of
                ok -> {ok, Client#{auth_token => binary_to_list(Token)}};
                {error, client_closed} -> {error, cancelled};
                {error, timeout} -> {error, timeout}
            end;
        {error, _} = Error ->
            Error
    end;
store_token(Client, _, #{token := Token}) ->
    {ok, Client#{auth_token => binary_to_list(Token)}}.

-doc "Invalidate only the cached provider token rejected by this admitted operation.".
-spec reject_token(config(), reference(), integer() | infinity) -> boolean().
reject_token(
    #{
        credentials := #{fetch := Fetch},
        client_context := Identity,
        auth_token := Token,
        base_url := Origin
    },
    Ref,
    Deadline
) ->
    Key = cache_key(Fetch, list_to_binary(Origin)),
    control(Identity, {reject_token, Ref, Key, list_to_binary(Token)}, Deadline) =:= ok;
reject_token(_, _, _) ->
    false.

-doc "Return validated custom headers, including omissions.".
-spec default_headers(client() | config()) -> [header()].
default_headers(#{coordinator := _} = Client) -> default_headers(config(Client));
default_headers(Client) -> maps:get(default_headers, Client, []).

-doc "Describe the current Erlang runtime using the SDK platform header names.".
-spec platform_headers(client() | config()) -> [#{name := binary(), value := binary()}, ...].
platform_headers(_) ->
    {Family, OS} = os:type(),
    OsName =
        case {Family, OS} of
            {unix, darwin} -> <<"MacOS">>;
            {win32, _} -> <<"Windows">>;
            _ -> atom_to_binary(OS)
        end,
    [Machine | _] = string:split(erlang:system_info(system_architecture), "-", all),
    Arch =
        case Machine of
            "x86_64" -> <<"x64">>;
            "aarch64" -> <<"arm64">>;
            _ -> list_to_binary(Machine)
        end,
    Version =
        case application:get_key(anthropic, vsn) of
            {ok, Vsn} -> iolist_to_binary(Vsn);
            undefined -> <<"unknown">>
        end,
    [
        #{name => <<"x-stainless-lang">>, value => <<"erlang">>},
        #{name => <<"x-stainless-package-version">>, value => Version},
        #{name => <<"x-stainless-os">>, value => OsName},
        #{name => <<"x-stainless-arch">>, value => Arch},
        #{name => <<"x-stainless-runtime">>, value => <<"Erlang/OTP">>},
        #{
            name => <<"x-stainless-runtime-version">>,
            value => list_to_binary(erlang:system_info(otp_release))
        }
    ].

-doc "Return the configured webhook signing key for local verification.".
-spec webhook_key(client()) -> string() | undefined.
webhook_key(Client) -> maps:get(webhook_key, config(Client), undefined).

-doc "Dispatch a request and apply strict response validation when a response descriptor is known.".
-spec request(client(), anthropic_http:api_request()) -> anthropic_http:dispatch_result().
request(Client, #{response_descriptor := Descriptor} = Request) ->
    Wire = maps:remove(response_descriptor, Request),
    case snapshot(Client, erlang:monotonic_time(millisecond) + ?CALL_MS) of
        {ok, #{strict_response_validation := true}} ->
            validate_response(
                anthropic_http:dispatch(Client, Wire), maps:get(mode, Wire, parsed), Descriptor
            );
        {ok, _} ->
            anthropic_http:dispatch(Client, Wire);
        {error, _} = Error ->
            Error
    end;
request(Client, Request) ->
    anthropic_http:dispatch(Client, Request).

-doc "Validate decoded data without replacing the existing public response representation.".
-spec validate_response(
    anthropic_http:dispatch_result(),
    parsed | with_metadata | raw | lazy,
    anthropic_schema:descriptor_id()
) -> anthropic_http:dispatch_result().
validate_response({ok, Response}, raw, _) ->
    {ok, anthropic_response:with_default_validation(Response, strict)};
validate_response({ok, Value} = Outcome, parsed, Descriptor) ->
    validate_response_value(Value, Outcome, Descriptor);
validate_response({ok, #{value := Value}} = Outcome, with_metadata, Descriptor) ->
    validate_response_value(Value, Outcome, Descriptor);
validate_response(Outcome, _, _) ->
    Outcome.

-doc "Preserve a successful parsed response or report the exact response model failure.".
-spec validate_response_value(
    term(),
    anthropic_http:dispatch_result(),
    anthropic_schema:descriptor_id()
) -> anthropic_http:dispatch_result().
validate_response_value(Value, Outcome, Descriptor) ->
    case anthropic_model:construct(Descriptor, Value, #{validation => strict}) of
        {ok, _} -> Outcome;
        {error, Reason} -> {error, {response_validation, Reason}}
    end.

-doc "Fetch a first page and retain the immutable Client view for explicit continuation.".
-spec get_api_list(client(), anthropic_page:get_api_list_options()) ->
    {ok, anthropic_page:page()} | {error, anthropic_page:page_error()}.
get_api_list(Client, Options) -> anthropic_page:request(Client, Options).

-doc "Send a buffered GET request.".
-spec get(client(), anthropic_http:method_options()) -> anthropic_http:dispatch_result().
get(Client, Options) -> request(Client, Options#{method => get}).

-doc "Send a buffered DELETE request.".
-spec delete(client(), anthropic_http:method_options()) -> anthropic_http:dispatch_result().
delete(Client, Options) -> request(Client, Options#{method => delete}).

-doc "Send a buffered POST request.".
-spec post(client(), anthropic_http:method_options()) -> anthropic_http:dispatch_result().
post(Client, Options) -> request(Client, Options#{method => post}).

-doc "Send a buffered PUT request.".
-spec put(client(), anthropic_http:method_options()) -> anthropic_http:dispatch_result().
put(Client, Options) -> request(Client, Options#{method => put}).

-doc "Send a buffered PATCH request.".
-spec patch(client(), anthropic_http:method_options()) -> anthropic_http:dispatch_result().
patch(Client, Options) -> request(Client, Options#{method => patch}).

-doc "Copy a request descriptor and validate its overrides before dispatch.".
-spec copy_request(anthropic_http:api_request(), anthropic_http:request_overrides()) ->
    {ok, anthropic_http:api_request()} | {error, {invalid_option, atom()}}.
copy_request(Request, Overrides) when is_map(Request), is_map(Overrides) ->
    anthropic_http:validate_request(maps:merge(Request, Overrides));
copy_request(_, _) ->
    {error, {invalid_option, request}}.

-doc "Overlay explicit options on the SDK defaults; an explicit base URL overrides the environment.".
-spec merge_defaults(opts()) -> config().
merge_defaults(Opts) ->
    Defaults = #{
        auth_mode => bearer,
        default_headers => [],
        default_query => [],
        base_url_source =>
            case maps:is_key(base_url, Opts) orelse os:getenv("ANTHROPIC_BASE_URL") =/= false of
                true -> selected;
                false -> default
            end,
        credential_headers => [],
        webhook_key => env_webhook_key(),
        base_url => os:getenv("ANTHROPIC_BASE_URL", "https://api.anthropic.com"),
        version => "2026-10-21",
        connect_timeout => 5000,
        recv_timeout => 60000,
        max_retries => 2,
        anthropic_user_profile_id => "",
        anthropic_workspace_id => "",
        cacertfile => undefined
    },
    maps:merge(
        Defaults,
        maps:filter(
            fun(Key, Value) -> Key =/= webhook_key orelse Value =/= undefined end,
            maps:without([api_key, auth_token, base_url_source, credential_headers], Opts)
        )
    ).

-doc "Load the optional webhook key without exposing its value.".
-spec env_webhook_key() -> string() | undefined.
env_webhook_key() ->
    case os:getenv("ANTHROPIC_WEBHOOK_SIGNING_KEY") of
        false -> undefined;
        Value -> Value
    end.

-doc """
Checks the shape of the options the requests depend on, so a wrong value is
reported by `new/1` instead of failing in the transport later. Returns the first
failed check.
""".
-spec check_opts(Client :: config()) -> {ok, config()} | {error, binary()}.
check_opts(
    #{
        connect_timeout := ConnTimeout,
        recv_timeout := RecvTimeout,
        max_retries := MaxRetries,
        auth_mode := AuthMode,
        base_url := BaseUrl,
        default_query := Query
    } = Client
) ->
    Tracing = maps:get(tracing, Client, disabled),
    Errors = [
        Error
     || {false, Error} <- [
            {valid_transport(Client), <<"Invalid transport adapter">>},
            {
                is_boolean(maps:get(strict_response_validation, Client, false)),
                <<"Invalid strict_response_validation">>
            },
            {
                anthropic_body:valid_limits(maps:get(body_limits, Client, #{})),
                <<"Invalid body_limits">>
            },
            {
                Tracing =:= disabled orelse is_function(Tracing, 1),
                <<"Invalid tracing callback">>
            },
            {
                anthropic_inline_source:valid_limits(maps:get(inline_source_limits, Client, #{})),
                <<"Invalid inline_source_limits">>
            },
            {
                anthropic_http:valid_middleware(maps:get(middleware, Client, [])),
                <<"Invalid middleware callbacks">>
            },
            {
                anthropic_credentials:valid_webhook_key(maps:get(webhook_key, Client, undefined)),
                <<"Invalid webhook signing key">>
            },
            {lists:member(AuthMode, [bearer, legacy_x_api_key]), <<"Invalid auth_mode">>},
            {
                anthropic_credentials:valid_base_url(BaseUrl),
                <<"base_url MUST be an absolute HTTP or HTTPS URL">>
            },
            {anthropic_http:valid_query(Query), <<"Invalid default_query">>},
            {
                anthropic_credentials:is_header_value(maps:get(version, Client)),
                <<"Invalid anthropic-version">>
            },
            {is_timeout(ConnTimeout), <<"connect_timeout MUST be a non-negative integer">>},
            {is_timeout(RecvTimeout), <<"recv_timeout MUST be a non-negative integer">>},
            {
                is_integer(MaxRetries) andalso MaxRetries >= 0,
                <<"max_retries MUST be a non-negative integer">>
            }
        ]
    ],
    case Errors of
        [] -> normalize_protocols(Client);
        [Error | _] -> {error, Error}
    end.

-doc "Validate an explicitly configured adapter; the built-in HTTP profile is borrowed.".
-spec valid_transport(config()) -> boolean().
valid_transport(#{transport := Adapter}) -> anthropic_transport_adapter:valid(Adapter);
valid_transport(_) -> true.

-doc "Check an Erlang timeout input before passing it to the transport.".
-spec is_timeout(non_neg_integer()) -> boolean().
is_timeout(Value) when is_integer(Value), Value >= 0 ->
    true;
is_timeout(_) ->
    false.

-type deadline() :: integer() | infinity.
-type cleanup() :: fun(() -> ok).
-type operation() :: #{caller := pid(), monitor := reference(), owner_monitor := reference()}.
-type refresh() :: #{leader := reference(), waiters := #{reference() => gen_server:from()}}.
-type state() :: #{
    context := reference(),
    settings := config(),
    close_status := atomics:atomics_ref(),
    requests := #{reference() => operation()},
    closed := boolean(),
    close_waiters := [gen_server:from()],
    cleanup_deadline => integer(),
    cleanup_failed := boolean(),
    cleanup_result => ok | {error, cleanup_timeout},
    cleanup := [cleanup()],
    tokens := #{cache_key() => token()},
    refreshes := #{cache_key() => refresh()},
    connections := #{reference() => connection()},
    leases := #{reference() => lease_entry()},
    pending := [pending()],
    admissions := [admission()]
}.
-type route() :: #{
    url := binary(),
    protocols := [http | http2, ...],
    tls_opts := [ssl:tls_client_option()],
    connect_ms := timeout()
}.
-type connection() :: #{
    route := route(),
    worker := pid(),
    monitor := reference(),
    gun => pid(),
    gun_monitor => reference(),
    gun_down => boolean(),
    worker_down => boolean(),
    protocol => http | http2,
    peer_limit := non_neg_integer() | infinity,
    draining := boolean(),
    idle_tag => reference()
}.
-type lease_entry() :: #{
    physical := reference(),
    operation := reference(),
    owner := pid(),
    monitor := reference(),
    stream => gun:stream_ref(),
    releasing => gen_server:from() | undefined,
    opening => gen_server:from()
}.
-type pending() :: #{
    lease := reference(),
    operation := reference(),
    from := gen_server:from(),
    route := route(),
    deadline := deadline()
}.
-type admission() :: #{
    ref := reference(),
    owner := pid(),
    from := gen_server:from(),
    deadline := deadline(),
    monitors => [reference()]
}.
-type lease() :: #{lease := reference(), gun := pid(), protocol := http | http2}.
-type command() ::
    {initialize, config()}
    | settings
    | is_closed
    | {close, reference() | undefined}
    | {register, reference(), pid(), deadline()}
    | {release, reference(), boolean()}
    | {cached_token, reference(), cache_key()}
    | {release_refresh, reference(), cache_key()}
    | {reject_token, reference(), cache_key(), binary()}
    | {store_token, reference(), cache_key(), token(), deadline()}
    | {acquire, reference(), reference(), route(), deadline()}
    | {stream, reference(), gun:stream_ref()}
    | {checkin, reference(), boolean()}
    | {draining, reference()}.
-type reply() ::
    ok
    | boolean()
    | {ok, config() | token() | lease()}
    | missing
    | retry_token
    | {error,
        client_closed
        | timeout
        | cleanup_timeout
        | pool_busy
        | connection_failed
        | cancelled
        | {failed_connect, [{inet, tls, {tls_alert, {atom(), string()}}}]}}.

-type starting() :: #{context := reference(), close_status := atomics:atomics_ref()}.

-doc "Start a temporary coordinator using only nonsecret supervisor child arguments.".
-spec start_link(reference(), atomics:atomics_ref()) -> gen_server:start_ret().
start_link(Context, CloseStatus) ->
    gen_server:start_link(?MODULE, {Context, CloseStatus}, []).

-doc "Initialize the coordinator without configuration callbacks or network I/O.".
-spec init({reference(), atomics:atomics_ref()}) -> {ok, starting()}.
init({Context, CloseStatus}) ->
    process_flag(trap_exit, true),
    {ok, #{context => Context, close_status => CloseStatus}}.

-doc "Install the validated configuration and empty operation registries.".
-spec configured(starting(), config()) -> state().
configured(Starting, Settings) ->
    Cleanup = [
        Close
     || #{ownership := owned, close := Close} <- [
            maps:get(credentials, Settings, undefined), maps:get(transport, Settings, undefined)
        ]
    ],
    Starting#{
        settings => Settings,
        requests => #{},
        closed => false,
        close_waiters => [],
        cleanup_failed => false,
        cleanup => Cleanup,
        tokens => #{},
        refreshes => #{},
        connections => #{},
        leases => #{},
        pending => [],
        admissions => []
    }.

-doc "Expose only context and lifecycle state in OTP diagnostics.".
-spec format_status(gen_server:format_status()) -> gen_server:format_status().
format_status(Status) ->
    maps:map(
        fun
            (state, #{context := Context, closed := Closed}) ->
                #{context => Context, closed => Closed};
            (log, _) ->
                [];
            (_, _) ->
                redacted
        end,
        Status
    ).

-doc "Use the handle's context reference and cap the call by the remaining absolute deadline.".
-spec control(identity() | client(), command(), deadline()) -> reply().
control(#{coordinator := Coordinator, context := Context}, Command, Deadline) when
    element(1, Command) =:= acquire; element(1, Command) =:= cached_token
->
    Operation =
        case Command of
            {acquire, _, Ref, _, _} -> Ref;
            {cached_token, Ref, _} -> Ref
        end,
    case anthropic_callback:check(Operation, Deadline) of
        ok ->
            Request = gen_server:send_request(Coordinator, {Context, Command}),
            await_acquire(Request, Operation, Deadline);
        {error, _} = Error ->
            Error
    end;
control(#{coordinator := Coordinator, context := Context}, Command, Deadline) ->
    case command_wait(Command, Deadline) of
        0 ->
            {error, timeout};
        Wait ->
            try
                gen_server:call(Coordinator, {Context, Command}, Wait)
            catch
                exit:{timeout, _} -> {error, timeout};
                exit:_ -> {error, client_closed}
            end
    end.

-doc "Wait for admission or a shared credential refresh under the operation's deadline and cancellation.".
-spec await_acquire(gen_server:request_id(), reference(), deadline()) -> reply().
await_acquire(Request, Operation, Deadline) ->
    case anthropic_callback:check(Operation, Deadline) of
        ok ->
            case gen_server:wait_response(Request, min(25, remaining(Deadline))) of
                {reply, Reply} -> Reply;
                {error, _} -> {error, client_closed};
                timeout -> await_acquire(Request, Operation, Deadline)
            end;
        {error, _} = Error ->
            _ = gen_server:receive_response(Request, 0),
            Error
    end.

-doc "Use the user budget for queued calls and cap short service calls separately.".
-spec command_wait(command(), deadline()) -> timeout().
command_wait({register, _, _, _}, Deadline) -> remaining(Deadline);
command_wait(_, Deadline) -> min(?CALL_MS, remaining(Deadline)).

-doc "Compute the remaining user budget independently of coordinator service time.".
-spec remaining(deadline()) -> timeout().
remaining(infinity) -> infinity;
remaining(Deadline) -> max(0, Deadline - erlang:monotonic_time(millisecond)).

-doc "Schedule queue expiry only when the caller supplied a finite deadline.".
-spec queue_timer(deadline(), {pending_expired | admission_expired, reference()}) -> ok.
queue_timer(infinity, _) ->
    ok;
queue_timer(Deadline, Message) ->
    _ = erlang:send_after(remaining(Deadline), self(), Message),
    ok.

-doc "Run a buffered driver independently of its caller so owner death still allows transport cleanup.".
-spec run_buffered(identity(), deadline(), fun((reference()) -> Result)) ->
    Result | {error, client_closed | timeout | cancelled | pool_busy | cleanup_timeout}
when
    Result :: {ok, term()} | {error, term()}.
run_buffered(Identity, Deadline, Work) ->
    Owner = self(),
    Tag = make_ref(),
    {Driver, Monitor} = spawn_monitor(fun() ->
        Result = run_owned(Identity, Deadline, Work, fun(_) -> ok end, Owner),
        Owner ! {Tag, Result}
    end),
    receive
        {Tag, Result} ->
            _ = demonitor(Monitor, [flush]),
            Result;
        {'DOWN', Monitor, process, Driver, _} ->
            {error, cancelled}
    end.

-doc "Admit a request before callbacks and release it when its buffered work or handoff ends.".
-spec run(identity(), deadline(), fun((reference()) -> Result), fun((Result) -> ok)) ->
    Result | {error, client_closed | timeout | cancelled | pool_busy | cleanup_timeout}
when
    Result :: {ok, term()} | {error, term()}.
run(Identity, Deadline, Work, Discard) ->
    run_owned(Identity, Deadline, Work, Discard, self()).

-doc "Keep request and wire ownership separate while registering the original caller.".
-spec run_owned(identity(), deadline(), fun((reference()) -> Result), fun((Result) -> ok), pid()) ->
    Result | {error, client_closed | timeout | cancelled | pool_busy | cleanup_timeout}
when
    Result :: {ok, term()} | {error, term()}.
run_owned(
    #{coordinator := Coordinator, context := Context} = Identity, Deadline, Work, Discard, Owner
) ->
    Ref = make_ref(),
    case control(Identity, {register, Ref, Owner, Deadline}, Deadline) of
        ok ->
            Previous = erlang:put(anthropic_operation, {{Coordinator, Context}, Ref}),
            try Work(Ref) of
                Result ->
                    Failed =
                        case Result of
                            {error, {body_preparation_error, #{cleanup := unconfirmed}}} -> true;
                            {error, {callback_failed, transport_cleanup}} -> true;
                            {error, cleanup_timeout} -> true;
                            _ -> false
                        end,
                    case control(Identity, {release, Ref, Failed}, infinity) of
                        ok ->
                            deliver(Ref, Result, Discard);
                        _ ->
                            ok = Discard(Result),
                            case Result of
                                {error, _} = Error -> Error;
                                {ok, _} -> {error, cleanup_timeout}
                            end
                    end
            after
                restore_operation(Previous),
                gen_server:cast(Coordinator, {Context, {abandon, Ref}})
            end;
        {error, _} = Error ->
            gen_server:cast(Coordinator, {Context, {abandon, Ref}}),
            Error
    end.

-doc "Discard the result if close won before the operation was released.".
-spec deliver(reference(), Result, fun((Result) -> ok)) -> Result | {error, cancelled}.
deliver(Ref, Result, Discard) ->
    receive
        {anthropic_cancel, Ref} ->
            ok = Discard(Result),
            {error, cancelled}
    after 0 -> Result
    end.

-doc "Restore the enclosing callback identity after a nested request.".
-spec restore_operation(undefined | {{pid(), reference()}, reference()}) -> ok.
restore_operation(undefined) ->
    _ = erase(anthropic_operation),
    ok;
restore_operation(Previous) ->
    _ = erlang:put(anthropic_operation, Previous),
    ok.

-doc "Validate context, authorize Gun registration, and route coordinator calls.".
-spec handle_call(
    shutdown_context
    | {reference(), command()}
    | {connection_started, reference(), reference(), pid(), pid()},
    gen_server:from(),
    state() | starting()
) ->
    {reply, reply(), state() | starting()}
    | {noreply, state()}
    | {stop, coordinator_failed | {shutdown, {client_closed, reference()}}, state()}.
handle_call({Context, {initialize, Settings}}, _, #{context := Context} = State) when
    not is_map_key(settings, State)
->
    {reply, ok, configured(State, Settings)};
handle_call(_, _, State) when not is_map_key(settings, State) ->
    {reply, {error, client_closed}, State};
handle_call(shutdown_context, From, State) ->
    client_call({close, undefined}, From, State);
handle_call({Context, Command}, From, #{context := Context} = State) ->
    try
        client_call(Command, From, State)
    catch
        _:_ -> {stop, coordinator_failed, State}
    end;
handle_call(
    {connection_started, Physical, Physical, Worker, Gun},
    {Gun, _},
    #{connections := Connections, closed := false} = State
) ->
    case maps:find(Physical, Connections) of
        {ok, #{worker := Worker, draining := false} = Entry} ->
            {reply, ok, State#{
                connections := Connections#{
                    Physical := Entry#{gun => Gun, gun_monitor => monitor(process, Gun)}
                }
            }};
        _ ->
            {reply, {error, client_closed}, State}
    end;
handle_call(_, _, State) ->
    {reply, {error, client_closed}, State}.

-doc "Perform one operation on a checked context.".
-spec client_call(command(), gen_server:from(), state()) ->
    {reply, reply(), state()}
    | {noreply, state()}
    | {stop, {shutdown, {client_closed, reference()}}, state()}.
client_call({initialize, _}, _, State) ->
    {reply, {error, client_closed}, State};
client_call(is_closed, _, #{closed := Closed} = State) ->
    {reply, Closed, State};
client_call({close, _}, _, #{cleanup_result := Result} = State) ->
    {reply, Result, State};
client_call({close, Ref}, From, #{requests := Requests, close_waiters := Waiters} = State) ->
    case maps:is_key(Ref, Requests) of
        true ->
            gen_server:reply(From, ok),
            begin_close(State);
        false ->
            begin_close(State#{close_waiters := [From | Waiters]})
    end;
client_call({release, Ref, Failed}, From, #{cleanup_failed := Old} = State) ->
    gen_server:reply(From, ok),
    finish_close(drain_admission(drop_request(Ref, State#{cleanup_failed := Old orelse Failed})));
client_call({checkin, Lease, Clean}, From, State) ->
    checkin(Lease, Clean, From, State);
client_call(_, _, #{closed := true} = State) ->
    {reply, {error, client_closed}, State};
client_call(settings, _, #{settings := Settings} = State) ->
    {reply, {ok, Settings}, State};
client_call({register, Ref, Owner, Deadline}, From, State) ->
    register_request(#{ref => Ref, owner => Owner, from => From, deadline => Deadline}, State);
client_call({reject_token, Ref, Key, Token}, _, #{requests := Requests, tokens := Tokens} = State) ->
    case {maps:is_key(Ref, Requests), maps:find(Key, Tokens)} of
        {false, _} -> {reply, {error, client_closed}, State};
        {true, {ok, #{token := Token}}} -> {reply, ok, State#{tokens := maps:remove(Key, Tokens)}};
        {true, _} -> {reply, ok, State}
    end;
client_call({cached_token, Ref, Key}, From, #{requests := Requests, tokens := Tokens} = State) ->
    Now = erlang:system_time(millisecond),
    case {maps:is_key(Ref, Requests), maps:find(Key, Tokens)} of
        {false, _} ->
            {reply, {error, client_closed}, State};
        {true, {ok, #{expires_at_ms := Expiry} = Token}} when Expiry > Now ->
            {reply, {ok, Token}, State};
        _ ->
            queue_refresh(Ref, Key, From, State)
    end;
client_call({release_refresh, Ref, Key}, _, #{refreshes := Refreshes} = State) ->
    Next =
        case maps:find(Key, Refreshes) of
            {ok, #{leader := Ref, waiters := Waiters}} ->
                reply_refresh_waiters(Waiters, retry_token),
                maps:remove(Key, Refreshes);
            _ ->
                Refreshes
        end,
    {reply, ok, State#{refreshes := Next}};
client_call(
    {store_token, Ref, Key, Token, Deadline}, _, #{requests := Requests, tokens := Tokens} = State
) ->
    case {maps:is_key(Ref, Requests), remaining(Deadline)} of
        {false, _} -> {reply, {error, client_closed}, State};
        {true, 0} -> {reply, {error, timeout}, State};
        {true, _} -> {reply, ok, State#{tokens := Tokens#{Key => Token}}}
    end;
client_call({acquire, Ref, Operation, Route, Deadline}, From, #{requests := Requests} = State) ->
    case maps:is_key(Operation, Requests) of
        true ->
            acquire(
                #{
                    lease => Ref,
                    operation => Operation,
                    route => Route,
                    deadline => Deadline,
                    from => From
                },
                State
            );
        false ->
            {reply, {error, cancelled}, State}
    end;
client_call({stream, Ref, Stream}, {Owner, _}, #{leases := Leases} = State) ->
    case maps:find(Ref, Leases) of
        {ok, #{owner := Owner} = Lease} ->
            {reply, ok, State#{leases := Leases#{Ref := Lease#{stream => Stream}}}};
        _ ->
            {reply, {error, cancelled}, State}
    end;
client_call({draining, Ref}, _, #{leases := Leases, connections := Connections} = State) ->
    case maps:find(Ref, Leases) of
        {ok, #{physical := Physical}} ->
            Entry = maps:get(Physical, Connections),
            {reply, ok, State#{connections := Connections#{Physical := Entry#{draining := true}}}};
        error ->
            {reply, {error, cancelled}, State}
    end.

-doc "Discard abandoned local admission or cancel an unclaimed lease.".
-spec handle_cast({reference(), {abandon | abandon_lease, reference()}}, state() | starting()) ->
    {noreply, state() | starting()} | {stop, {shutdown, {client_closed, reference()}}, state()}.
handle_cast(_, State) when not is_map_key(settings, State) ->
    {noreply, State};
handle_cast({Context, {abandon, Ref}}, #{context := Context} = State) ->
    finish_close(drain_admission(drop_request(Ref, State)));
handle_cast({Context, {abandon_lease, Ref}}, #{context := Context} = State) ->
    {noreply, cancel_lease(Ref, undefined, State)};
handle_cast(_, State) ->
    {noreply, State}.

-doc "Contain failures from asynchronous work without exposing exception arguments to OTP.".
-spec handle_info(term(), state() | starting()) ->
    {noreply, state() | starting()}
    | {stop, coordinator_failed | {shutdown, {client_closed, reference()}}, state()}.
handle_info(_, State) when not is_map_key(settings, State) -> {noreply, State};
handle_info(Message, State) ->
    try
        coordinator_info(Message, State)
    catch
        _:_ -> {stop, coordinator_failed, State}
    end.

-doc "Route process exits, lease acknowledgements, and pool notifications by identity.".
-spec coordinator_info(term(), state()) ->
    {noreply, state()} | {stop, {shutdown, {client_closed, reference()}}, state()}.
coordinator_info({'DOWN', Monitor, process, _, _}, State) ->
    finish_close(drain_admission(process_down(Monitor, drop_waiter(Monitor, State))));
coordinator_info(
    {connection_ready, Physical, Physical, Worker, Gun, #{protocol := Protocol}}, State
) ->
    {noreply, connection_ready(Physical, Worker, Gun, Protocol, State)};
coordinator_info({connection_settings, Physical, Worker, Settings}, State) ->
    {noreply, update_peer_limit(Physical, Worker, Settings, State)};
coordinator_info({connection_stream_done, Physical, Worker, {cancelled, Stream}}, State) ->
    finish_close(stream_cancelled(Physical, Worker, Stream, State));
coordinator_info({connection_timeout, Physical, Physical, Worker, _}, State) ->
    {noreply, fail_opening(Physical, Worker, timeout, State)};
coordinator_info({connection_tls_error, Physical, Physical, Worker, Alert}, State) ->
    {noreply,
        fail_opening(Physical, Worker, {failed_connect, [{inet, tls, {tls_alert, Alert}}]}, State)};
coordinator_info({connection_failed, Physical, Physical, Worker}, State) ->
    {noreply, fail_opening(Physical, Worker, connection_failed, State)};
coordinator_info({idle_expired, Physical, Tag}, #{connections := Connections} = State) ->
    case maps:find(Physical, Connections) of
        {ok, #{idle_tag := Tag}} -> {noreply, retire(Physical, State)};
        _ -> {noreply, State}
    end;
coordinator_info({pending_expired, Ref}, #{pending := Pending} = State) ->
    {Expired, Rest} = lists:partition(fun(#{lease := Lease}) -> Lease =:= Ref end, Pending),
    lists:foreach(fun(#{from := From}) -> gen_server:reply(From, {error, timeout}) end, Expired),
    {noreply, State#{pending := Rest}};
coordinator_info({admission_expired, Ref}, #{admissions := Waiting} = State) ->
    {Expired, Rest} = lists:partition(fun(#{ref := R}) -> R =:= Ref end, Waiting),
    lists:foreach(fun(Entry) -> reply_waiter(Entry, timeout) end, Expired),
    {noreply, State#{admissions := Rest}};
coordinator_info(close_deadline, #{close_waiters := Waiters} = State) ->
    lists:foreach(fun(From) -> gen_server:reply(From, {error, cleanup_timeout}) end, Waiters),
    {noreply, State#{close_waiters := [], cleanup_failed := true}};
coordinator_info(_, State) ->
    {noreply, State}.

-doc "Elect one refresh leader per scope and defer other calls until the slot is free.".
-spec queue_refresh(reference(), cache_key(), gen_server:from(), state()) ->
    {reply, missing, state()} | {noreply, state()}.
queue_refresh(Ref, Key, From, #{refreshes := Refreshes} = State) ->
    case maps:find(Key, Refreshes) of
        {ok, #{waiters := Waiters} = Refresh} ->
            Next = Refresh#{waiters := Waiters#{Ref => From}},
            {noreply, State#{refreshes := Refreshes#{Key := Next}}};
        error ->
            Next = #{leader => Ref, waiters => #{}},
            {reply, missing, State#{refreshes := Refreshes#{Key => Next}}}
    end.

-doc "Release a dead leader's slot and remove any obsolete waiter for the operation.".
-spec drop_refresh(reference(), #{cache_key() => refresh()}) -> #{cache_key() => refresh()}.
drop_refresh(Ref, Refreshes) ->
    maps:fold(
        fun
            (_, #{leader := Leader, waiters := Waiters}, Acc) when Leader =:= Ref ->
                reply_refresh_waiters(Waiters, retry_token),
                Acc;
            (Key, #{waiters := Waiters} = Refresh, Acc) ->
                Acc#{Key => Refresh#{waiters := maps:remove(Ref, Waiters)}}
        end,
        #{},
        Refreshes
    ).

-doc "Wake the deferred calls without placing token values in replies to obsolete requests.".
-spec reply_refresh_waiters(
    #{reference() => gen_server:from()}, retry_token | {error, client_closed}
) -> ok.
reply_refresh_waiters(Waiters, Reply) ->
    maps:foreach(fun(_, From) -> gen_server:reply(From, Reply) end, Waiters).

-doc "Remove an operation after its worker returned, preserving separate transport leases.".
-spec drop_request(reference(), state()) -> state().
drop_request(Ref, #{requests := Requests, admissions := Waiting, pending := Pending} = State) ->
    {Abandoned, RestWaiting} = lists:partition(fun(#{ref := R}) -> R =:= Ref end, Waiting),
    lists:foreach(fun(Entry) -> reply_waiter(Entry, cancelled) end, Abandoned),
    Next = State#{
        admissions := RestWaiting,
        pending := [P || #{operation := Operation} = P <- Pending, Operation =/= Ref],
        refreshes := drop_refresh(Ref, maps:get(refreshes, State))
    },
    case maps:take(Ref, Requests) of
        {#{monitor := Monitor, owner_monitor := OwnerMonitor}, Rest} ->
            _ = demonitor(Monitor, [flush]),
            _ = demonitor(OwnerMonitor, [flush]),
            Next#{requests := Rest};
        error ->
            Next
    end.

-doc "Close admission, cancel requests, reject waiting leases, and retire physical connections.".
-spec begin_close(state()) ->
    {noreply, state()} | {stop, {shutdown, {client_closed, reference()}}, state()}.
begin_close(#{closed := true} = State) ->
    finish_close(State);
begin_close(
    #{
        requests := Requests,
        pending := Pending,
        admissions := Waiting,
        connections := Connections,
        refreshes := Refreshes
    } = State
) ->
    maps:foreach(fun(Ref, #{caller := Caller}) -> Caller ! {anthropic_cancel, Ref} end, Requests),
    maps:foreach(
        fun(_, #{waiters := Waiters}) -> reply_refresh_waiters(Waiters, {error, client_closed}) end,
        Refreshes
    ),
    lists:foreach(
        fun(#{from := From}) -> gen_server:reply(From, {error, client_closed}) end,
        Pending
    ),
    lists:foreach(fun(Entry) -> reply_waiter(Entry, client_closed) end, Waiting),
    _ = erlang:send_after(?CALL_MS, self(), close_deadline),
    Deadline = erlang:monotonic_time(millisecond) + ?CALL_MS,
    Next = State#{
        closed := true,
        tokens := #{},
        refreshes := #{},
        pending := [],
        admissions := [],
        cleanup_deadline => Deadline
    },
    finish_close(lists:foldl(fun retire/2, Next, maps:keys(Connections))).

-doc "Confirm close only after physical workers and operations have stopped.".
-spec finish_close(state()) ->
    {noreply, state()} | {stop, {shutdown, {client_closed, reference()}}, state()}.
finish_close(#{cleanup_result := _} = State) ->
    {noreply, State};
finish_close(
    #{
        closed := true,
        requests := Requests,
        connections := Connections,
        cleanup := Cleanup,
        cleanup_deadline := Deadline,
        close_waiters := Waiters,
        cleanup_failed := Failed,
        close_status := Mark,
        context := Context
    } = State
) when
    map_size(Requests) =:= 0, map_size(Connections) =:= 0
->
    Result = finish_components(Cleanup, Deadline, Failed),
    case Result of
        ok -> ok = atomics:put(Mark, 1, 1);
        _ -> ok
    end,
    lists:foreach(fun(From) -> gen_server:reply(From, Result) end, Waiters),
    case Result of
        ok -> {stop, {shutdown, {client_closed, Context}}, State#{cleanup := []}};
        _ -> {noreply, State#{cleanup := [], close_waiters := [], cleanup_result => Result}}
    end;
finish_close(State) ->
    {noreply, State}.

-doc "Close owned callbacks within the single cleanup budget.".
-spec finish_components([cleanup()], deadline(), boolean()) -> ok | {error, cleanup_timeout}.
finish_components([], _, false) ->
    ok;
finish_components([], _, true) ->
    {error, cleanup_timeout};
finish_components([Close | Rest], Deadline, Failed) ->
    Result = anthropic_callback:run(make_ref(), Deadline, Close),
    finish_components(Rest, Deadline, Failed orelse Result =/= {ok, ok}).

-doc "Bound fallback owned-component cleanup during direct supervisor shutdown.".
-spec terminate(term(), state() | starting()) -> ok.
terminate(_, #{cleanup := [_ | _] = Cleanup}) ->
    _ = finish_components(Cleanup, erlang:monotonic_time(millisecond) + ?CALL_MS - 500, false),
    ok;
terminate(_, _) ->
    ok.

-doc "Reuse a matching available connection or acquire a bounded new physical connection.".
-spec acquire(pending(), state()) -> {reply, reply(), state()} | {noreply, state()}.
acquire(#{deadline := Deadline, route := Route} = Pending, State) ->
    case remaining(Deadline) of
        0 ->
            {reply, {error, timeout}, State};
        _ ->
            case available(Route, State) of
                {ok, Physical, Connection} -> checkout(Pending, Physical, Connection, State);
                none -> acquire_connection(Pending, State)
            end
    end.

-doc "Find a live matching connection below its negotiated concurrency limit.".
-spec available(route(), state()) -> {ok, reference(), connection()} | none.
available(Route, #{connections := Connections} = State) ->
    Matches = [
        {Physical, Entry}
     || {Physical,
            #{
                route := Existing,
                protocol := Protocol,
                peer_limit := Peer,
                draining := false
            } = Entry} <- maps:to_list(Connections),
        maps:remove(connect_ms, Existing) =:= maps:remove(connect_ms, Route),
        lease_count(Physical, State) < stream_limit(Protocol, Peer)
    ],
    case Matches of
        [{Physical, Entry} | _] -> {ok, Physical, Entry};
        [] -> none
    end.

-doc "An HTTP/1.1 connection is exclusively leased; HTTP/2 respects peer SETTINGS.".
-spec stream_limit(http | http2, non_neg_integer() | infinity) -> non_neg_integer() | infinity.
stream_limit(http, _) -> 1;
stream_limit(http2, Peer) -> Peer.

-doc "Count leases including those waiting for cancellation confirmation.".
-spec lease_count(reference(), state()) -> non_neg_integer().
lease_count(Physical, #{leases := Leases}) ->
    length([ok || #{physical := Ref} <- maps:values(Leases), Ref =:= Physical]).

-doc "Prefer new capacity; if full, retire an idle mismatching connection before queuing.".
-spec acquire_connection(pending(), state()) -> {reply, reply(), state()} | {noreply, state()}.
acquire_connection(Pending, #{connections := Connections, settings := Settings} = State) ->
    case map_size(Connections) < maps:get(max_connections, maps:get(transport_limits, Settings)) of
        true ->
            open_connection(Pending, State);
        false ->
            Idle = [Ref || {Ref, #{draining := false, idle_tag := _}} <- maps:to_list(Connections)],
            case Idle of
                [Ref | _] -> queue_lease(Pending, retire(Ref, State), true);
                [] -> queue_lease(Pending, State, false)
            end
    end.

-doc "Queue FIFO under the configured waiter cap, with an explicit deadline.".
-spec queue_lease(pending(), state(), boolean()) -> {reply, reply(), state()} | {noreply, state()}.
queue_lease(
    #{lease := Ref, deadline := Deadline} = Entry,
    #{pending := Pending, admissions := Waiting, settings := Settings} = State,
    ReplacingIdle
) ->
    case
        ReplacingIdle orelse
            (maps:get(pool_wait, maps:get(transport_limits, Settings)) =:= true andalso
                length(Pending) + length(Waiting) <
                    maps:get(max_waiters, maps:get(transport_limits, Settings)))
    of
        true ->
            ok = queue_timer(Deadline, {pending_expired, Ref}),
            {noreply, State#{pending := Pending ++ [Entry]}};
        false ->
            {reply, {error, pool_busy}, State}
    end.

-doc "Start the connection owner on demand and register it before it opens Gun.".
-spec open_connection(pending(), state()) -> {reply, reply(), state()} | {noreply, state()}.
open_connection(
    #{lease := Ref, operation := Operation, from := From, route := Route, deadline := Deadline},
    #{connections := Connections, leases := Leases} = State
) ->
    Physical = make_ref(),
    Connect = min(maps:get(connect_ms, Route), remaining(Deadline)),
    case
        anthropic_connection_worker:start_link(Route#{
            coordinator_pid => self(),
            attempt_ref => Physical,
            lease_ref => Physical,
            connect_ms := Connect
        })
    of
        {ok, Worker} ->
            Entry = #{
                route => Route,
                worker => Worker,
                monitor => monitor(process, Worker),
                peer_limit => infinity,
                draining => false
            },
            Lease = (new_lease(Physical, Operation, From))#{opening => From},
            {noreply, State#{
                connections := Connections#{Physical => Entry}, leases := Leases#{Ref => Lease}
            }};
        {error, _} ->
            {reply, {error, connection_failed}, State}
    end.

-doc "Create a lease owned by the request driver or retained SSE reader.".
-spec new_lease(reference(), reference(), gen_server:from()) -> lease_entry().
new_lease(Physical, Operation, {Owner, _}) ->
    #{
        physical => Physical,
        operation => Operation,
        owner => Owner,
        monitor => monitor(process, Owner)
    }.

-doc "Return an available connection lease while invalidating any previous idle timer.".
-spec checkout(pending(), reference(), connection(), state()) -> {reply, reply(), state()}.
checkout(
    #{lease := Ref, operation := Operation, from := From},
    Physical,
    #{gun := Gun, protocol := Protocol} = Connection,
    #{leases := Leases, connections := Connections} = State
) ->
    {reply, {ok, #{lease => Ref, gun => Gun, protocol => Protocol}}, State#{
        leases := Leases#{Ref => new_lease(Physical, Operation, From)},
        connections := Connections#{Physical := maps:remove(idle_tag, Connection)}
    }}.

-doc "Complete the registered opening lease only when the matching worker is ready.".
-spec connection_ready(reference(), pid(), pid(), http | http2, state()) -> state().
connection_ready(
    Physical, Worker, Gun, Protocol, #{connections := Connections, leases := Leases} = State
) ->
    case maps:find(Physical, Connections) of
        {ok, #{worker := Worker, gun := Gun, draining := false} = Entry} ->
            Updated = maps:map(
                fun
                    (Ref, #{physical := P, opening := From} = Lease) when P =:= Physical ->
                        gen_server:reply(
                            From, {ok, #{lease => Ref, gun => Gun, protocol => Protocol}}
                        ),
                        maps:remove(opening, Lease);
                    (_, Lease) ->
                        Lease
                end,
                Leases
            ),
            drain(State#{
                connections := Connections#{Physical := Entry#{protocol => Protocol}},
                leases := Updated
            });
        _ ->
            State
    end.

-doc "Apply cumulative SETTINGS updates to the physical connection and drain waiting acquisitions.".
-spec update_peer_limit(
    reference(), pid(), #{max_concurrent_streams => non_neg_integer()}, state()
) -> state().
update_peer_limit(Physical, Worker, Settings, #{connections := Connections} = State) ->
    case maps:find(Physical, Connections) of
        {ok, #{worker := Worker, peer_limit := Old} = Entry} ->
            Peer = maps:get(max_concurrent_streams, Settings, Old),
            drain(State#{connections := Connections#{Physical := Entry#{peer_limit := Peer}}});
        _ ->
            State
    end.

-doc "Return reusable leases immediately; cancellation waits for the worker or stream acknowledgement.".
-spec checkin(reference(), boolean(), gen_server:from(), state()) ->
    {reply, reply(), state()} | {noreply, state()}.
checkin(Ref, true, {Owner, _}, #{leases := Leases} = State) ->
    case maps:find(Ref, Leases) of
        {ok, #{owner := Owner, physical := Physical}} ->
            {reply, ok, drain(idle(Physical, remove_lease(Ref, State)))};
        _ ->
            {reply, ok, State}
    end;
checkin(Ref, false, {Owner, _} = From, #{leases := Leases} = State) ->
    case maps:find(Ref, Leases) of
        {ok, #{owner := Owner}} -> {noreply, cancel_lease(Ref, From, State)};
        _ -> {reply, ok, State}
    end.

-doc "Cancel one known H2 stream; retire a physical connection when stream identity is unconfirmed.".
-spec cancel_lease(reference(), gen_server:from() | undefined, state()) -> state().
cancel_lease(
    Ref, From, #{leases := Leases, connections := Connections, pending := Pending} = State
) ->
    case maps:find(Ref, Leases) of
        {ok, #{physical := Physical} = Lease} ->
            Entry = maps:get(Physical, Connections),
            Updated = State#{leases := Leases#{Ref := Lease#{releasing => From}}},
            case {maps:get(protocol, Entry, undefined), maps:find(stream, Lease)} of
                {http2, {ok, Stream}} ->
                    maps:get(worker, Entry) ! {cancel_stream, Stream},
                    Updated;
                _ ->
                    retire(Physical, Updated)
            end;
        error ->
            State#{pending := [P || #{lease := PendingRef} = P <- Pending, PendingRef =/= Ref]}
    end.

-doc "Accept an H2 cancellation only from the worker and stream that own the lease.".
-spec stream_cancelled(reference(), pid(), gun:stream_ref(), state()) -> state().
stream_cancelled(Physical, Worker, Stream, #{leases := Leases, connections := Connections} = State) ->
    case maps:find(Physical, Connections) of
        {ok, #{worker := Worker}} ->
            Updated = maps:fold(
                fun
                    (Ref, #{physical := P, stream := S, releasing := From}, Acc) when
                        P =:= Physical, S =:= Stream
                    ->
                        reply_checkin(From),
                        remove_lease(Ref, Acc);
                    (_, _, Acc) ->
                        Acc
                end,
                State,
                Leases
            ),
            drain(idle(Physical, Updated));
        _ ->
            State
    end.

-doc "Record physical retirement and keep the entry until the worker exits.".
-spec retire(reference(), state()) -> state().
retire(Physical, #{connections := Connections} = State) ->
    case maps:find(Physical, Connections) of
        {ok, #{worker := Worker} = Entry} ->
            Worker ! stop,
            State#{connections := Connections#{Physical := Entry#{draining := true}}};
        error ->
            State
    end.

-doc "Remove a confirmed lease and its operation-owner monitor.".
-spec remove_lease(reference(), state()) -> state().
remove_lease(Ref, #{leases := Leases} = State) ->
    case maps:take(Ref, Leases) of
        {#{monitor := Monitor}, Rest} ->
            _ = demonitor(Monitor, [flush]),
            State#{leases := Rest};
        error ->
            State
    end.

-doc "Give a completed connection an idle lease, or retire it when it cannot be reused.".
-spec idle(reference(), state()) -> state().
idle(Physical, #{connections := Connections, settings := Settings, closed := Closed} = State) ->
    Entry = maps:get(Physical, Connections),
    Count = length([ok || #{idle_tag := _} <- maps:values(Connections)]),
    case
        {
            lease_count(Physical, State),
            Closed orelse maps:get(draining, Entry) orelse
                Count >= maps:get(max_idle_connections, maps:get(transport_limits, Settings))
        }
    of
        {0, true} ->
            retire(Physical, State);
        {0, false} ->
            Tag = make_ref(),
            _ =
                case maps:get(keepalive_expiry_ms, maps:get(transport_limits, Settings)) of
                    null -> ok;
                    Ms -> _ = erlang:send_after(Ms, self(), {idle_expired, Physical, Tag})
                end,
            State#{connections := Connections#{Physical := Entry#{idle_tag => Tag}}};
        _ ->
            State
    end.

-doc "When capacity is returned, serve the earliest live waiter.".
-spec drain(state()) -> state().
drain(State) -> drain_connections(drain_admission(State)).

-doc "Serve connection waiters after operation admission has been updated.".
-spec drain_connections(state()) -> state().
drain_connections(#{closed := true} = State) ->
    State;
drain_connections(#{pending := []} = State) ->
    State;
drain_connections(
    #{
        pending := [
            #{route := Route, deadline := Deadline, from := {Owner, _} = From} = Head | Tail
        ],
        connections := Connections,
        settings := Settings
    } = State
) ->
    Next = State#{pending := Tail},
    case remaining(Deadline) > 0 andalso is_process_alive(Owner) of
        false ->
            gen_server:reply(From, {error, timeout}),
            drain(Next);
        true ->
            case available(Route, State) of
                {ok, Physical, Entry} ->
                    {reply, Reply, Checked} = checkout(Head, Physical, Entry, Next),
                    gen_server:reply(From, Reply),
                    drain(Checked);
                none when
                    map_size(Connections) <
                        map_get(max_connections, map_get(transport_limits, Settings))
                ->
                    case open_connection(Head, Next) of
                        {reply, Reply, Failed} ->
                            gen_server:reply(From, Reply),
                            drain(Failed);
                        {noreply, Opening} ->
                            Opening
                    end;
                none ->
                    State
            end
    end.

-doc "Reply to a waiter only when stream reset or physical retirement was confirmed.".
-spec reply_checkin(gen_server:from() | undefined) -> ok.
reply_checkin(undefined) -> ok;
reply_checkin(From) -> gen_server:reply(From, ok).

-doc "Fail any unopened lease and retire only the matching starting connection.".
-spec fail_opening(
    reference(),
    pid(),
    timeout | connection_failed | {failed_connect, [{inet, tls, {tls_alert, {atom(), string()}}}]},
    state()
) -> state().
fail_opening(Physical, Worker, Reason, #{connections := Connections, leases := Leases} = State) ->
    case maps:find(Physical, Connections) of
        {ok, #{worker := Worker}} ->
            maps:foreach(
                fun
                    (_, #{physical := P, opening := From}) when P =:= Physical ->
                        gen_server:reply(From, {error, Reason});
                    (_, _) ->
                        ok
                end,
                Leases
            ),
            retire(Physical, State);
        _ ->
            State
    end.

-doc "Owner death requests cancellation; worker DOWN confirms retirement of every associated lease.".
-spec process_down(reference(), state()) -> state().
process_down(
    Monitor, #{connections := Connections, leases := Leases, requests := Requests} = State
) ->
    case
        [
            {Physical, Entry}
         || {Physical, #{monitor := WorkerMonitor} = Entry} <- maps:to_list(Connections),
            Monitor =:= WorkerMonitor orelse Monitor =:= maps:get(gun_monitor, Entry, undefined)
        ]
    of
        [{Physical, Entry}] ->
            confirm_retirement(Physical, Monitor, Entry, State);
        [] ->
            WithRequests = maps:fold(
                fun
                    (Ref, #{monitor := M}, Acc) when M =:= Monitor -> drop_request(Ref, Acc);
                    (Ref, #{owner_monitor := M, caller := Driver}, Acc) when M =:= Monitor ->
                        Driver ! {anthropic_cancel, Ref},
                        Acc;
                    (_, _, Acc) ->
                        Acc
                end,
                State,
                Requests
            ),
            maps:fold(
                fun
                    (Ref, #{monitor := M}, Acc) when M =:= Monitor ->
                        cancel_lease(Ref, undefined, Acc);
                    (_, _, Acc) ->
                        Acc
                end,
                WithRequests,
                Leases
            )
    end.

-doc "Keep retired capacity until both the worker and its registered Gun process have stopped.".
-spec confirm_retirement(reference(), reference(), connection(), state()) -> state().
confirm_retirement(Physical, Monitor, #{monitor := Monitor} = Entry, State) ->
    case {maps:get(gun_down, Entry, false), maps:find(gun, Entry)} of
        {true, _} ->
            release_physical(Physical, State);
        {false, error} ->
            release_physical(Physical, State);
        {false, {ok, Gun}} ->
            exit(Gun, kill),
            put_connection(Physical, Entry#{worker_down => true, draining := true}, State)
    end;
confirm_retirement(Physical, _, #{worker_down := true}, State) ->
    release_physical(Physical, State);
confirm_retirement(Physical, _, Entry, State) ->
    put_connection(Physical, Entry#{gun_down => true, draining := true}, State).

-doc "Persist the physical connection while waiting for its other monitor.".
-spec put_connection(reference(), connection(), state()) -> state().
put_connection(Physical, Entry, #{connections := Connections} = State) ->
    State#{connections := Connections#{Physical := Entry}}.

-doc "Resolve waiting calls only after both physical processes have terminated.".
-spec release_physical(reference(), state()) -> state().
release_physical(Physical, #{connections := Connections, leases := Leases} = State) ->
    Updated = maps:fold(
        fun
            (Ref, #{physical := P} = Lease, Acc) when P =:= Physical ->
                case maps:find(opening, Lease) of
                    {ok, From} -> gen_server:reply(From, {error, connection_failed});
                    error -> ok
                end,
                reply_checkin(maps:get(releasing, Lease, undefined)),
                maps:get(owner, Lease) ! {anthropic_connection_down, Ref},
                remove_lease(Ref, Acc);
            (_, _, Acc) ->
                Acc
        end,
        State#{connections := maps:remove(Physical, Connections)},
        Leases
    ),
    drain(Updated).

-doc "Validate protocol preferences and canonicalize dual mode before pooling.".
-spec normalize_protocols(config()) -> {ok, config()} | {error, binary()}.
normalize_protocols(Client) ->
    case {maps:get(protocols, Client, [http]), maps:is_key(transport, Client)} of
        {[http], _} -> {ok, Client#{protocols => [http]}};
        {[http2], false} -> {ok, Client#{protocols => [http2]}};
        {[http2, http], false} -> {ok, Client#{protocols => [http2, http]}};
        {[http, http2], false} -> {ok, Client#{protocols => [http2, http]}};
        _ -> {error, <<"Invalid protocols or incompatible transport adapter">>}
    end.

-doc "Count each admitted operation once, including SSE leases retained after handoff.".
-spec request_capacity(state()) -> boolean().
request_capacity(#{
    settings := #{transport_limits := #{max_requests := Limit}},
    requests := Requests,
    leases := Leases
}) ->
    Active = sets:from_list(maps:keys(Requests) ++ [R || #{operation := R} <- maps:values(Leases)]),
    sets:size(Active) < Limit.

-doc "Admit a request or enqueue it under the shared waiter limit.".
-spec register_request(admission(), state()) -> {reply, reply(), state()} | {noreply, state()}.
register_request(
    #{ref := Ref, deadline := Deadline} = Entry,
    #{
        admissions := Waiting,
        pending := Pending,
        settings := #{transport_limits := #{pool_wait := Wait, max_waiters := Max}}
    } = State
) ->
    case {remaining(Deadline), request_capacity(State)} of
        {0, _} ->
            {reply, {error, timeout}, State};
        {_, true} ->
            {reply, ok, admit_request(Entry, State)};
        {_, false} when Wait, length(Waiting) + length(Pending) < Max ->
            ok = queue_timer(Deadline, {admission_expired, Ref}),
            #{owner := Owner, from := {Caller, _}} = Entry,
            Monitors = [monitor(process, Pid) || Pid <- lists:usort([Owner, Caller])],
            {noreply, State#{admissions := Waiting ++ [Entry#{monitors => Monitors}]}};
        _ ->
            {reply, {error, pool_busy}, State}
    end.

-doc "Monitor both the request owner and its driver for cancellation and cleanup.".
-spec admit_request(admission(), state()) -> state().
admit_request(#{ref := Ref, owner := Owner, from := {Caller, _}}, #{requests := Requests} = State) ->
    Work = #{
        caller => Caller,
        monitor => monitor(process, Caller),
        owner_monitor => monitor(process, Owner)
    },
    State#{requests := Requests#{Ref => Work}}.

-doc "Admit queued operations in order when their deadline and owner are still live.".
-spec drain_admission(state()) -> state().
drain_admission(#{closed := true} = State) ->
    State;
drain_admission(#{admissions := []} = State) ->
    State;
drain_admission(#{admissions := [Entry | Rest]} = State) ->
    case request_capacity(State) of
        false ->
            State;
        true ->
            #{from := {Caller, _} = From, owner := Owner, deadline := Deadline} = Entry,
            Next = State#{admissions := Rest},
            case
                remaining(Deadline) > 0 andalso is_process_alive(Caller) andalso
                    is_process_alive(Owner)
            of
                true ->
                    clear_waiter(Entry),
                    gen_server:reply(From, ok),
                    drain_admission(admit_request(Entry, Next));
                false ->
                    reply_waiter(Entry, timeout),
                    drain_admission(Next)
            end
    end.

-doc "Release admission slots immediately when a queued caller or its driver dies.".
-spec drop_waiter(reference(), state()) -> state().
drop_waiter(Monitor, #{admissions := Waiting} = State) ->
    {Down, Rest} = lists:partition(
        fun(#{monitors := Monitors}) -> lists:member(Monitor, Monitors) end, Waiting
    ),
    lists:foreach(fun(Entry) -> reply_waiter(Entry, cancelled) end, Down),
    State#{admissions := Rest}.

-doc "Release the pair of admission monitors before replying to an unsuccessful waiter.".
-spec reply_waiter(admission(), timeout | cancelled | client_closed) -> ok.
reply_waiter(#{from := From} = Entry, Reason) ->
    clear_waiter(Entry),
    gen_server:reply(From, {error, Reason}).

-doc "Remove queue monitors once an admission entry leaves the waiting state.".
-spec clear_waiter(admission()) -> ok.
clear_waiter(#{monitors := Monitors}) ->
    lists:foreach(fun(Monitor) -> demonitor(Monitor, [flush]) end, Monitors).
