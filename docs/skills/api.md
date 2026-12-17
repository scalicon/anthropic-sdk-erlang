# Skills API

Manage skills and versions through the API, or install a Session’s skill files into application-owned storage.

## Session Skill installation

`anthropic_session_skills:download(Client, Params, Options)` prepares local copies of a managed session's skill files. Supply an existing, application-owned binary `workdir` and either a parsed `session` or a `session_id`. The helper resolves version aliases before fetching archive bytes. It returns `{ok, Installation, Failures}` so an unavailable skill does not discard another skill that was installed. Use `anthropic_session_skills:directories/1` to read the installed paths. `close/1` removes the installation's own directories. Owner death also initiates cleanup. The caller still owns the Client.

Archives use the existing Body buffer limit and separate `max_entries` and `max_unpacked_bytes` bounds. Defaults are 4096 entries and 32 MiB of unpacked regular-file data. ZIP32, TAR and gzip-compressed TAR are supported. The Erlang helper reports bzip2, xz and ZIP64 as unsupported. It leaves pre-existing destinations intact and reports a collision. Archive member paths are checked before writing, and archived links and special files are skipped.

<a name="skill-versions"></a>

## Skills and versions

`anthropic_client_skills` and `anthropic_client_skills_versions` provide `create`, `list`, `retrieve` and `delete` in arities 2 and 3. A skill file uses `#{path => <<"demo/SKILL.md">>, source => #{bytes => Bytes}}`. The `path` is the relative multipart filename sent to the server. The `source` specifies how to read bytes. An absolute filename, a backslash or a dot segment fails multipart validation. Version calls take a `skill_id`, and retrieve/delete calls also take a `version`. Use `mode => page` for opaque Skills list continuations.

`anthropic_client_beta_skills` and `anthropic_client_beta_skills_versions` accept the same file and identifier shapes plus optional `betas`. To download a beta skill version, call `anthropic_client_beta_skills_versions:download/2,3` with `#{skill_id => SkillId, version => Version}`. The default result contains archive bytes. Explicit `raw` or `lazy` gives a Response or Body.

## Upload a custom skill

Pass valid UTF-8 SKILL.md content. The caller owns the remote skill created by this function and may delete it after use.

Add `src/skill_upload_guide.erl` to your application. Its caller owns the Client.

```erlang
-module(skill_upload_guide).
-export([run/2]).

run(Client, SkillMarkdown) ->
    {ok, #{<<"id">> := Id}} = anthropic_client_skills:create(Client, #{
        display_name => <<"Demo writing skill">>,
        files => [#{path => <<"demo/SKILL.md">>, source => #{bytes => SkillMarkdown}}]
    }),
    {Id, anthropic_client_skills:retrieve(Client, #{skill_id => Id})}.
```

## Related documentation

- [Skills in the API (Claude documentation)](https://platform.claude.com/docs/en/build-with-claude/skills-guide)
- [Erlang documentation index](../README.md)
- [Files and upload ownership](../working-with-files/files-api.md)
