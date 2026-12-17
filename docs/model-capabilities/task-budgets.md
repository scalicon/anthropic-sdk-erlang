# Task budgets

A task budget is a service-side constraint for a model's work. `max_tokens`, the manual thinking budget and the SDK's HTTP timeout stay separate. The pinned beta schema places `task_budget` under `output_config`, with `type = "tokens"`, a required integer `total` and optional `remaining`. The Erlang typed Messages `output_config` exposes effort and format. The current typed beta output_config has no task_budget entry. The example uses explicit wire extras. Refer to the current service guide for model and beta prerequisites.

## Send the service budget

Use a model eligible for task budgets. This passes the pinned wire fields through request extras, which replace the entire output_config value. The service budget is advisory. It does not replace max_tokens or timeouts.

Add `src/task_budget_guide.erl` to your application. Its caller owns the Client.

```erlang
-module(task_budget_guide).
-export([run/2]).

run(Client, Model) ->
    anthropic_client_beta_messages:create(Client, #{
        model => Model, max_tokens => 4096, betas => [<<"task-budgets-2026-03-13">>],
        messages => [#{role => <<"user">>, content => <<"Compare two approaches to storing renewable energy.">>}]
    }, #{extra_json => #{<<"output_config">> =>
        #{<<"task_budget">> => #{<<"type">> => <<"tokens">>, <<"total">> => 16000}}
    }}).
```

## Related documentation

- [Task budgets (beta) (Claude documentation)](https://platform.claude.com/docs/en/build-with-claude/task-budgets)
- [Erlang documentation index](../README.md)
- [Messages request and result](../building-with-claude/messages.md)
