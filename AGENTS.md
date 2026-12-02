# RBPaimon Agents Library - AI Agents

This repository contains the core AI **agents** library for RBPaimon: a tool-using
agent system that other packages register tools into. It processes player prompts
through the OpenRouter API using a cost-saving 3-step workflow, executes the chosen
tool on the server, and returns the answer. All AI agents working on this project
must strictly adhere to the rules defined in this document and the architectural
guidelines in [SKILLS.md](SKILLS.md). Context-specific rules and skills live in the
`.agents/` and `.skills/` directories — load them on demand via the index below.

# Agent Instructions

**Strict Rules:**
- Agents must ask for the user's approval before editing `AGENTS.md` or `SKILLS.md`.
- Never work directly on the `master` or `main` branch.

The root `AGENTS.md` and `SKILLS.md` files must remain universally applicable to the entire repository. If you conceptualize a new instruction or skill that is specific to a certain context and not universal, create it within the `.agents/` or `.skills/` directories instead.

**Directory Structure:**
- `.agents/{type}/{name}.md`
- `.skills/{type}/{name}.md`

**Indexing Rules:**
- All references and indexing for files within the `.agents/` and `.skills/` directories MUST be written as bullet points directly within this `AGENTS.md` file.
- Do not use or create central index files (such as `README.md`) inside the `.agents/` or `.skills/` directories.

**Examples of Direct Indexing:**
- IF working with credentials: READ `.agents/rules/credential.md`
- IF working with Git rules: READ `.agents/git/rules.md`
- IF managing pull requests: READ `.agents/git/workflows.md`
- IF modifying database structures: READ `.skills/db/structure.md`
- IF implementing caching: READ `.skills/workflows/caching.md`
- IF updating data models: READ `.skills/models/structure.md`

## Suggesting New Content

While working, if you discover a useful idea, rule, or skill that could improve `AGENTS.md` or `SKILLS.md`, do not apply the changes immediately. Instead, upon finishing your current task, suggest the new additions to the user and allow them to decide whether to integrate them.

## Modular Instruction Index

This file stays universally applicable. Context-specific rules live under `.agents/`
(and skills under `.skills/`); load only the file(s) your task needs.

* **Git — commit conventions:** [`.agents/git/commits.md`](.agents/git/commits.md)
* **Git — branching & PR workflow:** [`.agents/git/workflows.md`](.agents/git/workflows.md)
* **Credentials — API key & passphrase:** [`.agents/rules/credential.md`](.agents/rules/credential.md)
* **Task record — Wally manifest:** [`.agents/memory/tasks/wally-manifest.md`](.agents/memory/tasks/wally-manifest.md)

## Coding Standards & Code Generation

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

## Plugin Documentation Website (`rbpaimon.github.io`)

The public documentation site for this plugin lives in the companion
`rbpaimon.github.io` repository under `docs/` (served by GitHub Pages). The site
is a **conceptual** explanation of how the Agents plugin works — it publishes no
plugin source code; it describes behaviour and data flow only.

**How the plugin works (conceptual — what the site explains):**

* The plugin is a **server-authoritative, tool-using AI agent system** for
  Roblox. Other packages register *categories* and *tools* into a shared
  `ToolRegistry`; the library decides which tool answers a player's question,
  runs it on the server, and returns a human-readable answer.
* A player asks a question from a **read-only chat GUI**. The client only sends
  the intent — it never computes answers, spends tokens, or sees the API key.
* The server runs a cost-saving **3-step workflow**: Category Selection → Tool
  Selection → Execution & Final Answer, aggregating token usage across the three
  OpenRouter calls and charging the player from the result.
* The **OpenRouter key is encrypted at rest** and decrypted server-side only;
  the decryption passphrase is provisioned at runtime and never committed.
* A **token economy** (`TokenService`) meters usage; other packages grant
  tokens. **Chat sessions** live in server RAM only and are never persisted.

**Design theme (REQUIRED):** the site MUST use a **white, silver, and
transparent** palette — clean white surfaces, silver/grey accents and borders,
and translucent (frosted/glassy) layers. No other accent colours.

**Design governance (STRICT):** Do NOT scatter design decisions across files or
commits. Whenever you create or edit the site's design, write every
design-related instruction (palette, spacing, typography, component rules) into
the **root `DESIGN.md`** of the `rbpaimon.github.io` repository, and build the
site to match it. `DESIGN.md` is the single source of truth for design — treat
it as canon so the design never drifts.
