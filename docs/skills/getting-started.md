# Skills quickstart

The upstream quickstart uses the built-in PowerPoint skill to create a five-slide presentation about renewable energy and download the result. Use a Client authorized for Skills, code execution and Files in the same workspace. Select a model eligible for this combination.



## Save the generated presentation

Run with a model and workspace enabled for built-in Skills, code execution and Files. Use a new local destination. The example looks up metadata for IDs from successful code execution blocks. It downloads only a unique downloadable .pptx candidate. If several files match, select one explicitly after inspecting their metadata. The application can release a generated service file it owns through Files delete.

Add `src/skill_artifact_guide.erl` to your application. Its caller owns the Client.

```erlang
-module(skill_artifact_guide).
-export([run/3]).

run(Client, Model, Destination) ->
    {ok, #{<<"data">> := Skills}} = anthropic_client_skills:list(Client, #{source => <<"anthropic">>}),
    [_ | _] = [Id || #{<<"id">> := <<"pptx">> = Id} <- Skills],
    case anthropic_client_messages:create(Client, #{
        model => Model, max_tokens => 16000,
        container => #{skills => [#{type => <<"anthropic">>, skill_id => <<"pptx">>, version => <<"latest">>}]},
        tools => [#{type => <<"code_execution_20260521">>, name => <<"code_execution">>}],
        messages => [#{role => <<"user">>, content => <<"Create a presentation about renewable energy with 5 slides">>}]
    }) of
        {ok, #{<<"stop_reason">> := <<"end_turn">>, <<"content">> := Content}} ->
            save_artifact(Client, Content, Destination);
        {ok, #{<<"stop_reason">> := Stop}} -> {error, {incomplete_presentation, Stop}};
        {error, _} = Error -> Error
    end.

save_artifact(Client, Content, Destination) ->
    FileIds = [
        FileId ||
        #{<<"type">> := <<"bash_code_execution_tool_result">>,
          <<"content">> := #{<<"type">> := <<"bash_code_execution_result">>,
                             <<"content">> := Files}} <- Content,
        #{<<"file_id">> := FileId} <- Files
    ],
    case presentation_id(Client, lists:usort(FileIds), []) of
        {ok, Id} ->
            case anthropic_client_files:download(Client, #{file_id => Id}) of
                {ok, Bytes} -> file:write_file(Destination, Bytes, [exclusive]);
                {error, _} = Error -> Error
            end;
        {error, _} = Error -> Error
    end.

presentation_id(_Client, [], [Id]) -> {ok, Id};
presentation_id(_Client, [], []) -> {error, no_downloadable_presentation};
presentation_id(_Client, [], Matches) -> {error, {ambiguous_presentations, Matches}};
presentation_id(Client, [Id | Rest], Matches) ->
    case anthropic_client_files:retrieve_metadata(Client, #{file_id => Id}) of
        {ok, #{<<"filename">> := Filename, <<"downloadable">> := true}} ->
            case string:lowercase(filename:extension(Filename)) of
                <<".pptx">> -> presentation_id(Client, Rest, [Id | Matches]);
                _ -> presentation_id(Client, Rest, Matches)
            end;
        {ok, _} -> presentation_id(Client, Rest, Matches);
        {error, _} = Error -> Error
    end.
```

## Related documentation

- [Quickstart (Claude documentation)](https://platform.claude.com/docs/en/agents-and-tools/agent-skills/quickstart)
- [Erlang documentation index](../README.md)
- [Files and upload ownership](../working-with-files/files-api.md)
