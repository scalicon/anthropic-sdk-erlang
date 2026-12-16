%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(anthropic_inventory_tests).

-moduledoc "Offline regressions for the supported declaration grammar and catalog validation.".

-export([run/0, reference/1]).

-doc "Check signatures, unsupported syntax, bindings, reference closure and output boundaries.".
-spec run() -> ok.
run() ->
    lexical_boundaries(),
    provider_edges(),
    File = <<"fixture.py">>,
    Source = <<
        "class Messages:\n"
        "    @overload\n"
        "    def list(self, limit: int = 1) -> Page:\n"
        "        ...\n"
        "class AsyncMessages:\n"
        "    def list(\n"
        "        self, limit: int = 1,\n"
        "    ) -> AsyncPage:\n"
        "        return self._get_api_list(path_template('/v1/messages/{id}', id=limit))\n"
    >>,
    [Sync, Async] = anthropic_python_surface:declarations(File, Source),
    #{<<"overload">> := true} = Sync,
    #{<<"async_def">> := false, <<"class">> := <<"AsyncMessages">>} = Async,
    [#{<<"destination">> := <<"/v1/messages/{id}">>}] = anthropic_python_surface:routes(
        File, Source
    ),
    [#{<<"destination">> := <<"/v1/messages">>}] = anthropic_python_surface:routes(
        File, <<"return partial(self._post, '/v1/messages')">>
    ),
    fails(fun() ->
        anthropic_python_surface:declarations(File, <<"class M:\n    def incomplete(:\n">>)
    end),
    fails(fun() ->
        anthropic_python_surface:routes(File, <<"return self._get(dynamic())">>)
    end),
    fails(fun() ->
        anthropic_python_surface:routes(File, <<"return self._get(path_template(dynamic()))">>)
    end),
    [#{<<"name">> := <<"parse">>}] = anthropic_python_surface:wrappers(
        File,
        <<"class MessagesWithRawResponse:\n    def __init__(self, messages):\n        self.parse = to_raw_response_wrapper(messages.parse)\n">>
    ),
    fails(fun() ->
        anthropic_python_surface:wrappers(
            File,
            <<"class MessagesWithRawResponse:\n    def __init__(self, messages):\n        self.parse = to_raw_response_wrapper(messages.create)\n">>
        )
    end),
    #{<<"line">> := 2} = anthropic_python_surface:alias(
        File,
        <<"# model\nMessageCreateParams = Union[MessageCreateParamsNonStreaming, MessageCreateParamsStreaming]\n">>
    ),
    fails(fun() ->
        anthropic_python_surface:alias(File, <<"MessageCreateParams = Other">>)
    end),
    Ref = #{<<"$ref">> => <<"#/models/Thing">>},
    [<<"#/models/Thing">>] = anthropic_inventory:refs(
        #{<<"models">> => #{<<"Thing">> => Ref}}, Ref
    ),
    fails(fun() ->
        anthropic_inventory:refs(#{}, Ref)
    end),
    fails(fun() ->
        anthropic_inventory:write_outputs("_checkout/../outside", [])
    end),
    fails(fun() ->
        anthropic_inventory:write_outputs("outside", [])
    end),
    io:put_chars("inventory regressions passed\n").

-doc "Verify the pinned catalog against the checked-in manual mappings.".
-spec reference(file:filename()) -> ok.
reference(Root) ->
    Catalog = anthropic_inventory:catalog(Root),
    #{<<"format_version">> := 1, <<"entries">> := Entries} = anthropic_inventory:read_json(
        "tools/mappings.json"
    ),
    #{<<"missing">> := [], <<"stale">> := [], <<"invalid">> := [], <<"duplicate">> := []} =
        anthropic_reference:audit(Catalog, Entries, "."),
    io:put_chars("Pinned reference inventory and mappings passed\n").

-spec lexical_boundaries() -> ok.
lexical_boundaries() ->
    File = <<"lexical.py">>,
    Source = <<
        "DOC = \"\"\"\nclass Fake:\n    def bogus(self) -> X:\n        pass\n\"\"\"\n"
        "class Real:\n"
        "    def actual(\n"
        "        self, marker = \"# self._get('/default')\", # self._get('/comment')\n"
        "    ): # end\n"
        "        \"\"\"self._get('/docstring')\"\"\"\n"
        "        text = 'escaped\\'quote # self._get(\"/string\")'\n"
        "        return self._get( # self._get('/argument-comment')\n"
        "            '/v1/real#fragment')\n"
    >>,
    [
        #{
            <<"class">> := <<"Real">>,
            <<"name">> := <<"actual">>,
            <<"line">> := 7,
            <<"signature">> := Signature
        }
    ] = anthropic_python_surface:declarations(File, Source),
    {_, _} = binary:match(Signature, <<"\"# self._get('/default')\"">>),
    nomatch = binary:match(Signature, <<"/comment">>),
    [#{<<"destination">> := <<"/v1/real#fragment">>}] = anthropic_python_surface:routes(
        File, Source
    ),
    [] = anthropic_python_surface:routes(File, <<"# self._post('/phantom')\n">>),
    fails(fun() ->
        anthropic_python_surface:declarations(File, <<"x = \"\"\"open\n">>)
    end).

-spec provider_edges() -> ok.
provider_edges() ->
    Prefix = <<"src/anthropic/lib/bedrock/">>,
    Client = <<Prefix/binary, "_client.py">>,
    Beta = <<Prefix/binary, "_beta.py">>,
    Messages = <<Prefix/binary, "_beta_messages.py">>,
    Fixture = #{
        Client => provider_fixture(client),
        Beta => provider_fixture(beta),
        Messages => provider_fixture(messages)
    },
    6 = length(anthropic_inventory:provider(<<"bedrock">>, Fixture)),
    Unknown = binary:replace(
        maps:get(Messages, Fixture), <<"to_raw_response_wrapper">>, <<"make_unknown_wrapper">>
    ),
    fails(fun() ->
        anthropic_inventory:provider(<<"bedrock">>, Fixture#{Messages := Unknown})
    end),
    Missing = binary:replace(
        maps:get(Messages, Fixture),
        <<"        self.parse = to_raw_response_wrapper(messages.parse)\n">>,
        <<>>
    ),
    fails(fun() ->
        anthropic_inventory:provider(<<"bedrock">>, Fixture#{Messages := Missing})
    end),
    %% Exact membership catches a replacement even when the total count is unchanged.
    Extra = binary:replace(
        maps:get(Messages, Fixture),
        <<"self.parse = to_raw_response_wrapper(messages.parse)">>,
        <<"self.list = to_raw_response_wrapper(messages.list)">>
    ),
    fails(fun() ->
        anthropic_inventory:provider(<<"bedrock">>, Fixture#{Messages := Extra})
    end),
    WrongTarget = binary:replace(
        maps:get(Beta, Fixture),
        <<"return MessagesWithRawResponse(self._beta.messages)">>,
        <<"return Other(self._beta.messages) # return MessagesWithRawResponse(self._beta.messages)">>
    ),
    fails(fun() ->
        anthropic_inventory:provider(<<"bedrock">>, Fixture#{Beta := WrongTarget})
    end),
    WrongArgument = binary:replace(
        maps:get(Messages, Fixture),
        <<"return MessagesWithStreamingResponse(self)">>,
        <<"return MessagesWithStreamingResponse(other)">>
    ),
    fails(fun() ->
        anthropic_inventory:provider(<<"bedrock">>, Fixture#{Messages := WrongArgument})
    end),
    MissingProperty = binary:replace(
        maps:get(Messages, Fixture),
        <<"    @cached_property\n    def with_raw_response">>,
        <<"    def with_raw_response">>
    ),
    fails(fun() ->
        anthropic_inventory:provider(<<"bedrock">>, Fixture#{Messages := MissingProperty})
    end),
    WrongClient = binary:replace(
        maps:get(Client, Fixture), <<"self.beta = Beta(self)">>, <<"self.beta = AsyncBeta(self)">>
    ),
    fails(fun() ->
        anthropic_inventory:provider(<<"bedrock">>, Fixture#{Client := WrongClient})
    end),
    Stable = binary:replace(
        provider_fixture(messages),
        <<"self.parse = to_raw_response_wrapper(messages.parse)">>,
        <<"self.count_tokens = to_raw_response_wrapper(messages.count_tokens)">>
    ),
    fails(fun() ->
        anthropic_inventory:selected_wrappers(<<"messages.py">>, Stable, stable)
    end).

-spec provider_fixture(client | beta | messages) -> binary().
provider_fixture(Role) ->
    iolist_to_binary([fixture_classes(Role, Flavor) || Flavor <- [<<>>, <<"Async">>]]).

-spec fixture_classes(client | beta | messages, binary()) -> iodata().
fixture_classes(client, Flavor) ->
    [
        "class ",
        Flavor,
        "AnthropicBedrock:\n    def __init__(self):\n        self.beta = ",
        Flavor,
        "Beta(self)\n"
    ];
fixture_classes(Role, Flavor) ->
    Root =
        case Role of
            beta -> "Beta";
            messages -> "Messages"
        end,
    Name = [Flavor, Root],
    Modes = [
        {"WithRawResponse", "with_raw_response", "raw"},
        {"WithStreamingResponse", "with_streaming_response", "streamed"}
    ],
    [
        "class ",
        Name,
        ":\n",
        case Role of
            beta -> property("messages", [Flavor, "Messages(self._client)"]);
            messages -> []
        end,
        [property(Property, [Name, Suffix, "(self)"]) || {Suffix, Property, _} <- Modes],
        [fixture_wrapper(Role, Flavor, Mode) || Mode <- Modes]
    ].

-spec fixture_wrapper(beta | messages, binary(), {string(), string(), string()}) -> iodata().
fixture_wrapper(beta, Flavor, {Suffix, _, _}) ->
    [
        "class ",
        Flavor,
        "Beta",
        Suffix,
        ":\n    def __init__(self, beta):\n        self._beta = beta\n",
        property("messages", [Flavor, "Messages", Suffix, "(self._beta.messages)"])
    ];
fixture_wrapper(messages, Flavor, {Suffix, _, Mode}) ->
    Async =
        case Flavor of
            <<>> -> "";
            _ -> "async_"
        end,
    Names =
        case Mode of
            "raw" -> ["create", "parse"];
            _ -> ["create"]
        end,
    [
        "class ",
        Flavor,
        "Messages",
        Suffix,
        ":\n    def __init__(self, messages):\n",
        [
            ["        self.", N, " = ", Async, "to_", Mode, "_response_wrapper(messages.", N, ")\n"]
         || N <- Names
        ]
    ].

-spec property(string(), iodata()) -> iodata().
property(Name, Value) ->
    ["    @cached_property\n    def ", Name, "(self):\n        return ", Value, "\n"].

-spec fails(fun(() -> term())) -> ok.
fails(Fun) ->
    try Fun() of
        _ -> error(expected_diagnostic)
    catch
        throw:{diagnostic, _} -> ok;
        error:{badmatch, false} -> ok
    end.
