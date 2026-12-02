# Agents Library — API Reference

> **Self-contained integration guide.** This document is the single source of
> truth for consuming the RBPaimon Agents library from another place/project
> (typically vendored at `packages/agents`). It describes every public module,
> function, type, and the client/server contract, plus runtime locations and
> integration steps. **You should not need to read the library's source to use it.**

- **Library:** `RBPaimon/agents`
- **Language:** Luau (Roblox), `--!strict`
- **Build tool:** Rojo (`rojo-rbx/rojo@7.7.0-rc.1`, via `aftman.toml`)
- **External service:** OpenRouter (HTTP). **Enable HTTP requests** in game settings.
- **Dependencies:** none (in-house registry, persistence, crypto, and remotes)

---

## Entry point — `AgentsAPI` (server)

`AgentsAPI` is the package's one public entry point for server-side consumers
(other packages, admin scripts). Require it instead of the individual services:

```lua
local AgentsAPI = require(ServerScriptService.Server.AgentsAPI)
-- or, with the host mapping in §11.1: ServerScriptService.AgentsServer.AgentsAPI
```

It holds no state: every function delegates to the service that owns it, so the
behaviour is exactly the one documented in the sections below. It does not
create the remotes; the bootstrap (`init.server`) owns that.

| Function | Returns | Delegates to |
| :--- | :--- | :--- |
| `registerCategory({ id, description })` | `Category` | `ToolRegistry.registerCategory` (§3) |
| `registerTool({ category, id, description, execute })` | `Tool` | `ToolRegistry.registerTool` (§3) |
| `getCategories()` | `{ Category }` | `ToolRegistry.getCategories` |
| `getToolsInCategory(categoryId)` | `{ Tool }` | `ToolRegistry.getToolsInCategory` |
| `getTool(toolId)` | `Tool?` | `ToolRegistry.getTool` |
| `addToken(playerId, amount)` | `(boolean, string?)` | `TokenService.addToken` (§4) |
| `deduct(playerId, amount)` | `(boolean, string?)` | `TokenService.deduct` |
| `canAfford(playerId, amount)` | `boolean` | `TokenService.canAfford` |
| `getBalance(playerId)` | `number` | `TokenService.getBalance` |
| `onTokensChanged(listener)` | `() -> ()` | `TokenService.onChanged` |
| `process(player, prompt, bypassTokens?)` | `AskResult` | `AgentService.process` (§6) |
| `isReady()` | `boolean` | `ApiKeyStore.isReady` (§9) |
| `encryptForStorage(plaintextKey)` | `string` | `ApiKeyStore.encryptForStorage` (§9) |

It also re-exports the types `Category`, `Tool`, `ToolContext`, `ToolArgs`,
`AskResult`, `UsageStats`, `CategoryOptions`, and `ToolOptions`.

The individual modules (`TokenService`, `AgentService`, `ApiKeyStore`, and the
shared `ToolRegistry`) still work when required directly; new code should go
through `AgentsAPI`.

---

## 1. Architecture at a glance

A **server-authoritative** AI agent with a strictly **read-only client**.

```
 player prompt (client intent)                         other packages register tools
        │ AgentRequestFunction:InvokeServer                     │ ToolRegistry.register*
        ▼                                                       ▼
  ┌──────────────┐  validate   ┌──────────────┐  step 1/2/3  ┌──────────────┐
  │  Networking  │ ──────────▶ │ AgentService  │ ───────────▶ │ OpenRouter    │
  │ (remotes)    │             │ (3-step flow) │ ◀─────────── │ Client (HTTP) │
  └──────┬───────┘             └──┬────────┬───┘   usage      └──────┬───────┘
         │ push snapshot          │        │ execute tool            │ Bearer key
         │ (read-only)            │        ▼                         ▼
         ▼                        │   ToolRegistry            ┌──────────────┐
  ┌──────────────┐                │   (shared)                │ ApiKeyStore   │
  │AgentController│               │                           │  + Crypto     │
  │ (client mirror)│              ▼                           │ (decrypt key) │
  └──────┬───────┘        ┌───────────────┐                   └──────────────┘
         │ render         │ TokenService  │  charge / grant
         ▼                │ SessionManager│  chat memory (RAM only)
  ┌──────────────┐        └───────────────┘
  │   AgentGui    │
  │ (read-only UI)│
  └──────────────┘
```

**Golden rules for consumers**

1. **Everything that matters happens on the server**: prompt handling, tool
   execution, token spend, the API key, and chat memory.
2. **The client is read-only.** It sends intents and renders server snapshots; it
   never computes an answer, a balance, or usage, and never sees the key.
3. **Register categories before tools**; duplicate ids raise.
4. **The OpenRouter key is encrypted at rest** and decrypted server-side only.

---

## 2. Runtime locations (where modules live)

The library's own `default.project.json` maps the source folders into the
DataModel. Inside the library, modules reference each other through these runtime
paths — most importantly the shared folder, always at
`ReplicatedStorage.AgentsShared`:

| Source folder | Runtime location | Notes |
| :--- | :--- | :--- |
| `src/shared` | `ReplicatedStorage.AgentsShared` | `ToolRegistry`, `Types`, `Constants` (server **and** client) |
| `src/server` | `ServerScriptService.Server` | Bootstrap + secure core (key, tokens, sessions, workflow) |
| `src/client` | `StarterPlayer.StarterPlayerScripts.Client` | Read-only controller + GUI |

> When you vendor this repo as `packages/agents`, route the three folders to the
> locations above in your host Rojo project. The shared folder **must** end up at
> `ReplicatedStorage.AgentsShared` — the library hard-codes that path.

---

## 3. Registering tools — `ToolRegistry` (shared)

The strict registry other packages register into. Require from the shared folder:

```lua
local ToolRegistry = require(ReplicatedStorage.AgentsShared.ToolRegistry)
```

Register a category once, then one or more tools under it. Do this on the
**server** at boot (tool `execute` functions run server-side):

```lua
ToolRegistry.registerCategory({
    id = "economy", -- lowercase, unique
    description = "Player currency: balances, prices, and purchases.",
})

ToolRegistry.registerTool({
    category = "economy",
    id = "get_balance",
    description = "Returns the player's current coin balance.",
    execute = function(context, args)
        -- runs on the server; return any JSON-encodable value
        return { coins = CurrencyService.getBalance(context.userId, "coin") }
    end,
})
```

| Function | Returns | Notes |
| :--- | :--- | :--- |
| `registerCategory({ id, description })` | `Category` | **Raises** if `id` exists or is not a lowercase non-empty string. |
| `registerTool({ category, id, description, execute })` | `Tool` | **Raises** if the category is unknown or the tool `id` already exists. |
| `getCategories()` | `{ Category }` | Insertion-ordered; used to build the step-1 prompt. |
| `getCategory(id)` | `Category?` | — |
| `hasCategory(id)` | `boolean` | — |
| `getToolsInCategory(categoryId)` | `{ Tool }` | Empty list if unknown; used for step 2. |
| `getTool(id)` | `Tool?` | Used for step-3 execution. |

`execute` has the signature `(context: ToolContext, args: ToolArgs) -> any`, where
`ToolContext = { player, userId, chatId, prompt }`. Always guard external work; a
tool that errors is reported to the model rather than crashing the request.

---

## 4. Token economy — `TokenService` (server)

Tracks the AI-usage tokens players spend on questions. Require from the server folder:

```lua
local TokenService = require(ServerScriptService.Server.TokenService)
```

| Function | Returns | Description |
| :--- | :--- | :--- |
| `addToken(playerId, amount)` | `(boolean, string?)` | **Exported for other packages.** Grants tokens (e.g. after a purchase). Validates the amount; pushes the new balance to the client. |
| `deduct(playerId, amount)` | `(boolean, string?)` | Removes tokens; fails (without mutating) on insufficient balance. Used by `AgentService` to charge per request. |
| `canAfford(playerId, amount)` | `boolean` | Pre-check guard. |
| `getBalance(playerId)` | `number` | Current balance (0 if no session). |
| `onChanged(listener)` | `() -> ()` | Server-side signal `(userId, balance)`; returns unsubscribe. The bootstrap uses it to replicate balances. |

```lua
-- e.g. the economy package selling an AI-token pack:
TokenService.addToken(player.UserId, 500)
```

Balances persist in the `AgentTokens_v1` DataStore (load on join, auto-save,
save on leave + `BindToClose`). `setup`/`load`/`save`/`unload` are driven by the
bootstrap; you do not call them.

---

## 5. Chat sessions — `SessionManager` (server)

Owns multi-thread chat memory. Driven by the bootstrap; documented for completeness.

- **In server RAM only** — chat history is **never persisted**. A fresh session
  with one chat is created on join and discarded on leave or server restart.
- **Multiple chat threads** per player (Chat IDs), switchable and renamable.

Key functions: `newChat`, `switchChat(chatId)`, `cycleChat`,
`renameChat(chatId, title)` (validates ownership + a non-empty, length-capped
title), `setContinue(enabled)`, `appendMessage`, `getContextMessages` (prior
turns, only when continue is ON), and
`buildState(userId, tokenBalance, auth) -> ClientState`, where `auth` carries the
caller-resolved `{ isCreator, needsPassphrase, needsApiKey }` flags.

---

## 6. The 3-step workflow — `AgentService` (server)

```lua
local result = AgentService.process(player, prompt, bypassTokens) -- AskResult
```

`bypassTokens` is optional; when `true` (authorized creators/admins) the token
gate and the per-request charge are skipped so they can use the AI without a
balance. Usage is still measured and returned.

Runs the cost-saving pipeline and returns
`{ ok, answer?, usage? = { input, output, total }, reason? }`:

1. **Category Selection** — sends the prompt + every category id/description; the
   model returns one category id.
2. **Tool Selection** — sends the prompt + the chosen category's tools; the model
   returns a tool id + JSON args (parsed defensively).
3. **Execution & Answer** — runs the tool locally, sends the prompt + tool result
   back, and the model writes the final answer. Prior turns are included only when
   the player's "continue session" toggle is ON.

Usage (`prompt_tokens` / `completion_tokens` / `total_tokens`) is summed across all
three calls; the player is charged that total once an answer is produced. Every
failure mode returns `ok = false` with a `reason` instead of raising.

---

## 7. Client/Server contract — `Networking`

Two remotes are created by the server under `ReplicatedStorage.AgentsShared`:

### `AgentRequestFunction` (RemoteFunction) — Client → Server intents

`requestFunction:InvokeServer(payload)` where `payload.action` is one of:

| `action` | Extra fields | Returns |
| :--- | :--- | :--- |
| `"ask"` | `prompt: string` | `AskResult` — `{ ok, answer, usage = { input, output, total } }` |
| `"newChat"` | — | `{ ok, chatId }` |
| `"switchChat"` | `chatId: string` | `{ ok, chatId }` — validated to belong to the player |
| `"cycleChat"` | — | `{ ok, chatId }` — round-robins to the next thread |
| `"renameChat"` | `chatId: string`, `title: string` | `{ ok, chatId }` — validated ownership + non-empty, length-capped title |
| `"setContinue"` | `enabled: boolean` | `{ ok }` |
| `"setModel"` | `model: string` | `{ ok, model }` — validated against `AVAILABLE_MODELS` |
| `"setPassphrase"` | `passphrase: string` | `{ ok }` — authorized players only, while unprovisioned |
| `"setApiKey"` | `apiKey: string` | `{ ok }` — authorized players only; encrypts + stores the OpenRouter token |
| `"getState"` | — | `{ ok }` (also pushes a snapshot) |

The acting `Player` is injected by Roblox and trusted; **every other field is
validated** server-side before anything mutates.

### `AgentSyncEvent` (RemoteEvent) — Server → Client state (read-only)

The server is the only side that calls `FireClient`. Payloads
(`Types.SyncPayload`, a tagged union):

- `{ kind = "snapshot", state }` — the full read-only `ClientState`; the client
  renders it wholesale after any change.
- `{ kind = "tokens", balance }` — a lightweight balance update (e.g. an idle grant).

The client may `FireServer()` **with no arguments** to request a fresh snapshot;
the server answers from authoritative state and ignores any data sent.

---

## 8. Read-only client — `AgentController` & `AgentGui`

```lua
local AgentController = require(StarterPlayer.StarterPlayerScripts.Client.AgentController)
```

`AgentController` is the read-only mirror of server state. It contains **no
networking and no mutation logic**.

| Function | Description |
| :--- | :--- |
| `getState()` | Current `ClientState`. |
| `onChanged(listener)` | Subscribe `(state)`; called immediately and on every change. Returns unsubscribe. |
| `applySnapshot(state)` / `applyTokens(balance)` | Fed by the bootstrap from `AgentSyncEvent`; you normally don't call these. |

`AgentGui.mount(request)` builds a three-region panel:

- **Upper — agent config:** title + token balance, a model dropdown, an ON/OFF
  continue toggle with a hover tooltip, a chat-thread dropdown with inline rename
  (and a new-chat button), and — for an authorized creator — the OpenRouter token
  button plus the passphrase/token modals.
- **Left — chat result:** the scrolling chat history with the usage readout
  pinned at its foot. A sent prompt is echoed into the history **immediately**
  (optimistically, rendered slightly dimmed) and is reconciled when the server
  snapshot arrives — the player never waits on the AI round-trip to see it.
- **Right — user prompt:** a wide, multi-line prompt box (room for long prompts)
  and a Send button. While the answer is being computed the input shows a
  **waiting animation** (a gentle background pulse + an animated "Waiting for AI
  response…" placeholder) and Send reads "Thinking…".

`request` is a callback the bootstrap supplies that invokes `AgentRequestFunction`.
The GUI renders from `AgentController` and sends intents through `request` — it
never holds authoritative state. The chat switch dropdown is only interactive when
the player has more than one thread, and the token balance reads **Unlimited** for
a creator (creators are never charged tokens).

---

## 9. Secure API key — `PassphraseStore`, `ApiKeyStore` & `Crypto` (server)

The OpenRouter key is **encrypted at rest** in the global DataStore and decrypted
in memory on the server only. The decryption passphrase is **not hardcoded** — it
is provisioned at runtime and held by `PassphraseStore`.

**Step 1 — provision the passphrase (in-game).** While no passphrase exists, the AI
is disabled and an authorized player (place owner `game.CreatorId`, or an
`ADMIN_USER_IDS` entry in `init.server`) is shown a modal. They enter a passphrase;
the client sends `setPassphrase`; the server re-checks authorization, stores it via
`PassphraseStore`, and re-runs `ApiKeyStore.init()`.

**Step 2 — store the encrypted key.** Easiest: once the passphrase exists, the
client sends `setApiKey` (the GUI auto-opens that modal for the creator when no key
is stored), and the server calls `ApiKeyStore.provision` to encrypt + store + cache
it. Or provision out-of-band from a trusted server-side admin script:

```lua
local ApiKeyStore = require(ServerScriptService.Server.ApiKeyStore)
local ciphertext = ApiKeyStore.encryptForStorage("sk-or-...") -- uses the provisioned passphrase
game:GetService("DataStoreService")
    :GetDataStore("AgentSystem")
    :SetAsync("OpenRouterAPIKey", ciphertext)
```

| Module / function | Description |
| :--- | :--- |
| `PassphraseStore.init()` | Loads the passphrase from the DataStore at boot. |
| `PassphraseStore.isProvisioned()` | `true` once a passphrase is cached. |
| `PassphraseStore.set(passphrase)` | Provisions it (refuses to overwrite an existing one). Authorization is enforced by the dispatcher first. |
| `ApiKeyStore.init()` | Reads + decrypts the key using `PassphraseStore.get()`. Returns `true` once cached. |
| `ApiKeyStore.provision(plaintext)` | Encrypts, stores the ciphertext, and caches the plaintext — the in-GUI `setApiKey` path. Needs the passphrase; authorization is enforced by the dispatcher first. |
| `ApiKeyStore.get()` / `isReady()` | Cached **plaintext** key (server-only) / readiness. |
| `ApiKeyStore.encryptForStorage(plaintext)` | Produces the Base64 ciphertext to store (needs the passphrase). |
| `Crypto.encrypt` / `Crypto.decrypt` | Dependency-free symmetric cipher (nonce + integrity tag); `decrypt` returns `nil` on wrong passphrase/tamper. |

> **The passphrase never touches Git or the client.** It is typed in at runtime,
> stored in the DataStore, and cached server-side only. This protects the key
> against a DataStore dump (an attacker needs both the ciphertext and the
> passphrase); it is defense-in-depth, not a substitute for keeping it secret.

---

## 10. Types & Constants

Defined in `ReplicatedStorage.AgentsShared.{Types, Constants}`.

```lua
export type UsageStats = { input: number, output: number, total: number }
export type ChatMessage = { role: "user" | "assistant" | "system", content: string, timestamp: number }
export type ChatSummary = { id: string, title: string }
export type ClientState = {
    activeChatId: string?,
    continueSession: boolean,
    tokenBalance: number,
    model: string,            -- the player's selected model
    isCreator: boolean,       -- may provision secrets (place owner / admin)
    needsPassphrase: boolean, -- authorized player while the passphrase is unprovisioned
    needsApiKey: boolean,     -- authorized player while the key is still missing
    chats: { ChatSummary },
    messages: { ChatMessage }, -- active chat only
    lastUsage: UsageStats,
}
export type AskResult = { ok: boolean, answer: string?, usage: UsageStats?, reason: string? }
```

Notable constants (frozen): `CONFIG_DATASTORE = "AgentSystem"`,
`API_KEY_DATASTORE_KEY = "OpenRouterAPIKey"`,
`PASSPHRASE_DATASTORE_KEY = "EncryptionPassphrase"`,
`DEFAULT_MODEL = "deepseek/deepseek-v4-flash"`,
`AVAILABLE_MODELS = { "deepseek/deepseek-v4-flash", "deepseek/deepseek-v4-pro", "openai/gpt-4o-mini" }`,
`MIN_TOKENS_TO_ASK`, `MAX_PROMPT_LENGTH`, `MAX_CHATS_PER_PLAYER`,
`MAX_CONTEXT_MESSAGES`, `MAX_CHAT_TITLE_LENGTH`, `SYNC_EVENT`, `REQUEST_FUNCTION`.

The client reads `AVAILABLE_MODELS` directly to populate the model dropdown; the
server validates any `setModel` against the same list.

---

## 11. Integration checklist (host project)

1. **Vendor the library** as a submodule:
   ```bash
   mkdir -p packages
   git submodule add https://github.com/RBPaimon/agents.git packages/agents
   ```
2. **Map the source folders** in your host Rojo project so that:
   - `packages/agents/src/shared` → `ReplicatedStorage.AgentsShared` *(required exact path)*
   - `packages/agents/src/server` → somewhere under `ServerScriptService`
   - `packages/agents/src/client` → somewhere under `StarterPlayer.StarterPlayerScripts`
3. **Enable HTTP requests** for the place (OpenRouter calls).
4. **Provision the encrypted key** (see §9).
5. **Register your categories/tools** on the server at boot via `AgentsAPI` (§3).
6. **Grant tokens** to players via `AgentsAPI.addToken` (§4).

### 11.1 Rojo `default.project.json` (copy-paste excerpt)

```json
{
  "name": "your-game",
  "tree": {
    "$className": "DataModel",
    "ReplicatedStorage": {
      "AgentsShared": { "$path": "packages/agents/src/shared" }
    },
    "ServerScriptService": {
      "AgentsServer": { "$path": "packages/agents/src/server" }
    },
    "StarterPlayer": {
      "StarterPlayerScripts": {
        "AgentsClient": { "$path": "packages/agents/src/client" }
      }
    }
  }
}
```

With this in place, require paths resolve as:

| Module | Require path |
| :--- | :--- |
| `ToolRegistry` / `Types` / `Constants` | `ReplicatedStorage.AgentsShared.*` |
| `AgentsAPI` (entry point) | `ServerScriptService.AgentsServer.AgentsAPI` |
| `TokenService` / `AgentService` / `ApiKeyStore` | `ServerScriptService.AgentsServer.*` |
| `AgentController` | `StarterPlayer.StarterPlayerScripts.AgentsClient.AgentController` |

---

## 12. Quick reference

| I want to... | Use | Side |
| :--- | :--- | :--- |
| Add a tool category | `AgentsAPI.registerCategory{ id, description }` | Server (boot) |
| Add a tool | `AgentsAPI.registerTool{ category, id, description, execute }` | Server (boot) |
| Grant AI tokens | `AgentsAPI.addToken(userId, amount)` | Server |
| Charge / check tokens | `AgentsAPI.deduct` / `canAfford` / `getBalance` | Server |
| Run a prompt | `AgentsAPI.process(player, prompt)` | Server |
| Provision the passphrase | `setPassphrase` intent (authorized player, in-game) | Client → Server |
| Provision / rotate the key | `setApiKey` intent (authorized player, in-game) | Client → Server |
| Provision the key out-of-band | `AgentsAPI.encryptForStorage(...)` + `SetAsync` | Server (admin) |
| Rename a chat thread | `renameChat` intent | Client → Server |
| Select a model | `setModel` intent (from `AVAILABLE_MODELS`) | Client |
| Read state for UI | `AgentController.getState()` / `onChanged(fn)` | Client |
| Send a user intent | `AgentRequestFunction:InvokeServer{ action = ... }` | Client |
