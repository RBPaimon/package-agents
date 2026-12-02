# Repository Index

This file maps the contents of this repository. Keep it accurate: whenever files
or directories are added, removed, or restructured, update the entries below.

The modular agent rules under `.agents/` are indexed directly in
[AGENTS.md](AGENTS.md), per this repository's indexing rules — this file does not
duplicate that index.

## Root Files

| Path | Purpose |
|---|---|
| README.md | Overview, key features, request flow, key provisioning, and installation guide. |
| AGENTS.md | Primary AI-agent instruction set: strict rules, coding standards, and the modular `.agents/` index. |
| CLAUDE.md | Entry point that routes Claude Code to read `AGENTS.md` first. |
| SKILLS.md | The `agents-core` architectural skill (Server/Client/Shared isolation, the 3-step workflow). |
| INDEX.md | This file: the repository map. |
| default.project.json | Rojo project file routing modules to `ServerScriptService`, `StarterPlayerScripts`, and `ReplicatedStorage.AgentsShared`. |
| aftman.toml | Pinned toolchain versions (Rojo) for local and CI builds. |
| wally.toml | Wally package metadata and the package version. |
| .gitignore | Files and directories excluded from version control. |

## src/server/ — Server-Authoritative Agent Core

| Path | Purpose |
|---|---|
| src/server/init.server.luau | Bootstrap: wires networking, stores, and the admin allowlist. |
| src/server/AgentService.luau | The cost-saving 3-step workflow (Category Selection → Tool Selection → Execution & Answer). |
| src/server/OpenRouterClient.luau | HTTP client for the OpenRouter API. |
| src/server/ApiKeyStore.luau | Reads the encrypted OpenRouter key, decrypts it server-side, and caches it in memory. |
| src/server/Crypto.luau | Encryption/decryption primitives for the API key at rest. |
| src/server/PassphraseStore.luau | Stores and caches the runtime-provisioned decryption passphrase (never committed). |
| src/server/TokenService.luau | Player token economy; exposes `addToken` for other packages to grant tokens. |
| src/server/SessionManager.luau | In-memory chat sessions (server RAM only, never persisted). |
| src/server/Networking.luau | Server-authoritative RemoteEvent/RemoteFunction handlers. |
| src/server/Validation.luau | Validates inbound player prompts and token amounts before use. |
| src/server/ExampleTools.luau | Example category and tool registrations for the `ToolRegistry`. |

## src/client/ — Read-Only Chat GUI (Zero Trust)

| Path | Purpose |
|---|---|
| src/client/init.client.luau | Bootstrap: feeds the controller from the sync RemoteEvent. |
| src/client/AgentController.luau | Read-only mirror of server state; sends user intents (prompt / toggle / switch chat). |
| src/client/AgentGui.luau | The chat panel UI: config bar, chat history, and prompt box. |

## src/shared/ — Server/Client Contract

| Path | Purpose |
|---|---|
| src/shared/ToolRegistry.luau | Strict registry other packages register categories and tools into; duplicate ids raise. |
| src/shared/Types.luau | Shared type definitions. |
| src/shared/Constants.luau | Model allowlist and defaults, RemoteEvent/RemoteFunction names, and DataStore names. No secrets. |

## wiki/ — Reference Documentation

| Path | Purpose |
|---|---|
| wiki/information/api.md | Integration guide and public API for repositories vendoring this library. |
| wiki/logs/INDEX.md | Release log index: one row per version. |
| wiki/logs/0/1/0/CHANGELOG.md | Release notes for 0.1.0. |

## .github/workflows/ — CI

| Path | Purpose |
|---|---|
| .github/workflows/notify-master.yml | Notifies dependent repos on push to master. |
| .github/workflows/sync-test-branch.yml | Keeps a test branch in sync. |

## .agents/ — Modular Agent Rules

Context-specific agent rules: credential handling under `.agents/rules/` and task
records under `.agents/memory/tasks/`. The authoritative, file-by-file index of these
lives in [AGENTS.md](AGENTS.md) — see its "Modular Instruction Index" section.
