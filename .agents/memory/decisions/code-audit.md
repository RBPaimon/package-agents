# Code structure audit

Scope: every file under `src/`. Rules: the owner's code-optimization rules (one reason to change,
effects at the edge, one-way dependencies, one home for each fact, clear flow). No behaviour change
is allowed in any step below. There is no Luau compiler, linter, or test runner in this repository,
so every step is proven by reading: each step names the exact lines that move and why the result is
equivalent.

## 1. Summary

- There is no single public entry point: other packages reach into `TokenService`, `AgentService`,
  `ApiKeyStore`, and the shared `ToolRegistry` directly, so every internal rename breaks consumers.
- `AgentService.process` is one ~190-line function that validates, builds three prompts, parses model
  replies, executes the tool, writes session memory, and charges tokens.
- The DataStore retry loop (`withRetry`) is copied verbatim into `TokenService`, `ApiKeyStore`, and
  `PassphraseStore`; a change to the backoff policy must be made three times.
- The whitespace-trim pattern `gsub("^%s*(.-)%s*$", "%1")` is written eight times across server and
  client.
- `AgentGui.mount` is a ~1,150-line function that builds every widget, owns every event handler, and
  renders state; it is the largest unit in the package.

## 2. Current structure

```
src/
├── server/                       ServerScriptService.Server (Script + child modules)
│   ├── init.server.luau          bootstrap: lifecycle + auth + request dispatcher   [!] mixed (auth, dispatch, wiring)
│   ├── AgentService.luau         3-step workflow                                    [!] god function process()
│   ├── OpenRouterClient.luau     HTTP to OpenRouter (effect edge)
│   ├── ApiKeyStore.luau          encrypted key load/provision                       [!] copy of withRetry
│   ├── PassphraseStore.luau      runtime passphrase                                 [!] copy of withRetry
│   ├── TokenService.luau         token balances + persistence                       [!] copy of withRetry
│   ├── SessionManager.luau       in-RAM chat sessions                               [!] trim x2, "New Chat" x2
│   ├── Validation.luau           pure amount/prompt checks                          [!] trim
│   ├── Crypto.luau               pure cipher + Base64
│   ├── ExampleTools.luau         seed catalogue
│   └── Networking.luau           remotes (creates instances at require time)
├── client/
│   ├── init.client.luau          client bootstrap
│   ├── AgentController.luau      read-only state mirror
│   └── AgentGui.luau             whole GUI                                          [!] ~1,150-line mount(), trim x3
└── shared/
    ├── Constants.luau
    ├── Types.luau
    └── ToolRegistry.luau
```

Dependency graph (server; `->` means "requires"; every server module also requires `Constants`):

```
init.server -> PassphraseStore, ApiKeyStore, TokenService, SessionManager,
               AgentService, Networking, ExampleTools
AgentService -> Validation, ApiKeyStore, TokenService, SessionManager,
                OpenRouterClient, ToolRegistry, Types            (fan-out 7)
OpenRouterClient -> ApiKeyStore
ApiKeyStore -> Crypto, PassphraseStore
TokenService -> Validation
SessionManager -> Types
Networking -> Types
ExampleTools -> ToolRegistry, Types
ToolRegistry -> Types
client: init.client -> AgentController, AgentGui ; AgentGui -> AgentController
```

No cycles. No upward edges (shared never requires server/client). Highest fan-in: `Constants`,
`Types`. Highest fan-out: `AgentService` (7) and `init.server` (7). Test coverage: none (no test
runner, no spec files).

## 3. Target structure

```
src/
├── server/                       server layer: authoritative logic and the effects it needs
│   ├── init.server.luau          bootstrap only: wires lifecycle, remotes, and the dispatcher
│   ├── AgentsAPI.luau            the one public entry point for server-side consumers
│   ├── AgentService.luau         orchestrates the 3-step workflow (calls the units below)
│   ├── WorkflowPrompts.luau      pure: builds the messages for each workflow step
│   ├── ModelReply.luau           pure: parses model replies (id matching, JSON, tool choice)
│   ├── Usage.luau                pure: zero and sum UsageStats
│   ├── Retry.luau                effect edge: bounded exponential-backoff retry
│   ├── OpenRouterClient.luau     effect edge: HTTP
│   ├── ApiKeyStore.luau / PassphraseStore.luau / TokenService.luau   persistence (use Retry)
│   ├── SessionManager.luau       in-RAM sessions
│   ├── Validation.luau / Crypto.luau   pure
│   ├── ExampleTools.luau / Networking.luau
└── client/                       read-only GUI (unchanged layout)
└── shared/                       types, constants, registry, and pure primitives both sides use
    └── Text.luau                 pure: string trimming
```

## 4. Steps

Each step is one commit and ships alone.

1. **Safety net.** No runner exists and none may be downloaded; each step is verified by reading the
   moved lines side by side. Risk: none (process only).
2. **Add `AgentsAPI`.** New `src/server/AgentsAPI.luau` that delegates to `ToolRegistry`,
   `TokenService`, `AgentService`, and `ApiKeyStore`. Nothing else changes; existing requires keep
   working. Risk: low. Proof: every function is a one-line delegate with the same signature.
3. **Extract `Retry`.** Move the identical `withRetry` from `TokenService`, `ApiKeyStore`, and
   `PassphraseStore` into `src/server/Retry.luau`; callers use `Retry.withRetry`. Risk: low. Proof:
   the three bodies are byte-identical, and the warn label format is unchanged.
4. **Extract `Text.trim`.** New `src/shared/Text.luau`; replace the eight inline trims. Risk: low.
   Proof: `trim` returns `(s:gsub(...))`, the same parenthesised single value.
5. **Extract `Usage`.** New `src/server/Usage.luau` with `zero()` and `accumulate()`; used by
   `AgentService` and `SessionManager`. Risk: low. Proof: identical field-wise code.
6. **Move `ChatTurn` into shared `Types`.** `OpenRouterClient` re-exports it so
   `OpenRouterClient.ChatTurn` keeps working. Risk: low (types only, no runtime effect).
7. **Extract `ModelReply`.** Move `matchId`, `extractJson`, and the step-2 tool-choice parsing out of
   `AgentService` into `src/server/ModelReply.luau`. Risk: low. Proof: moved verbatim; the
   tool-choice function returns the same `(toolId?, args)` the inline block computed.
8. **Extract `WorkflowPrompts`.** Move `describe`, `serializeResult`, the three step prompts, and the
   ChatMessage→ChatTurn mapping into `src/server/WorkflowPrompts.luau`. `AgentService` keeps every
   effect (SessionManager reads/writes, HTTP, tool execution, charging) in the original order.
   Risk: low. Proof: strings are moved verbatim; call order is unchanged.
9. **Name the default chat title.** One local constant in `SessionManager` for `"New Chat"` (used to
   create and to detect untitled chats). Risk: low.
10. **Later — extract `Authorization`.** Move `ADMIN_USER_IDS`, `isAuthorizedToProvision`, and
    `authFlagsFor` out of `init.server` into their own module. Deferred: README and the credential
    rule point owners at `init.server.luau` to edit `ADMIN_USER_IDS`, so this needs a docs change too.
11. **Later — table-driven request dispatcher.** Replace the `if action == ...` chain in
    `init.server` with a handler table. Deferred: it touches every client intent and cannot be
    exercised without Studio.
12. **Later — split `AgentGui.mount`.** One builder per region (upper, left, right, modals) plus a
    render function. Deferred: ~1,150 lines of UI with shared upvalues; not provable by reading
    alone.

## 5. Examples

Before (`TokenService`, `ApiKeyStore`, and `PassphraseStore` each held this):

```lua
local function withRetry(label: string, fn: () -> any): (boolean, any)
	for attempt = 1, Constants.MAX_RETRIES do
		local ok, result = pcall(fn)
		...
end
```

After:

```lua
local Retry = require(script.Parent:WaitForChild("Retry"))
local ok, value = Retry.withRetry("token load(" .. keyFor(userId) .. ")", function()
	return activeStore:GetAsync(keyFor(userId))
end)
```

Before (`AgentService.process`, step 2 parsing inline):

```lua
local decoded = extractJson(step2.content)
local chosenToolId: string? = nil
local args: Types.ToolArgs = {}
if decoded ~= nil then ... end
if chosenToolId == nil then
	chosenToolId = matchId(step2.content, toolIds)
end
```

After:

```lua
local chosenToolId, args = ModelReply.parseToolChoice(step2.content, idsOf(tools))
```

Before (consumer reaching into internals):

```lua
local TokenService = require(ServerScriptService.Server.TokenService)
TokenService.addToken(player.UserId, 500)
```

After:

```lua
local AgentsAPI = require(ServerScriptService.Server.AgentsAPI)
AgentsAPI.addToken(player.UserId, 500)
```

## 6. Not changing

- `Crypto.luau`: already pure, one responsibility, and changing it risks breaking stored ciphertext.
- `ApiKeyStore.init` inline retry loop: it differs from `withRetry` (success is decided inside the
  loop, and its warn text differs), so folding it in would change log output.
- `Networking.luau`: creates remotes at require time; moving that into an explicit `init()` changes
  boot order. `AgentsAPI` deliberately does not require it.
- `TokenService` persistence vs. balance logic: the split (a pure balance ledger and a persistence
  edge) is sound but touches `addToken`'s offline path; left for a later step with Studio testing.
- `AgentController.luau`, `init.client.luau`, `ExampleTools.luau`, `Constants.luau`, `Types.luau`
  (apart from `ChatTurn`), `ToolRegistry.luau`: small, single-purpose, no rule violations found.
- Client zero-usage literal in `AgentController`: the client cannot require server modules, and a
  one-line default does not justify a shared module.
- Performance: no measurements exist, so nothing is optimised.
