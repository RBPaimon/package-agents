# Index, wiki, and code structure

**Status:** done

## Goal

Bring this repository in line with the owner's index-creator, information-creator, and code-optimization
rules, so every package is mapped, documented, and structured the same way.

## Objective

- Every index lives in `.agents/index/` as `{scope}-index.md`, reachable from `root-index.md`, and no `INDEX.md` remains.
- Human wiki pages live under `wiki/{folder}/`, with an installation page that uses this repository's real commands.
- `src/` has one central API module, `AgentsAPI`, that every consumer goes through, and the code follows the code-optimization standing rules (one responsibility per unit, effects at the edge, one-way dependencies).
- Release `0.1.1` is logged and indexed.

## Detail

- No behaviour change is intended anywhere. The refactor keeps every existing public module working as a thin forwarder where a name moves.
- Version `0.1.1` is a patch: documentation, structure, and a non-breaking API addition.
- `wiki/logs/` keeps its version folders; only its index moves.

## Tasks

| # | Title | Scope | Branch | PR |
|---|---|---|---|---|
| 1 | Task record | Write this record before any work | `plan/index-wiki` | #11 |
| 2 | Wiki pages | Move wiki pages into `wiki/information/` and add an installation page | `docs/wiki-pages` | #12 |
| 3 | Code optimization | Audit the code, add the central `AgentsAPI` server module, apply behaviour-preserving refactors | `refactor/code-structure` | #13 |
| 4 | Agent guide | Create or rewrite `AGENTS.md` with only this package's own content | `docs/agents-guide` | #14 |
| 5 | Index tree | Move every index into `.agents/index/` and delete `INDEX.md` files | `docs/index-tree` | #15 |
| 6 | Release 0.1.1 | Version bump, changelog, log index row, and closing this record | `release/0.1.1` | this pull request |

## Progress

### Task 1 — plan/index-wiki

- Landed: this record, before any of the work.
- Left: every other task.

### Task 2 — docs/wiki-pages

- Landed: `wiki/API.md` → `wiki/information/api.md`, `wiki/information/installation.md`; links updated.
- Left: the refactor, the index tree, and the release.
- Next task depends on: the `wiki/information/` paths, which the index lists.

### Task 3 — refactor/code-structure

- Landed:
  - `.agents/memory/decisions/code-audit.md`: the structure audit and ordered plan.
  - `src/server/AgentsAPI.luau`: the central API; delegates to `ToolRegistry`, `TokenService`, `AgentService`, and `ApiKeyStore`.
  - `src/server/Retry.luau`: one DataStore retry policy for `TokenService`, `ApiKeyStore`, and `PassphraseStore`.
  - `src/shared/Text.luau`: `Text.trim`, replacing eight inline trims on the server and in the GUI.
  - `src/server/Usage.luau`: zero and sum `UsageStats` for `AgentService` and `SessionManager`.
  - `ChatTurn` moved into `src/shared/Types.luau`; `OpenRouterClient.ChatTurn` re-exports it.
  - `src/server/ModelReply.luau`: pure reply parsing taken out of `AgentService`.
  - `src/server/WorkflowPrompts.luau`: pure step prompts taken out of `AgentService`.
  - `SessionManager`: named the default chat title and the auto-title length.
  - `wiki/information/api.md` and `README.md` document `AgentsAPI` as the entry point.
- Left: extract `Authorization` from `init.server`, a table-driven request dispatcher, splitting `AgentGui.mount`, splitting `TokenService` into ledger and persistence, and folding the `ApiKeyStore.init` retry loop into `Retry`.
- Next task depends on: the new file paths `src/server/AgentsAPI.luau`, `src/server/Retry.luau`, `src/server/Usage.luau`, `src/server/ModelReply.luau`, `src/server/WorkflowPrompts.luau`, `src/shared/Text.luau`, and `.agents/memory/decisions/code-audit.md`, which the index lists.

### Task 4 — docs/agents-guide

- Added at the owner's request after this record was written; the task list above is updated at release.
- Landed: `AGENTS.md` rewritten to describe only this package: what it is, its layout, its central API, and its own coding standards. Generic Git, commit, and indexing rules that come from outside this repository are gone.
- Next task depends on: `AGENTS.md` pointing at `.agents/index/root-index.md`, which the index task creates.

### Task 5 — docs/index-tree

- Landed: `root-index.md`, `project-index.md`, `project-src-index.md`, `project-src-server-index.md`, `project-wiki-index.md`, `project-wiki-logs-index.md`, `agent-rules-index.md`, `memory-index.md` under `.agents/index/`; every `INDEX.md` deleted.
- Next task depends on: `project-wiki-logs-index.md`, which the release adds its row to.

### Task 6 — release/0.1.1

- Landed: `wally.toml` version `0.1.1`, `wiki/logs/0/1/1/CHANGELOG.md`, its row in `project-wiki-logs-index.md`,
  the PR column above, and this closing entry.
- Left: nothing. No git tag was created.
- Record closed.
