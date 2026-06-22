# RBPaimon Agents Library - AI Agents

This repository contains the core AI **agents** library for RBPaimon: a tool-using
agent system that other packages register tools into. It processes player prompts
through the OpenRouter API using a cost-saving 3-step workflow, executes the chosen
tool on the server, and returns the answer. All AI agents working on this project
must strictly adhere to the rules defined in this document and the architectural
guidelines in [SKILLS.md](SKILLS.md).

## Commit Message Conventions (STRICT)

Commits MUST follow the Conventional Commits specification. Commit messages must be plain and contain no links; do not reference pull requests or issues with #.

**Structure**
<type>[optional scope]: <description>

[optional body]

[optional footer(s)]

**Types**
* `fix:` — Patches a bug (PATCH).
* `feat:` — Introduces a new feature (MINOR).
* `BREAKING CHANGE:` — Introduces a breaking API change (MAJOR).
* Other supported types: `build:`, `chore:`, `ci:`, `docs:`, `style:`, `refactor:`, `perf:`, `test:`

**Examples**
* `feat(registry)!: require categories to be registered before tools`
* `fix: aggregate token usage across all three workflow steps`
* `chore(rojo): initial project structure`

## Git & Branching Workflow

* **Branch Isolation (CRITICAL):** NEVER work directly in the master branch. If the current branch is master, checkout a new branch immediately before making modifications.
* **Task Scoping:** When you start work from a user prompt, check whether it relates to the current branch. If the task is unrelated, create a new branch specific to it. If the work stays within the current scope — for example, adding a new function or fixing an error in existing work — do not create a new branch; continue on the current one.
* **Branch Naming (STRICT):** Must strictly follow the `{type}/{primary-noun}` or `{type}/{primary-noun}-{secondary-noun}` format. Do not use verbs or Jira IDs.
  * Allowed Types: `feat/`, `fix/`, `docs/`, `style/`, `refactor/`, `perf/`, `test/`, `build/`, `ci/`, `chore/`, `revert/`
* **Commit Frequency & Verification:** Commit each change or group related commits. Do not wait for the entire session to finish. Always check the diff before creating a commit.
* **Pull Requests (PR):** PRs must be opened sequentially in the correct order. Always ask the user for permission before creating a PR.
* **Branch Check Before Working:** Before starting any work, always check the current branch. You must never work directly in the master or main branch.

## Coding Standards & Code Generation

When instructed to create, modify, or refactor code, agents MUST follow these principles:

* **Strict Luau Typing:** All Luau files (`.luau`) MUST begin with `--!strict`. You must explicitly declare types for variables, function parameters, return values, and exported module tables.
* **Structural Placement:** Before writing any code, verify its correct location based on the Client-Server separation model:
  * `src/server/` for backend logic: the secure API-key store, the token economy, the in-memory session manager, the OpenRouter HTTP client, and the 3-step `AgentService`.
  * `src/client/` for the read-only chat GUI and the controller that mirrors server state.
  * `src/shared/` for the `ToolRegistry`, shared Types, Constants, and the RemoteEvent/RemoteFunction names.
* **Secure API Key (CRITICAL):** The OpenRouter API key MUST NEVER be hardcoded and MUST NEVER be placed in `src/shared` (which replicates to clients). It is stored **encrypted at rest** in the global DataStore (`DataStoreService:GetDataStore("AgentSystem"):GetAsync("OpenRouterAPIKey")`), fetched once at boot, **decrypted server-side** (`Crypto`/`ApiKeyStore`), and cached in memory.
* **Encryption Passphrase is NOT hardcoded:** The decryption passphrase is provisioned at runtime — an authorized player (place owner or an `ADMIN_USER_IDS` entry) enters it through a GUI modal when it is missing. It is persisted by `PassphraseStore` in the config DataStore and held server-side only; it never lives in source control or `src/shared`. The provisioning intent is re-validated on the server (never trust a client claim of being an admin).
* **Model Selection (server-validated):** Players pick the model via the GUI dropdown from the server-side allowlist (`Constants.AVAILABLE_MODELS`); the server rejects any unlisted model so a client cannot select an arbitrary/expensive one. New sessions default to `Constants.DEFAULT_MODEL`.
* **Read-Only Client Separation (ZERO TRUST):** Never trust the client. The client side is designed to be **purely read-only**, existing solely to observe state changes and update the GUI. It holds no authoritative state: it never computes answers, token balances, or usage, never executes tools, and never sees the API key. It SENDS user intents (prompt / toggle / switch chat) as requests; the server validates every one against server-authoritative state before mutating. All state the client displays arrives from the server over the sync RemoteEvent (or a request's return value) and is treated as strictly read-only.
* **Server-Authoritative AI Workflow:** The 3-step workflow (Category → Tool → Execute & Answer) runs ONLY on the server. Tool `execute` functions run server-side and must `pcall`-guard external work. Always aggregate `prompt_tokens`, `completion_tokens`, and `total_tokens` across all three steps and charge the player's tokens from the result.
* **Internal Input Validation:** Validate ALL inbound data. Player prompts are screened (type, emptiness, length) before reaching the AI; token amounts passed by other packages (e.g. via `TokenService.addToken`) are checked against NaN, infinity, negatives, non-integers, and overflow before any mutation.
* **Strict Tool Registry:** Registering a category or tool whose id already exists MUST raise an error. Tools must name an already-registered category. Ids are lowercase so AI output maps unambiguously.
* **Data Management:** Route all DataStore reads/writes through the dedicated server modules (`ApiKeyStore`, `TokenService`) with bounded exponential-backoff retries; do not scatter raw DataStore calls across scripts. Chat sessions are NOT persisted — `SessionManager` keeps them in RAM only and never touches a DataStore.
* **Modularity:** Avoid monolithic scripts. Break complex logic into smaller, single-responsibility `ModuleScript` files.
* **Non-Blocking Critical Paths:** Do not yield (e.g., `task.wait()`) inside transactional logic or tight loops unless explicitly wrapping a Roblox DataStore or HttpService asynchronous call.

# Agent Instructions

**Strict Rule:** Agents must ask for the user's approval before editing `AGENTS.md` or `SKILLS.md`.

The root `AGENTS.md` and `SKILLS.md` files must remain universally applicable to the entire repository. If you conceptualize a new instruction or skill that is specific to a certain context and not universal, create it within the `.agents/` or `.skills/` directories instead.

**Directory Structure:**
- `.agents/{type}/{name}.md`
- `.skills/{type}/{name}.md`

Both directories must contain a central index (`.agents/README.md` and `.skills/README.md`) so that agents can load only the specific resources they need.

**Examples:**
- `.agents/rules/credential.md`
- `.agents/git/rules.md`
- `.agents/git/workflows.md`
- `.skills/db/structure.md`
- `.skills/workflows/caching.md`
- `.skills/models/structure.md`

## Suggesting New Content

While working, if you discover a useful idea, rule, or skill that could improve `AGENTS.md` or `SKILLS.md`:
Do not apply the changes immediately. Instead, upon finishing your current task, suggest the new additions to the user and allow them to decide whether to integrate them.
