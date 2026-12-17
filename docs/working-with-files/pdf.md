# PDF support

Send a PDF document block in user message content to a model that supports PDF. The SDK's [inline source limits](files-api.md#inline-base64-sources) apply to explicit file or bytes sources. The service has additional limits and can reject the document.



For a large PDF, check the service file and page limits, and send only the relevant pages where practical. Use a media type of `application/pdf`; image blocks use separate MIME types. For downloadable or reusable service files, follow Files API eligibility and ownership rules rather than assuming every upload is downloadable.

## Send the source and read the answer

`pdf_guide:run(Client)` summarizes the official example PDF by URL. To work with a local document, save a PDF as `report.pdf` and call `pdf_guide:from_file(Client, <<"report.pdf">>)`. When you already uploaded the document, call `from_file_id/2` with its ID. See [Files API](files-api.md) for ownership and deletion.

Add `src/pdf_guide.erl` to your project. Pass an open Client. Its caller closes the Client when finished.

```erlang
-module(pdf_guide).
-export([run/1, from_file/2, from_file_id/2]).

run(Client) ->
    Url = <<"https://assets.anthropic.com/m/1cd9d098ac3e6467/original/"
            "Claude-3-Model-Card-October-Addendum.pdf">>,
    summarize(Client, #{type => <<"url">>, url => Url}).

from_file(Client, Path) ->
    summarize(Client, #{type => <<"base64">>, media_type => <<"application/pdf">>,
                        data => #{file => Path}}).

from_file_id(Client, FileId) ->
    summarize(Client, #{type => <<"file">>, file_id => FileId}).

summarize(Client, Source) ->
    Document = #{type => <<"document">>, source => Source},
    {ok, #{<<"content">> := Blocks}} = anthropic_client_messages:create(Client, #{
        model => <<"claude-opus-5-5">>, max_tokens => 1024,
        messages => [#{role => <<"user">>, content => [
            Document, #{type => <<"text">>, text => <<"Please summarize this document.">>}
        ]}]
    }),
    [Text || #{<<"type">> := <<"text">>, <<"text">> := Text} <- Blocks].
```

## Related documentation

- [PDF support (Claude documentation)](https://platform.claude.com/docs/en/build-with-claude/pdf-support)
- [Erlang documentation index](../README.md)
- [Multipart requests](../reference/multipart.md)
