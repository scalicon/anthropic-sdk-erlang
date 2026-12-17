# Images and vision

Add an image block to user message content. The [images example](../../examples/README.md#imageserl) sends a PNG with Messages. For inline images, use an explicit file or bytes source, or a ready base64 binary. Match the media type to the image. A binary is never guessed to be a path. See [inline sources](files-api.md#inline-base64-sources) for preprocessing and limits.

Prepare images within the selected model's supported formats and size limits. The upstream guide also covers URL and service file sources where supported. If an answer includes image coordinates, interpret them in the image's coordinate space as described by the service. Inspect the final content rather than assuming the response always starts with a text block.

## Send the source and read the answer

`vision_guide:run(Client)` uses the official example image by URL. To pass a local copy instead, download that JPEG and call `vision_guide:from_file(Client, <<"vision-example.jpg">>)`.

```sh
curl -fsSLo vision-example.jpg https://platform.claude.com/docs/images/vision-example.jpg
```

`from_file_id/2` takes the ID returned by a JPEG upload to your workspace. See [Files API](files-api.md) for upload and deletion. To compare two JPEGs already on disk, call `vision_guide:compare(Client, <<"before.jpg">>, <<"after.jpg">>)`. Match the declared media type to the files you supply.

Add `src/vision_guide.erl` to your project. Pass an open Client. Its caller closes the Client when finished.

```erlang
-module(vision_guide).
-export([run/1, from_file/2, from_file_id/2, compare/3]).

run(Client) ->
    Url = <<"https://platform.claude.com/docs/images/vision-example.jpg">>,
    describe(Client, [#{type => <<"url">>, url => Url}]).

from_file(Client, Path) ->
    describe(Client, [#{type => <<"base64">>, media_type => <<"image/jpeg">>, data => #{file => Path}}]).

from_file_id(Client, FileId) ->
    describe(Client, [#{type => <<"file">>, file_id => FileId}]).

compare(Client, FirstPath, SecondPath) ->
    Sources = [#{type => <<"base64">>, media_type => <<"image/jpeg">>, data => #{file => Path}}
               || Path <- [FirstPath, SecondPath]],
    describe(Client, Sources).

describe(Client, Sources) ->
    Images = [#{type => <<"image">>, source => Source} || Source <- Sources],
    Question = case Images of
        [_] -> <<"Describe this image.">>;
        [_, _] -> <<"Compare these images.">>
    end,
    {ok, #{<<"content">> := Blocks}} = anthropic_client_messages:create(Client, #{
        model => <<"claude-opus-5-5">>, max_tokens => 1024,
        messages => [#{role => <<"user">>, content =>
            Images ++ [#{type => <<"text">>, text => Question}]}]
    }),
    [Text || #{<<"type">> := <<"text">>, <<"text">> := Text} <- Blocks].
```

## Related documentation

- [Images and vision (Claude documentation)](https://platform.claude.com/docs/en/build-with-claude/vision)
- [Erlang documentation index](../README.md)
- [Multipart requests](../reference/multipart.md)
