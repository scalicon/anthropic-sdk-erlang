# Quickstart

Send your first request to Claude from an Erlang project and print the answer.

## Before you begin

Use Erlang/OTP 27 or later and rebar3. Sign in to [Claude Console](https://platform.claude.com/), select a workspace with Messages access, and create an API key.

```sh
export ANTHROPIC_API_KEY="your-api-key"
```

This SDK reads the environment variable directly. For other credential sources, see [Connect to the API](authentication.md).

## Install the SDK

Add the dependency to your project's `rebar.config`. These instructions apply once the Hex package is published.

```erlang
{deps, [
    {anthropic, {pkg, anthropic_sdk_erlang}}
]}.
```

The Hex package name is `anthropic_sdk_erlang` and the OTP application name is `anthropic`. Installation from Hex has not been verified before publication.

## Setup

In an OTP application, add `anthropic` to the existing `applications` list in `src/your_app.app.src`. This starts it with your application dependencies. For interactive use, start it once in the Erlang shell:

```erlang
{ok, _} = application:ensure_all_started(anthropic).
```

## Create your code

Add `src/quickstart.erl` to your Erlang project:

```erlang
-module(quickstart).
-export([run/0]).

run() ->
    {ok, Client} = anthropic_client:new(#{
        api_key => os:getenv("ANTHROPIC_API_KEY") % Default; this option can be omitted.
    }),
    {ok, Message} = anthropic_client_messages:create(Client, #{
        model => <<"claude-opus-5-5">>,
        max_tokens => 1000,
        messages => [#{
            role => <<"user">>,
            content => <<"What should I search for to find the latest developments in renewable energy?">>
        }]
    }),
    lists:foreach(
        fun
            (#{<<"type">> := <<"text">>, <<"text">> := Text}) ->
                io:format("~ts~n", [Text]);
            (_) ->
                ok
        end,
        maps:get(<<"content">>, Message)
    ),
    ok = anthropic_client:close(Client).
```

In production, handle errors and close the Client on failure as well. See [Client lifecycle](../reference/client.md#client-lifetime-and-extensions).

## Run your code

From your project root, run:

```sh
rebar3 shell
```

After the interactive Setup step, run:

```erlang
quickstart:run().
```

Output from one run:

```text
Here are search terms and sources that will surface current renewable energy news.

## Search Terms

**Broad:**
- "renewable energy news [current year]"
- "clean energy breakthroughs"
- "energy transition latest"

**By technology:**
- "perovskite solar cells efficiency record"
- "offshore wind projects" / "floating offshore wind"
- "grid-scale battery storage"
- "green hydrogen production"
- "geothermal energy" / "enhanced geothermal systems"
- "solid-state batteries"
- "small modular reactors" (if you count nuclear as clean energy)

**Policy and markets:**
- "renewable energy policy [your country]"
- "clean energy investment trends"
- "IEA renewables report"

## Reliable Sources

- **International Energy Agency (IEA):** annual renewables reports and forecasts
- **IRENA (International Renewable Energy Agency):** global capacity and cost data
- **BloombergNEF:** market analysis (some content is paywalled)
- **Canary Media, Electrek, CleanTechnica:** daily clean energy news
- **U.S. Department of Energy / NREL:** research and data
- **Carbon Brief:** climate and energy analysis

## Search Tips

- **Filter by date:** In Google, use *Tools \x{2192} Any time \x{2192} Past month* to see only recent results.
- **Set up Google Alerts** for terms like "renewable energy breakthrough" to get updates by email.
- **Use Google Scholar** for peer-reviewed research.
- **Check Reddit** (r/RenewableEnergy, r/energy) for community discussion.

Is there a particular technology or region you're most interested in? I can suggest more targeted searches.
```

## Next steps

- [Using the Messages API](../building-with-claude/messages.md) for multi-turn conversations and content blocks.
- [Stop reasons](../building-with-claude/stop-reasons.md) for deciding what to do with a response.
- [Features overview](../building-with-claude/overview.md) for tools, streaming, and other capabilities.

## Related documentation

- [Get started with Claude](https://platform.claude.com/docs/en/get-started)
- [Client configuration and lifecycle](../reference/client.md)
- [Erlang examples](../../examples/README.md)
