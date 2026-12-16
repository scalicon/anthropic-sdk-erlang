%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_credentials).

-moduledoc "Resolve credentials, profile defaults and protected header layers before a Client sends requests.".

-export([scope_bearer/2]).

-export([
    credential_sources/1,
    valid_profiles/1,
    normalize_headers/1,
    configure_auth/2,
    resolve_headers/1,
    is_header_value/1,
    valid_base_url/1,
    valid_webhook_key/1,
    apply_request_headers/2
]).

-type secret_source() :: api_key | auth_token | 'ANTHROPIC_API_KEY' | 'ANTHROPIC_AUTH_TOKEN'.
-type static_auth() :: #{api_key := string()} | #{auth_token := string()}.
-type resolved_auth() ::
    #{api_key := string()}
    | #{auth_token := string()}
    | #{credentials := anthropic_client:credentials()}.
-type auth_failure() ::
    missing_credential
    | conflicting_credentials
    | unsupported_source
    | {invalid_credential, secret_source()}.
-type auth_result() :: {ok, resolved_auth()} | {error, auth_failure()}.

-doc "Borrow the Client context and replace only its scoped Bearer credential for a workflow.".
-spec scope_bearer(anthropic_client:client(), binary()) ->
    {ok, anthropic_client:client()} | {error, binary()}.
scope_bearer(Client, Key) ->
    case anthropic_client:snapshot(Client, infinity) of
        {ok, #{base_url := Url, default_headers := Headers}} ->
            anthropic_client:copy(Client, #{
                base_url => Url,
                default_headers => Headers,
                auth_mode => bearer,
                auth_token => binary_to_list(Key)
            });
        _ ->
            {error, <<"Client is closed">>}
    end.

-doc "Install the resolved credential and preserve the constructor's binary error messages.".
-spec configure_auth(anthropic_client:config(), anthropic_client:opts()) ->
    {ok, anthropic_client:config()} | {error, binary()}.
configure_auth(Client, Opts) ->
    Sources = credential_sources(Opts),
    case valid_profiles(maps:get(profiles, Opts, #{})) of
        true ->
            case resolve_auth(Sources, Opts) of
                {ok, Auth} -> set_auth(configure_profile(Client, Sources, Opts), Auth);
                {error, Reason} -> {error, list_to_binary(auth_error(Reason))}
            end;
        false ->
            {error, <<"Invalid profiles registry">>}
    end.

-doc "Validate each case-sensitive UTF-8 profile name and provider configuration before use.".
-spec valid_profiles(term()) -> boolean().
valid_profiles(Profiles) when is_map(Profiles) ->
    maps:fold(
        fun
            (Name, Config, Valid) when is_binary(Name), Name =/= <<>> ->
                Valid andalso is_list(unicode:characters_to_list(Name)) andalso
                    element(1, resolve_config(Config)) =:= ok;
            (_, _, _) ->
                false
        end,
        true,
        Profiles
    );
valid_profiles(_) ->
    false.

-doc "Apply profile defaults below an explicit base URL, environment URL and caller headers.".
-spec configure_profile(
    anthropic_client:config(),
    [api_key | auth_token | credentials | config | profile],
    anthropic_client:opts()
) ->
    anthropic_client:config().
configure_profile(Client, [config], #{config := Config} = Opts) ->
    apply_config(Client, Config, Opts);
configure_profile(Client, [profile], #{profile := Name, profiles := Profiles} = Opts) ->
    apply_config(Client, maps:get(Name, Profiles), Opts);
configure_profile(Client, _, _) ->
    Client.

-doc "Merge normalized profile headers below explicit or environment custom headers.".
-spec apply_config(
    anthropic_client:config(), anthropic_client:credential_config(), anthropic_client:opts()
) -> anthropic_client:config().
apply_config(Client, Config, Opts) ->
    Custom = normalize_headers(maps:get(default_headers, Client)),
    ConfigHeaders = normalize_headers(maps:get(headers, Config, [])),
    Headers = maps:merge(ConfigHeaders, Custom),
    FromCredential =
        maps:is_key(base_url, Config) andalso not maps:is_key(base_url, Opts) andalso
            os:getenv("ANTHROPIC_BASE_URL") =:= false,
    Base =
        case FromCredential of
            true -> maps:get(base_url, Config);
            false -> maps:get(base_url, Client)
        end,
    Client#{
        base_url := Base,
        default_headers := maps:values(Headers),
        base_url_source :=
            case FromCredential of
                true -> credential;
                false -> maps:get(base_url_source, Client)
            end,
        credential_headers := maps:keys(maps:without(maps:keys(Custom), ConfigHeaders))
    }.

-doc "Resolve exactly one explicit source, or fall back to static environment credentials.".
-spec credential_sources(anthropic_client:opts()) ->
    [api_key | auth_token | credentials | config | profile].
credential_sources(Opts) ->
    [
        Name
     || Name <- [api_key, auth_token, credentials, config, profile],
        maps:get(Name, Opts, undefined) =/= undefined
    ].

-doc "Resolve a profile from the caller's explicit registry, with no ambient file lookup.".
-spec resolve_auth(
    [api_key | auth_token | credentials | config | profile], anthropic_client:opts()
) ->
    auth_result().
resolve_auth(Sources, Opts) ->
    case Sources of
        [] ->
            env_auth();
        [api_key] ->
            validate_secret(api_key, maps:get(api_key, Opts));
        [auth_token] ->
            validate_secret(auth_token, maps:get(auth_token, Opts));
        [credentials] ->
            validate_provider(maps:get(credentials, Opts));
        [config] ->
            resolve_config(maps:get(config, Opts));
        [profile] ->
            resolve_config(
                maps:get(maps:get(profile, Opts), maps:get(profiles, Opts, #{}), undefined)
            );
        _ ->
            {error, conflicting_credentials}
    end.

-doc "Validate the provider callback without invoking or exposing it.".
-spec validate_provider(term()) -> auth_result().
validate_provider(#{fetch := Fetch} = Provider) when is_function(Fetch, 1) ->
    Close = maps:get(close, Provider, undefined),
    Ownership = maps:get(ownership, Provider, borrowed),
    case
        (Close =:= undefined orelse is_function(Close, 0)) andalso
            (Ownership =:= borrowed orelse Ownership =:= owned)
    of
        true -> {ok, #{credentials => Provider}};
        false -> {error, unsupported_source}
    end;
validate_provider(_) ->
    {error, unsupported_source}.

-doc "Extract and validate the callback from a portable credential configuration.".
-spec resolve_config(term()) -> auth_result().
resolve_config(#{credentials := Provider} = Config) ->
    case
        valid_base_url(maps:get(base_url, Config, "https://api.anthropic.com")) andalso
            anthropic_http:valid_headers(maps:get(headers, Config, []))
    of
        true -> validate_provider(Provider);
        false -> {error, unsupported_source}
    end;
resolve_config(_) ->
    {error, unsupported_source}.

-doc "Prefer a nonempty environment API key over an environment token.".
-spec env_auth() ->
    {ok, static_auth()} | {error, missing_credential | {invalid_credential, secret_source()}}.
env_auth() ->
    case {os:getenv("ANTHROPIC_API_KEY", ""), os:getenv("ANTHROPIC_AUTH_TOKEN", "")} of
        {"", ""} ->
            {error, missing_credential};
        {"", Token} ->
            validate_secret('ANTHROPIC_AUTH_TOKEN', Token);
        {Key, ""} ->
            validate_secret('ANTHROPIC_API_KEY', Key);
        {Key, _} ->
            logger:warning("ANTHROPIC_API_KEY takes precedence over ANTHROPIC_AUTH_TOKEN"),
            validate_secret('ANTHROPIC_API_KEY', Key)
    end.

-doc "Validate a static credential without retaining its value in an error.".
-spec validate_secret(secret_source(), string() | undefined) ->
    {ok, static_auth()} | {error, {invalid_credential, secret_source()}}.
validate_secret(Source, Secret) ->
    case is_header_value(Secret) of
        true ->
            Name =
                case Source of
                    'ANTHROPIC_API_KEY' -> api_key;
                    'ANTHROPIC_AUTH_TOKEN' -> auth_token;
                    _ -> Source
                end,
            {ok, #{Name => Secret}};
        false ->
            {error, {invalid_credential, Source}}
    end.

-doc "Describe a credential failure without disclosing the credential.".
-spec auth_error(auth_failure()) -> nonempty_string().
auth_error(missing_credential) ->
    "api_key is not set in Opts or in the ANTHROPIC_API_KEY environment variable";
auth_error(unsupported_source) ->
    "Invalid credential source or profile";
auth_error(conflicting_credentials) ->
    "Credential sources are mutually exclusive";
auth_error({invalid_credential, 'ANTHROPIC_API_KEY'}) ->
    "ANTHROPIC_API_KEY MUST be a string of visible ASCII characters";
auth_error({invalid_credential, Source}) ->
    atom_to_list(Source) ++ " MUST be a non-empty string of visible ASCII characters".

-doc "Install just the chosen credential, rejecting a token in legacy API-key mode.".
-spec set_auth(anthropic_client:config(), resolved_auth()) ->
    {ok, anthropic_client:config()} | {error, binary()}.
set_auth(#{auth_mode := legacy_x_api_key}, Auth) when not is_map_key(api_key, Auth) ->
    {error, <<"legacy_x_api_key requires an API key">>};
set_auth(Client, Auth) ->
    {ok,
        maps:merge(
            maps:without([api_key, auth_token, credentials, config, profile], Client),
            Auth
        )}.

-doc "Merge validated custom headers. Explicit names replace environment names case-insensitively.".
-spec resolve_headers([anthropic_client:header()]) ->
    {ok, [anthropic_client:header()]} | {error, binary()}.
resolve_headers(Explicit) ->
    Env = unicode:characters_to_binary(os:getenv("ANTHROPIC_CUSTOM_HEADERS", "")),
    EnvHeaders = [
        #{name => iolist_to_binary(string:trim(Key)), value => iolist_to_binary(string:trim(Value))}
     || Line <- binary:split(Env, <<"\n">>, [global]),
        [Key, Value] <- [binary:split(Line, <<":">>)]
    ],
    case anthropic_http:valid_headers(EnvHeaders) andalso anthropic_http:valid_headers(Explicit) of
        true ->
            {ok,
                maps:values(maps:merge(normalize_headers(EnvHeaders), normalize_headers(Explicit)))};
        false ->
            {error, <<"Invalid or protected custom header">>}
    end.

-doc "Index header entries by lower-case name, retaining the last entry for each name.".
-spec normalize_headers([anthropic_client:header()]) -> #{binary() => anthropic_client:header()}.
normalize_headers(Headers) ->
    lists:foldl(
        fun(#{name := Name, value := Value}, Acc) ->
            Lower = list_to_binary(string:lowercase(binary_to_list(Name))),
            Acc#{Lower => #{name => Lower, value => Value}}
        end,
        #{},
        Headers
    ).

-doc "Accept absolute HTTP(S) origins and optional base paths; reject user info, query and fragment.".
-spec valid_base_url(string()) -> boolean().
valid_base_url(Value) when is_list(Value), Value =/= [] ->
    case uri_string:parse(Value) of
        #{scheme := Scheme, host := [_ | _]} = Parts when Scheme =:= "http"; Scheme =:= "https" ->
            not lists:any(fun(Key) -> maps:is_key(Key, Parts) end, [userinfo, fragment, query]);
        _ ->
            false
    end;
valid_base_url(_) ->
    false.

-doc """
`true` for a non-empty proper list of visible ASCII characters (`$!`..`$~`),
the value an HTTP header can carry as is. Rejects binaries, atoms, improper
lists and control characters such as `\r\n`.
""".
-spec is_header_value(string()) -> boolean().
is_header_value([_ | _] = Value) when is_list(Value) ->
    try
        lists:all(fun(Char) -> is_integer(Char) andalso Char >= $! andalso Char =< $~ end, Value)
    catch
        error:function_clause -> false
    end;
is_header_value(_) ->
    false.

-doc "Validate the configured key's string shape without exposing its value or performing verification.".
-spec valid_webhook_key(term()) -> boolean().
valid_webhook_key(undefined) ->
    true;
valid_webhook_key(Key) when is_list(Key) ->
    try unicode:characters_to_list(Key) of
        Key -> true;
        _ -> false
    catch
        error:badarg -> false
    end;
valid_webhook_key(_) ->
    false.

-doc "Replace case-insensitive inherited fields and retain repeated surviving call values.".
-spec apply_request_headers([{string(), string()}], [anthropic_client:header()]) ->
    [{string(), string()}].
apply_request_headers(Base, Headers) ->
    Keys = [binary_to_list(string:lowercase(Name)) || #{name := Name} <- Headers],
    Existing = [
        {Name, Value}
     || {Name, Value} <- Base, not lists:member(string:lowercase(Name), Keys)
    ],
    Effective = lists:foldl(
        fun
            (#{name := Name, value := omit}, Acc) ->
                Lower = binary_to_list(string:lowercase(Name)),
                [{Key, Value} || {Key, Value} <- Acc, Key =/= Lower];
            (#{name := Name, value := Value}, Acc) ->
                [{binary_to_list(string:lowercase(Name)), binary_to_list(Value)} | Acc]
        end,
        [],
        Headers
    ),
    combine_helper_header(Base, Headers, Existing ++ lists:reverse(Effective)).

-doc "Append distinct helper tags case-insensitively and respect an explicit omission.".
-spec combine_helper_header(
    [{string(), string()}],
    [anthropic_client:header()],
    [{string(), string()}]
) -> [{string(), string()}].
combine_helper_header(Base, Headers, Result) ->
    Name = "x-stainless-helper",
    Updates = [
        Value
     || #{name := Key, value := Value} <- Headers,
        string:lowercase(Key) =:= <<"x-stainless-helper">>
    ],
    case Updates of
        [] ->
            Result;
        _ ->
            Initial = [V || {K, V} <- Base, string:lowercase(K) =:= Name],
            Tokens = lists:foldl(
                fun helper_tokens/2, lists:foldl(fun helper_tokens/2, [], Initial), Updates
            ),
            Rest = [{K, V} || {K, V} <- Result, string:lowercase(K) =/= Name],
            case Tokens of
                [] -> Rest;
                _ -> Rest ++ [{Name, string:join(Tokens, ", ")}]
            end
    end.

-doc "Collect trimmed helper tokens in stable first-occurrence order.".
-spec helper_tokens(binary() | string() | omit, [string()]) -> [string()].
helper_tokens(omit, _) ->
    [];
helper_tokens(Value, Acc) when is_binary(Value) ->
    helper_tokens(binary_to_list(Value), Acc);
helper_tokens(Value, Acc) ->
    lists:foldl(
        fun(Token, Current) ->
            Trimmed = string:trim(Token),
            case Trimmed =:= [] orelse lists:member(Trimmed, Current) of
                true -> Current;
                false -> Current ++ [Trimmed]
            end
        end,
        Acc,
        string:split(Value, ",", all)
    ).
