---
name: project-src-server-index
description: Index of src/server/ — the files under `src/server/`.
---

# Project Src Server Index

**Scope:** `src/server/`
**Parent:** [project-src-index](project-src-index.md)

## src/server/

| File | Purpose |
|---|---|
| [`src/server/AgentService.luau`](../../src/server/AgentService.luau) | Orchestrates the 3-step OpenRouter workflow for one prompt, including session writes and token charging. |
| [`src/server/AgentsAPI.luau`](../../src/server/AgentsAPI.luau) | Central public entry point for server-side consumers; delegates to ToolRegistry, TokenService, AgentService, and ApiKeyStore. |
| [`src/server/ApiKeyStore.luau`](../../src/server/ApiKeyStore.luau) | Loads, decrypts, provisions, and caches the encrypted OpenRouter API key server-side. |
| [`src/server/Crypto.luau`](../../src/server/Crypto.luau) | Dependency-free symmetric cipher (Base64, keyed keystream, integrity tag) for the API key at rest. |
| [`src/server/ExampleTools.luau`](../../src/server/ExampleTools.luau) | Registers the built-in seed categories and tools that show how packages register their own. |
| [`src/server/ModelReply.luau`](../../src/server/ModelReply.luau) | Pure parsing of model replies: id matching, embedded JSON extraction, and step-2 tool choice. |
| [`src/server/Networking.luau`](../../src/server/Networking.luau) | Creates the sync RemoteEvent and request RemoteFunction and exposes push and handler-wiring helpers. |
| [`src/server/OpenRouterClient.luau`](../../src/server/OpenRouterClient.luau) | Sole owner of HTTP calls to OpenRouter, returning normalised content and usage. |
| [`src/server/PassphraseStore.luau`](../../src/server/PassphraseStore.luau) | Loads, provisions once, and caches the runtime encryption passphrase. |
| [`src/server/Retry.luau`](../../src/server/Retry.luau) | Bounded exponential-backoff retry wrapper for DataStore calls. |
| [`src/server/SessionManager.luau`](../../src/server/SessionManager.luau) | Owns per-player chat sessions, model selection, and client-state snapshots in server RAM only. |
| [`src/server/TokenService.luau`](../../src/server/TokenService.luau) | Owns player AI-token balances, their persistence, and change notifications. |
| [`src/server/Usage.luau`](../../src/server/Usage.luau) | Pure UsageStats arithmetic: an empty tally and in-place accumulation. |
| [`src/server/Validation.luau`](../../src/server/Validation.luau) | Pure validation of token amounts and player prompts. |
| [`src/server/WorkflowPrompts.luau`](../../src/server/WorkflowPrompts.luau) | Pure builders for the messages sent to the model at each workflow step. |
| [`src/server/init.server.luau`](../../src/server/init.server.luau) | Server bootstrap: wires player lifecycle, provisioning authorization, the request dispatcher, and state pushes. |
