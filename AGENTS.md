# RBPaimon Agents — Agent Guide

This file covers this repository only. It describes this package and nothing outside it.

## What this package is

This repository is the RBPaimon Agents library: a tool-using AI agent system for Roblox. Other packages register categories and tools into its `ToolRegistry`; the server runs a 3-step OpenRouter workflow (category, tool, execute and answer), charges the player's tokens, and returns the answer to a read-only chat GUI.

## Layout

| Path | What lives there |
|---|---|
| `src/server/` | Server-authoritative logic, including the central API module |
| `src/client/` | Read-only client: observes replicated state and drives the UI |
| `src/shared/` | Server/client contract: types, constants, configuration, remote names |
| `wiki/information/` | Human documentation for this package |
| `wiki/logs/` | Release notes, one folder per version |
| `.agents/index/` | Every index of this repository, starting at `root-index.md` |
| `.agents/memory/` | Task records and decisions for this repository |
| `.agents/rules/` | Context-specific agent rules for this repository |

Start at [`.agents/index/root-index.md`](.agents/index/root-index.md) to find any file in this
repository. Installation is in [`wiki/information/installation.md`](wiki/information/installation.md).

Context-specific rules for this repository live in `.agents/rules/` and are listed in the index.

## Central API

`AgentsAPI` ([`src/server/AgentsAPI.luau`](src/server/AgentsAPI.luau)) is the single public entry point of this package. Server-side
consumers require it and nothing else; extend it rather than reaching into the modules behind it.
Its methods are documented in [`wiki/information/api.md`](wiki/information/api.md).

## Coding Standards

When instructed to create, modify, or refactor code, agents MUST follow these principles:

* **Strict Luau Typing:** All Luau files (`.luau`) MUST begin with `--!strict`. You must explicitly declare types for variables, function parameters, return values, and exported module tables.
* **Structural Placement:** Before writing any code, verify its correct location based on the Client-Server separation model:
  * `src/server/` for backend logic: the secure API-key store, the token economy, the in-memory session manager, the OpenRouter HTTP client, and the 3-step `AgentService`.
  * `src/client/` for the read-only chat GUI and the controller that mirrors server state.
  * `src/shared/` for the `ToolRegistry`, shared Types, Constants, and the RemoteEvent/RemoteFunction names.
* **Credential Handling (CRITICAL):** Secure handling of the OpenRouter API key and the encryption passphrase is defined in [`.agents/rules/credential.md`](.agents/rules/credential.md). Neither secret is ever hardcoded or placed in `src/shared`; both are resolved server-side only.
* **Model Selection (server-validated):** Players pick the model via the GUI dropdown from the server-side allowlist (`Constants.AVAILABLE_MODELS`); the server rejects any unlisted model so a client cannot select an arbitrary/expensive one. New sessions default to `Constants.DEFAULT_MODEL`.
* **Read-Only Client Separation (ZERO TRUST):** Never trust the client. The client side is designed to be **purely read-only**, existing solely to observe state changes and update the GUI. It holds no authoritative state: it never computes answers, token balances, or usage, never executes tools, and never sees the API key. It SENDS user intents (prompt / toggle / switch chat) as requests; the server validates every one against server-authoritative state before mutating. All state the client displays arrives from the server over the sync RemoteEvent (or a request's return value) and is treated as strictly read-only.
* **Server-Authoritative AI Workflow:** The 3-step workflow (Category → Tool → Execute & Answer) runs ONLY on the server. Tool `execute` functions run server-side and must `pcall`-guard external work. Always aggregate `prompt_tokens`, `completion_tokens`, and `total_tokens` across all three steps and charge the player's tokens from the result.
* **Internal Input Validation:** Validate ALL inbound data. Player prompts are screened (type, emptiness, length) before reaching the AI; token amounts passed by other packages (e.g. via `TokenService.addToken`) are checked against NaN, infinity, negatives, non-integers, and overflow before any mutation.
* **Strict Tool Registry:** Registering a category or tool whose id already exists MUST raise an error. Tools must name an already-registered category. Ids are lowercase so AI output maps unambiguously.
* **Data Management:** Route all DataStore reads/writes through the dedicated server modules (`ApiKeyStore`, `TokenService`) with bounded exponential-backoff retries; do not scatter raw DataStore calls across scripts. Chat sessions are NOT persisted — `SessionManager` keeps them in RAM only and never touches a DataStore.
* **Modularity:** Avoid monolithic scripts. Break complex logic into smaller, single-responsibility `ModuleScript` files.
* **Non-Blocking Critical Paths:** Do not yield (e.g., `task.wait()`) inside transactional logic or tight loops unless explicitly wrapping a Roblox DataStore or HttpService asynchronous call.
