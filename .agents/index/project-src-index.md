---
name: project-src-index
description: Index of src/ — the files under `src/`.
---

# Project Src Index

**Scope:** `src/`
**Parent:** [root-index](root-index.md)

## src/client/

| File | Purpose |
|---|---|
| [`src/client/AgentController.luau`](../../src/client/AgentController.luau) | Read-only client mirror of the server's ClientState with a change signal for the GUI. |
| [`src/client/AgentGui.luau`](../../src/client/AgentGui.luau) | Builds and renders the player's three-region AI chat panel and sends user intents through the request callback. |
| [`src/client/init.client.luau`](../../src/client/init.client.luau) | Client bootstrap: mounts the GUI, feeds sync-event payloads into AgentController, and requests an initial snapshot. |

## src/shared/

| File | Purpose |
|---|---|
| [`src/shared/Constants.luau`](../../src/shared/Constants.luau) | Frozen package-wide constants: remote names, DataStore keys, models, limits, and retry settings. |
| [`src/shared/Text.luau`](../../src/shared/Text.luau) | Pure string primitives shared by server and client (whitespace trimming). |
| [`src/shared/ToolRegistry.luau`](../../src/shared/ToolRegistry.luau) | Strict registry of tool categories and tools that packages register into. |
| [`src/shared/Types.luau`](../../src/shared/Types.luau) | Shared type definitions forming the server/client contract. |

## Child Indexes

| Index | Scope | Load when |
|---|---|---|
| [`project-src-server-index.md`](project-src-server-index.md) | `src/server/` | Working in `src/server/` |
