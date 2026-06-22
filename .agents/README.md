# `.agents/` Index

Context-specific agent rules and processes. The root [`AGENTS.md`](../AGENTS.md)
holds only universally applicable instructions; anything scoped to a particular
context lives here as `.agents/{type}/{name}.md`. Load only the file(s) relevant
to your current task.

## `git/`
- [`commits.md`](git/commits.md) — Conventional Commits message rules (STRICT).
- [`workflows.md`](git/workflows.md) — Branch isolation, branch naming, commit frequency, and PR workflow.

## `rules/`
- [`credential.md`](rules/credential.md) — Secure handling of the OpenRouter API key and the encryption passphrase (CRITICAL).
