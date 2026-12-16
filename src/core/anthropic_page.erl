%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_page).

-moduledoc "Immutable cursor pages backed by the existing Client request path.".

-export([request/2, items/1, metadata/1, has_next_page/1, next_page_info/1, next/1, fold_pages/3]).
-export_type([page/0, kind/0, get_api_list_options/0, page_error/0, page_info/0]).

-type kind() :: cursor | token | page_cursor | bidirectional | report.
-type item_mode() ::
    parsed | #{descriptor := anthropic_schema:descriptor_id(), validation => tolerant | strict}.
-type item() :: json:decode_value() | anthropic_model:model().
-type query() :: anthropic_http:query().
-type page_info() ::
    #{query := query()} | #{url := binary()} | #{json := #{binary() => json:decode_value()}}.
-type get_api_list_options() :: #{
    request := anthropic_http:api_request(), kind := kind(), items => item_mode()
}.
-type page_error() ::
    {page_error, #{
        reason :=
            invalid_page
            | invalid_continuation
            | cycle
            | page_limit
            | item_limit
            | client_closed
            | {dispatch, term()},
        metadata => anthropic_http:metadata()
    }}.
-type page_payload() :: #{binary() => json:decode_value()}.
-type request() :: anthropic_http:api_request().
-opaque page() :: #{
    client := anthropic_client:client(),
    request := request(),
    kind := kind(),
    item_mode := item_mode(),
    items := [item()],
    payload := page_payload(),
    metadata := anthropic_http:metadata(),
    target := binary(),
    info := page_info() | none
}.
-type fold_input(A) :: #{'fun' := fun((page(), A) -> {cont, A} | {halt, A}), acc := A}.
-type page_budget() :: 1..4294967295.
-type fold_options() :: #{max_pages => page_budget(), max_items => page_budget()}.
-type fold_error(A) ::
    {page_fold_error, #{
        reason := page_error() | callback_failed,
        pages := non_neg_integer(),
        items := non_neg_integer(),
        acc := A
    }}.
-type fold_state() :: #{
    pages := non_neg_integer(),
    items := non_neg_integer(),
    max_pages := page_budget(),
    max_items := page_budget(),
    visited := #{binary() => true}
}.

-doc "Fetch a first page with observed metadata using the supplied Client view.".
-spec request(anthropic_client:client(), get_api_list_options()) ->
    {ok, page()} | {error, page_error()}.
request(Client, #{request := #{method := Method} = Request, kind := Kind} = Options) when
    Method =:= get; Method =:= post
->
    ItemMode = maps:get(items, Options, parsed),
    case valid_options(Kind, Request, ItemMode, maps:keys(Options)) of
        true ->
            fetch(Client, #{
                request => Request#{mode => with_metadata}, kind => Kind, items => ItemMode
            });
        false ->
            page_error(invalid_page)
    end;
request(_, _) ->
    page_error(invalid_page).

-doc "Reject unrecognised paging modes and non-JSON POST bodies before dispatch.".
-spec valid_options(kind(), request(), item_mode(), [atom()]) -> boolean().
valid_options(Kind, Request, Mode, Keys) ->
    lists:member(Kind, [cursor, token, page_cursor, bidirectional, report]) andalso
        Keys -- [request, kind, items] =:= [] andalso
        lists:member(maps:get(mode, Request, parsed), [parsed, with_metadata]) andalso
        valid_descriptor(Mode) andalso
        case maps:get(body, Request, none) of
            none -> true;
            #{json := Map} -> is_map(Map);
            _ -> false
        end.

-doc "Resolve an optional item descriptor before the first HTTP request.".
-spec valid_descriptor(item_mode()) -> boolean().
valid_descriptor(parsed) ->
    true;
valid_descriptor(#{descriptor := Id} = Mode) when is_binary(Id) ->
    lists:member(maps:get(validation, Mode, tolerant), [tolerant, strict]) andalso
        case anthropic_schema:resolve(Id) of
            {ok, _} -> true;
            _ -> false
        end;
valid_descriptor(_) ->
    false.

-doc "Read an effective target, then dispatch without a separate transport or retry loop.".
-spec fetch(anthropic_client:client(), get_api_list_options()) ->
    {ok, page()} | {error, page_error()}.
fetch(Client, #{request := Request, kind := Kind, items := Mode}) ->
    case effective_target(Client, Request) of
        {ok, Target} ->
            case anthropic_client:request(Client, Request) of
                {ok, #{value := Payload, metadata := Meta}} ->
                    build(#{
                        client => Client,
                        request => Request,
                        kind => Kind,
                        item_mode => Mode,
                        payload => Payload,
                        metadata => Meta,
                        target => Target
                    });
                {error, client_closed} ->
                    page_error(client_closed);
                {error, Error} ->
                    page_error({dispatch, Error})
            end;
        {error, _} = Error ->
            Error
    end.

-doc "Use the same URL and ordered query policy as dispatch for direction and cycle checks.".
-spec effective_target(anthropic_client:client(), request()) ->
    {ok, binary()} | {error, page_error()}.
effective_target(Client, Request) ->
    Timeout = anthropic_client:request_total(Client, maps:get(timeout, Request, #{})),
    Deadline =
        erlang:monotonic_time(millisecond) +
            min(
                5000,
                case Timeout of
                    undefined -> 5000;
                    T -> T
                end
            ),
    case anthropic_client:snapshot(Client, Deadline) of
        {ok, Config} ->
            case anthropic_http:resolve_target(Config, Request) of
                {ok, Resolved} -> {ok, maps:get(path, Resolved)};
                {error, Error} -> page_error({dispatch, Error})
            end;
        {error, client_closed} ->
            page_error(client_closed);
        {error, Error} ->
            page_error({dispatch, Error})
    end.

-doc "Validate payload and item projections before publishing the page.".
-spec build(#{
    client := anthropic_client:client(),
    request := request(),
    kind := kind(),
    item_mode := item_mode(),
    payload := page_payload(),
    metadata := anthropic_http:metadata(),
    target := binary()
}) -> {ok, page()} | {error, page_error()}.
build(
    #{
        payload := #{<<"data">> := Data} = Payload,
        metadata := Meta,
        kind := Kind,
        target := Target,
        item_mode := Mode
    } = State
) when is_list(Data) ->
    case {continuation(Kind, Payload, Target), project_items(Mode, Data)} of
        {{ok, Info}, {ok, Values}} -> {ok, State#{items => Values, info => Info}};
        _ -> {error, {page_error, #{reason => invalid_page, metadata => Meta}}}
    end;
build(#{metadata := Meta}) ->
    {error, {page_error, #{reason => invalid_page, metadata => Meta}}}.

-doc "Keep parsed items or validate each item against its explicit descriptor.".
-spec project_items(item_mode(), [json:decode_value()]) -> {ok, [item()]} | invalid.
project_items(parsed, Items) ->
    {ok, Items};
project_items(#{descriptor := Id} = Mode, Items) ->
    project_models(Id, maps:with([validation], Mode), Items, []).

-doc "Collect item projections in their original page order.".
-spec project_models(
    anthropic_schema:descriptor_id(),
    anthropic_model:construct_options(),
    [json:decode_value()],
    [anthropic_model:model()]
) -> {ok, [anthropic_model:model()]} | invalid.
project_models(_, _, [], Acc) ->
    {ok, lists:reverse(Acc)};
project_models(Id, Opts, [Item | Rest], Acc) ->
    case anthropic_model:construct(Id, Item, Opts) of
        {ok, Value} -> project_models(Id, Opts, Rest, [Value | Acc]);
        {error, _} -> invalid
    end.

-doc "Extract the pinned continuation independently of has-more eligibility.".
-spec continuation(kind(), page_payload(), binary()) -> {ok, page_info() | none} | invalid.
continuation(Kind, Payload, Target) ->
    HasMore = maps:get(<<"has_more">>, Payload, null),
    case lists:member(HasMore, [true, false, null]) of
        false ->
            invalid;
        true ->
            {Field, Param} = cursor_keys(Kind, Target),
            case maps:get(Field, Payload, null) of
                null ->
                    {ok, none};
                <<>> ->
                    {ok, none};
                Cursor when is_binary(Cursor) ->
                    {ok, #{query => [#{name => Param, value => Cursor}]}};
                _ ->
                    invalid
            end
    end.

-doc "Select the field and query parameter for each pinned policy.".
-spec cursor_keys(kind(), binary()) -> {<<_:56, _:_*8>>, <<_:32, _:_*8>>}.
cursor_keys(cursor, Target) ->
    Params =
        case uri_string:parse(Target) of
            #{query := Query} ->
                case uri_string:dissect_query(Query) of
                    Pairs when is_list(Pairs) -> Pairs;
                    _ -> []
                end;
            _ ->
                []
        end,
    HasBefore = lists:any(
        fun
            ({<<"before_id">>, Value}) when is_binary(Value), Value =/= <<>> -> true;
            (_) -> false
        end,
        Params
    ),
    case HasBefore of
        true -> {<<"first_id">>, <<"before_id">>};
        false -> {<<"last_id">>, <<"after_id">>}
    end;
cursor_keys(token, _) ->
    {<<"next_page">>, <<"page_token">>};
cursor_keys(_, _) ->
    {<<"next_page">>, <<"page">>}.

-doc "Return this page's already observed items without fetching.".
-spec items(page()) -> [item()].
items(#{items := Items}) -> Items.

-doc "Return observed response metadata even after the Client closes.".
-spec metadata(page()) -> anthropic_http:metadata().
metadata(#{metadata := Metadata}) -> Metadata.

-doc "Apply the pinned policy's traversal predicate without I/O.".
-spec has_next_page(page()) -> boolean().
has_next_page(#{info := none}) ->
    false;
has_next_page(#{kind := token, items := []}) ->
    false;
has_next_page(#{kind := Kind, payload := #{<<"has_more">> := false}}) ->
    not lists:member(Kind, [cursor, token, report]);
has_next_page(_) ->
    true.

-doc "Return continuation information even when traversal is stopped by has_more.".
-spec next_page_info(page()) -> {ok, page_info()} | none.
next_page_info(#{info := none}) -> none;
next_page_info(#{info := Info}) -> {ok, Info}.

-doc "Fetch one next page explicitly; terminal returns eos without asking the Client.".
-spec next(page()) -> {ok, page()} | eos | {error, page_error()}.
next(Page) ->
    case next_options(Page) of
        {ok, Options, _} -> fetch(maps:get(client, Page), Options);
        Error -> Error
    end.

-doc "Construct a new immutable request and check for self-cycles before dispatch.".
-spec next_options(page()) -> {ok, get_api_list_options(), binary()} | eos | {error, page_error()}.
next_options(
    #{client := Client, request := Request, kind := Kind, item_mode := Mode, target := Current} =
        Page
) ->
    case has_next_page(Page) of
        false ->
            eos;
        true ->
            {ok, Info} = next_page_info(Page),
            Headers = [
                Header
             || #{name := Name} = Header <- maps:get(headers, Request, []),
                string:lowercase(Name) =/= <<"x-stainless-raw-response">>
            ],
            case merge_info(Request#{headers => Headers}, Info) of
                {ok, New} ->
                    case effective_target(Client, New) of
                        {ok, Target} ->
                            Candidate = Page#{request := New},
                            case fingerprint(Page, Current) =:= fingerprint(Candidate, Target) of
                                true ->
                                    page_error(cycle);
                                false ->
                                    {ok, #{request => New, kind => Kind, items => Mode}, Target}
                            end;
                        {error, _} = Error ->
                            Error
                    end;
                invalid ->
                    page_error(invalid_continuation)
            end
    end.

-doc "Apply the donor's query, URL or shallow JSON continuation to immutable Anthropic options.".
-spec merge_info(request(), page_info()) -> {ok, request()} | invalid.
merge_info(Request, #{query := Entries}) ->
    Names = [Name || #{name := Name} <- Entries],
    {ok, Request#{query => without_query_keys(Request, Names) ++ Entries}};
merge_info(Request, #{url := Url}) ->
    case uri_string:parse(Url) of
        #{query := Query} = Parsed ->
            case uri_string:dissect_query(Query) of
                Pairs when is_list(Pairs) ->
                    Names = [Name || {Name, _} <- Pairs],
                    Entries = [
                        #{name => Name, value => continuation_query_value(Value)}
                     || {Name, Value} <- Pairs
                    ],
                    case uri_string:recompose(maps:remove(query, Parsed)) of
                        Path when is_binary(Path) ->
                            {ok, Request#{
                                path := Path, query => without_query_keys(Request, Names) ++ Entries
                            }};
                        _ ->
                            invalid
                    end;
                _ ->
                    invalid
            end;
        Parsed when is_map(Parsed) ->
            {ok, Request#{path := Url}};
        _ ->
            invalid
    end;
merge_info(Request, #{json := Fields}) ->
    case maps:get(body, Request, none) of
        none ->
            {ok, Request#{body => #{json => Fields}}};
        #{json := Previous} when is_map(Previous) ->
            {ok, Request#{body => #{json => maps:merge(Previous, Fields)}}};
        _ ->
            invalid
    end.

-doc "Keep inherited ordered query entries whose names are absent from this continuation.".
-spec without_query_keys(request(), [binary()]) -> query().
without_query_keys(Request, Names) ->
    [
        Entry
     || #{name := Name} = Entry <- maps:get(query, Request, []), not lists:member(Name, Names)
    ].

-doc "Represent a URL query flag as an explicit empty value in ordered request options.".
-spec continuation_query_value(binary() | true) -> binary().
continuation_query_value(true) -> <<>>;
continuation_query_value(Value) -> Value.

-doc "Fold the first and subsequent pages within explicit finite limits, detecting repeated cursors.".
-spec fold_pages(page(), fold_input(A), fold_options()) -> {ok, A} | {error, fold_error(A)}.
fold_pages(Page, #{acc := Acc} = Fold, Opts) ->
    Pages = maps:get(max_pages, Opts, 1000),
    Items = maps:get(max_items, Opts, 100000),
    State = #{pages => 0, items => 0, max_pages => Pages, max_items => Items, visited => #{}},
    case
        is_integer(Pages) andalso Pages >= 1 andalso Pages =< 4294967295 andalso
            is_integer(Items) andalso Items >= 1 andalso Items =< 4294967295 andalso
            maps:keys(Opts) -- [max_pages, max_items] =:= []
    of
        true -> fold_page(Page, Fold, State);
        false -> fold_error(invalid_page, Acc, State)
    end.

-doc "Check item bounds before invoking the callback for a page.".
-spec fold_page(page(), fold_input(A), fold_state()) -> {ok, A} | {error, fold_error(A)}.
fold_page(
    #{target := Target} = Page,
    #{'fun' := Fun, acc := Acc} = Fold,
    #{pages := Pages, items := Items, max_items := Limit, visited := Visited} = State
) ->
    Count = Items + length(items(Page)),
    case Count =< Limit of
        false ->
            fold_error(item_limit, Acc, State);
        true ->
            Next = State#{
                pages := Pages + 1,
                items := Count,
                visited := Visited#{fingerprint(Page, Target) => true}
            },
            case invoke(Fun, Page, Acc) of
                {halt, Value} ->
                    {ok, Value};
                {cont, Value} ->
                    fold_next(Page, Fold#{acc := Value}, Next);
                failed ->
                    {error,
                        {page_fold_error, #{
                            reason => callback_failed,
                            pages => Pages,
                            items => Items,
                            acc => Acc
                        }}}
            end
    end.

-doc "Call the user fold once, sanitizing exceptions to a callback outcome.".
-spec invoke(fun((page(), A) -> {cont, A} | {halt, A}), page(), A) ->
    {cont, A} | {halt, A} | failed.
invoke(Fun, Page, Acc) ->
    try Fun(Page, Acc) of
        {Tag, _} = Result when Tag =:= cont; Tag =:= halt -> Result;
        _ -> failed
    catch
        _:_ -> failed
    end.

-doc "Stop at terminal, limit or previously visited continuation before fetching.".
-spec fold_next(page(), fold_input(A), fold_state()) -> {ok, A} | {error, fold_error(A)}.
fold_next(
    Page, #{acc := Acc} = Fold, #{pages := Pages, max_pages := Max, visited := Visited} = State
) ->
    case has_next_page(Page) of
        false ->
            {ok, Acc};
        true when Pages =:= Max -> fold_error(page_limit, Acc, State);
        true ->
            case next_options(Page) of
                {ok, #{request := Request} = Options, Target} ->
                    case maps:is_key(fingerprint(Page#{request := Request}, Target), Visited) of
                        true ->
                            fold_error(cycle, Acc, State);
                        false ->
                            case fetch(maps:get(client, Page), Options) of
                                {ok, Next} -> fold_page(Next, Fold, State);
                                {error, Error} -> fold_dispatch_error(Error, Acc, State)
                            end
                    end;
                {error, Error} ->
                    fold_dispatch_error(Error, Acc, State)
            end
    end.

-doc "Hash the effective target and immutable method/body without storing credentials.".
-spec fingerprint(page(), binary()) -> binary().
fingerprint(#{request := #{method := Method} = Request}, Target) ->
    crypto:hash(
        sha256, term_to_binary({Method, Target, maps:get(body, Request, none)}, [deterministic])
    ).

-doc "Wrap a page failure without losing accumulated item and page counts.".
-spec fold_error(invalid_page | page_limit | item_limit | cycle, A, fold_state()) ->
    {error, fold_error(A)}.
fold_error(Reason, Acc, State) ->
    {error, Error} = page_error(Reason),
    fold_dispatch_error(Error, Acc, State).

-doc "Preserve a dispatch error and the accumulated partial fold result.".
-spec fold_dispatch_error(page_error(), A, fold_state()) -> {error, fold_error(A)}.
fold_dispatch_error(Error, Acc, #{pages := Pages, items := Items}) ->
    {error, {page_fold_error, #{reason => Error, pages => Pages, items => Items, acc => Acc}}}.

-doc "Return a tagged paging error containing no Client state.".
-spec page_error(
    invalid_page
    | invalid_continuation
    | cycle
    | client_closed
    | {dispatch, term()}
    | page_limit
    | item_limit
) ->
    {error, page_error()}.
page_error(Reason) -> {error, {page_error, #{reason => Reason}}}.
