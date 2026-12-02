# RBPaimon Agents Library

Welcome to the **RBPaimon Agents Library**. This project is a reusable, tool-using
**AI agent system** designed to be shared across all places within the RBPaimon
organization. Other packages register tools into it; players ask questions; the
library decides which tool to use, runs it on the server, and returns a
human-readable answer.

It is built with a secure, exploit-proof, server-authoritative architecture. The
OpenRouter API key is stored **encrypted** and never leaves the server, and the
client is **purely read-only** — it observes state and updates the GUI, nothing more.

## 🌟 Key Features

* **Tool & Category Registry:** A strict in-house `ToolRegistry` (in `src/shared`)
  that any package registers categories and tools into. Duplicate ids raise; tools
  must belong to a registered category.
* **Cost-Saving 3-Step Workflow:** To minimise token spend the library never sends
  the whole tool catalogue at once. It narrows in stages — **Category Selection →
  Tool Selection → Execution & Final Answer** — and aggregates `prompt_tokens`,
  `completion_tokens`, and `total_tokens` across all three OpenRouter calls.
* **Secure, Encrypted API Key:** The OpenRouter key is never hardcoded. It is read
  **encrypted at rest** from the global DataStore (`AgentSystem`/`OpenRouterAPIKey`),
  decrypted server-side (`Crypto`/`ApiKeyStore`), and cached in memory only. The
  decryption **passphrase is also never hardcoded** — an authorized player (place
  owner / allowlist) provisions it once through an in-game modal (`PassphraseStore`).
* **In-GUI Token Provisioning:** The Universe creator (or an allowlisted admin) can
  set or rotate the OpenRouter token from the GUI: a creator-only button opens a
  token modal, and after the passphrase is set the modal **pops up automatically**
  if no key is stored yet. The token is encrypted before it is written and is
  re-authorized server-side. Creators can also use the AI **without spending tokens**.
* **Selectable Models:** Players choose the OpenRouter model from a GUI dropdown
  backed by a **server-side allowlist** (default `deepseek/deepseek-v4-flash`, plus
  `deepseek/deepseek-v4-pro`). The server validates every selection so a client can
  never request an unlisted model.
* **Player Token Economy:** A `TokenService` tracks the AI-usage tokens players
  spend to ask questions. Other packages (e.g. `economy`) grant tokens via the
  exported `TokenService.addToken(playerId, amount)`; usage is deducted per request.
* **In-Memory Sessions:** A `SessionManager` keeps chat memory in server RAM only.
  Chat history is **never persisted** — it is created fresh on join and discarded on
  leave or server restart. Supports multiple chat threads the player can switch
  between (a dropdown) and rename.
* **Read-Only Client Separation:** Strict boundaries where the client side is
  designed to be purely read-only, existing solely to observe state changes and
  update the GUI.
* **Rojo Integration:** A `default.project.json` routes modules to their correct
  Roblox DataModel locations (`ServerScriptService`, `StarterPlayerScripts`,
  `ReplicatedStorage.AgentsShared`).
* **AI-Assisted Workflow:** Pre-configured with `AGENTS.md`, `SKILLS.md`, and
  `CLAUDE.md` to enforce strict coding standards, Git workflows, and architectural
  rules for AI agents like Claude Code.

## 📁 Project Structure

* **`src/server/`** — Backend logic: `AgentsAPI` (the one public entry point for
  server-side consumers), `ApiKeyStore` + `Crypto` (encrypted key),
  `TokenService` (token economy), `SessionManager` (in-memory chat memory),
  `OpenRouterClient` (HTTP), `AgentService` (the 3-step workflow), `Networking`
  (server-authoritative remotes), and the bootstrap.
* **`src/client/`** — The read-only chat GUI: `AgentController` (mirrors server
  state) and `AgentGui`, a three-region panel — an **upper** agent-config bar
  (title + token balance, model dropdown, ON/OFF continue toggle with a hover
  tooltip, a chat-thread dropdown with inline rename, and — for the creator — the
  OpenRouter token button/modals), a **left** scrolling chat history with the
  usage readout, and a **right** wide multi-line prompt box + Send for long
  prompts. A sent prompt appears in the chat **instantly** (optimistically) while
  the input plays a **waiting animation** until the AI answers. The creator's
  balance shows as **Unlimited** (creators are never charged tokens).
* **`src/shared/`** — The bridge: `ToolRegistry`, `Types`, `Constants`, and the
  RemoteEvent/RemoteFunction names. **No secrets ever live here** (it replicates).
* **`aftman.toml`** — Pins toolchain versions (Rojo `rojo-rbx/rojo@7.7.0-rc.1`).

## 🤖 AI Agent Instructions

If you are an AI assistant (e.g., Claude Code), you MUST adhere to the following:
1. Read [AGENTS.md](AGENTS.md) and [SKILLS.md](SKILLS.md) before executing any task.
2. Keep ALL prompt handling, tool execution, token spend, and the API key on the
   **server**. The client is strictly read-only — it sends intents and renders
   server snapshots, nothing more.
3. Never hardcode the OpenRouter key; it is encrypted in the DataStore and
   decrypted server-side.
4. All commits must strictly follow the Conventional Commits specification in `AGENTS.md`.

## ⚙️ How a Request Flows

1. The client sends the prompt as an **intent** to the server (it never computes an answer).
2. **Step 1 — Category Selection:** the server sends the prompt + every category's
   id/description; the model replies with one category id.
3. **Step 2 — Tool Selection:** the server sends the prompt + that category's tools;
   the model replies with a tool id + JSON args.
4. **Step 3 — Execution & Answer:** the server runs the tool locally, sends the
   prompt + tool result back, and the model writes the final answer. Prior turns
   are included only when the player's "continue session" toggle is ON.
5. The server aggregates usage across the three calls, charges the player's tokens,
   appends the turn to session memory, and pushes a read-only snapshot to the client.

## 🔑 Provisioning the encrypted key (two runtime steps)

Nothing secret is hardcoded. Provision in this order:

**1. Set the encryption passphrase (in-game).** On first run no passphrase exists,
so the AI is disabled and an authorized player — the place owner (`game.CreatorId`)
or a `UserId` in `ADMIN_USER_IDS` (see `src/server/init.server.luau`) — is shown a
modal to enter one (min 8 chars). `PassphraseStore` stores it in the DataStore and
caches it server-side. It is never committed to source.

**2. Store the encrypted key.** Once the passphrase exists, the OpenRouter token
modal **pops up for the creator** so they can paste the key right there — the easiest
path. (`ApiKeyStore.provision` encrypts it, writes ciphertext to the DataStore, and
caches the plaintext server-side so the AI works immediately.) The creator can also
reopen that modal anytime via the **API Key** button in the GUI to rotate the token.

Alternatively, provision it out-of-band by running this once from a trusted
server-side admin script:

```lua
local ServerScriptService = game:GetService("ServerScriptService")
local DataStoreService = game:GetService("DataStoreService")
local ApiKeyStore = require(ServerScriptService.Server.ApiKeyStore)

local ciphertext = ApiKeyStore.encryptForStorage("sk-or-...")        -- encrypt first
DataStoreService:GetDataStore("AgentSystem"):SetAsync("OpenRouterAPIKey", ciphertext)
```

Either way the key is decrypted (or cached) server-side with the provisioned
passphrase; nothing secret is ever committed to source or sent to other players.

## 🎟️ Granting AI Tokens From Another Package

Go through the central `AgentsAPI` module (the individual services still work,
but `AgentsAPI` is the supported entry point):

```lua
local AgentsAPI = require(ServerScriptService.Server.AgentsAPI)
AgentsAPI.addToken(player.UserId, 500) -- e.g. after the player buys a token pack
```

## 🚀 Installation (For Place Repositories)

To integrate this library into your main place repository, add it as a Git submodule:

```bash
mkdir -p packages
git submodule add https://github.com/RBPaimon/agents.git packages/agents
```

Then map `packages/agents/src/{shared,server,client}` into your host Rojo project,
keeping the shared folder at `ReplicatedStorage.AgentsShared`. See
[`wiki/information/api.md`](wiki/information/api.md) for the full integration guide and public API.
