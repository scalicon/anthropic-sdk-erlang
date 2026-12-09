%% Copyright (c) 2026 Scalicon Inc.
%% SPDX-License-Identifier: MIT

-module(anthropic_https_server).
-behaviour(httpd).

-export([start/2, start/3, stop/1, requests/1, record_request/1]).
-export([do/1, store/2]).

-include_lib("inets/include/httpd.hrl").

start(DataDir, Response) ->
    start(DataDir, ?MODULE, [{response, Response}]).

%% Starts an httpd on 127.0.0.1 over TLS with `cert.pem` of DataDir, or the
%% `certfile` of Props, whose only module is Module. The other Props go to
%% httpd as they are, for Module to read with httpd_util:lookup/2, along with
%% the `requests` table that record_request/1 fills; Module must accept both
%% in its store/2.
start(DataDir, Module, Props) ->
    Root = filename:absname(DataDir),
    CertFile = proplists:get_value(certfile, Props, "cert.pem"),
    %% Owned by the calling test process, so it goes away with it.
    Requests = ets:new(requests, [ordered_set, public]),
    {ok, Pid} = inets:start(httpd, [
        {server_name, "localhost"},
        {server_root, Root},
        {document_root, Root},
        {bind_address, {127, 0, 0, 1}},
        {port, 0},
        {keep_alive, false},
        {modules, [Module]},
        {socket_type,
            {ssl, [
                {certfile, filename:join(Root, CertFile)},
                {keyfile, filename:join(Root, "key.pem")}
            ]}},
        {requests, Requests}
        | proplists:delete(certfile, Props)
    ]),
    [{port, Port}] = httpd:info(Pid, [port]),
    {ok, Pid, Port}.

stop(Pid) ->
    inets:stop(httpd, Pid).

%% Requests the server has received, oldest first, each
%% #{method, uri, headers, body}: `method` and `uri` are strings, `headers` is
%% a list of {LowercaseName, Value}, `body` is a binary.
requests(Pid) ->
    [{requests, Table}] = httpd:info(Pid, [requests]),
    [Request || {_, Request} <- ets:tab2list(Table)].

%% httpd callback for the `response` option given to start/2. Response is a
%% 3-tuple {Code, Head, Body}:
%%   Code - HTTP status code, e.g. 200 or 401;
%%   Head - httpd header list, e.g. [{content_type, "application/json"},
%%          {"request-id", "req_..."}]; do/1 adds `code` and `content_length`;
%%   Body - response body, a binary or an iolist.
%% Response may also be a non-empty list of them: the Nth request gets the Nth
%% one, and the last one answers every request after that.
store({response, {_, _, _} = Response}, _) ->
    {ok, {response, [Response]}};
store({response, [_ | _] = Responses}, _) ->
    {ok, {response, Responses}};
store({requests, Table}, _) ->
    {ok, {requests, Table}}.

%% The published httpd callback also supports a legacy property-list input.
%% That form supplies no request socket or config database for this fixture.
do(Props) when is_list(Props) ->
    {proceed, proplists:get_value(data, Props, [])};
do(#mod{config_db = ConfigDB, data = Data} = Mod) ->
    case {proplists:get_value(status, Data), proplists:get_value(response, Data)} of
        {undefined, undefined} ->
            Seen = record_request(Mod),
            Responses = httpd_util:lookup(ConfigDB, response),
            {Code, Head, Body} = lists:nth(min(Seen, length(Responses)), Responses),
            Length = integer_to_list(iolist_size(Body)),
            {proceed, [
                {response, {response, [{code, Code}, {content_length, Length} | Head], Body}} | Data
            ]};
        _ ->
            {proceed, Data}
    end.

%% Keeps the request in the `requests` table and returns how many there are. The `config_db` of httpd is
%% protected, so a handler cannot write to it.
record_request(#mod{
    config_db = ConfigDB,
    method = Method,
    request_uri = Uri,
    parsed_header = Headers,
    entity_body = Body
}) ->
    Request = #{
        method => Method,
        uri => Uri,
        headers => [{string:lowercase(Name), Value} || {Name, Value} <- Headers],
        body => iolist_to_binary(Body)
    },
    Table = httpd_util:lookup(ConfigDB, requests),
    ets:insert(Table, {erlang:unique_integer([monotonic]), Request}),
    ets:info(Table, size).
