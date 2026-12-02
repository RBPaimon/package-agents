# Wally manifest

**Status:** done

## Goal

Give this package a Wally manifest, using `package-identity/wally.toml` as the model, so it
is described and versioned the same way as the identity package. The `.agents/git/` folder is removed because the agent coding IDE already imports the same Git rules, so the local copy is redundant.

## Objective

- `wally.toml` exists at the repository root with this package's name, description, version,
  license, registry, and realm.
- `.agents/git/` is removed, and every index that pointed at it now says where the Git conventions come from instead.
- Release `0.1.0` is logged under `wiki/logs/0/1/0/` and indexed.

## Detail

- No source under `src/` changes. No toolchain, Rojo, or `.gitignore` change.
- Name follows the identity package's `{owner}/rb{noun}` form: `rbpaimon/rbagents`.
- Version `0.1.0`: this is the package's first manifest, so it starts at the first minor.
- Realm `shared`, as in the model, because the package ships client code as well as server code.
- License `MIT`, as in the model.
- Registry is the public Wally index, as in the model.

## Tasks

| # | Title | Scope | Branch | Files / areas | PR |
|---|---|---|---|---|---|
| 1 | Task record | Write this record before any work | `plan/wally-manifest` | `.agents/memory/tasks/wally-manifest.md` | #7 |
| 2 | Wally manifest | Add `wally.toml` modelled on package-identity's | `build/wally-manifest` | `wally.toml`, `INDEX.md` | #8 |
| 3 | Remove `.agents/git/` | Delete the local Git rules the agent coding IDE already imports, and the index lines that point at them | `chore/agents-git` | `.agents/git/`, `AGENTS.md`, `INDEX.md` | #9 |
| 4 | Release 0.1.0 | Changelog, log index, and closing this record | `release/0.1.0` | `wiki/logs/0/1/0/CHANGELOG.md`, `wiki/logs/INDEX.md`, `INDEX.md`, `.agents/memory/tasks/wally-manifest.md` | this pull request |

## Progress

### Task 1 — plan/wally-manifest

- Landed: this record, written before any of the work.
- Left: every other task.
- Next task depends on: nothing beyond this record.

### Task 2 — build/wally-manifest

- Landed: `wally.toml` with name `rbpaimon/rbagents`, version `0.1.0`, license `MIT`, realm `shared`,
  and the public Wally registry, plus its row in `INDEX.md`.
- Left: removing `.agents/git/`, then the release.
- Next task depends on: the version `0.1.0` set here, which the release logs.

### Task 3 — chore/agents-git

- Landed: `.agents/git/` (`commits.md`, `workflows.md`) deleted, because the agent coding IDE
  imports the same Git rules; the index lines that pointed at it are removed.
- Left: the release.
- Next task depends on: nothing from this task.

### Task 4 — release/0.1.0

- Landed: `wiki/logs/0/1/0/CHANGELOG.md`, `wiki/logs/INDEX.md`, the matching `INDEX.md` rows,
  the PR column above, and this closing entry.
- Left: nothing. No git tag was created.
- Record closed.
