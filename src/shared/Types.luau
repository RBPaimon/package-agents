--!strict
-- Shared type definitions for the RBPaimon Agents package.
-- These types form the contract between the server-authoritative AI core and
-- the strictly read-only client. They live in Shared so both sides agree on
-- shape, but only the server ever holds authoritative values; the client
-- mirrors what it is told and treats every field as read-only.

-- Canonical lowercase identifiers used to address registry entries and chats.
export type CategoryId = string
export type ToolId = string
export type ChatId = string

-- A category groups related tools. Step 1 of the workflow picks one of these
-- from id + description alone (the cheap, narrow request).
export type Category = {
	id: CategoryId,
	description: string,
}

-- Arguments produced by the AI in step 2 and handed to a tool's execute fn.
-- Free-form JSON-shaped table; tools validate their own argument needs.
export type ToolArgs = { [string]: any }

-- Context passed to every tool execution. Gives tools the acting player and
-- the prompt/chat that triggered them without exposing networking internals.
export type ToolContext = {
	player: Player,
	userId: number,
	chatId: ChatId,
	prompt: string,
}

-- A registered tool. `execute` runs ONLY on the server (it may touch server
-- services / other package APIs) and returns any JSON-encodable result that is
-- fed back to the AI in step 3 to compose the final answer.
export type Tool = {
	id: ToolId,
	category: CategoryId,
	description: string,
	execute: (context: ToolContext, args: ToolArgs) -> any,
}

-- Token accounting for a single request, summed across all 3 workflow steps.
-- `input` = prompt_tokens, `output` = completion_tokens, `total` = total_tokens.
export type UsageStats = {
	input: number,
	output: number,
	total: number,
}

-- One message in the OpenRouter chat format, as the server sends it to the
-- model. Server-only in practice; it lives here so the workflow's prompt
-- builders and the HTTP client share one definition.
export type ChatTurn = {
	role: string, -- "system" | "user" | "assistant"
	content: string,
}

-- One line of conversation. `role` is "user" for the player's prompt and
-- "assistant" for the AI's final answer ("system" is reserved for notices).
export type ChatRole = "user" | "assistant" | "system"

export type ChatMessage = {
	role: ChatRole,
	content: string,
	timestamp: number,
}

-- A single chat thread. Players may hold several concurrently (Chat IDs). These
-- live only in server RAM and are never persisted.
export type ChatSession = {
	id: ChatId,
	title: string,
	messages: { ChatMessage },
	createdAt: number,
	updatedAt: number,
}

-- Lightweight chat descriptor sent to the client for the thread switcher.
-- The full message list is only ever sent for the *active* chat.
export type ChatSummary = {
	id: ChatId,
	title: string,
}

-- The complete read-only view handed to the client. The client renders this
-- and nothing else; it never computes balances, usage, or answers itself.
-- `model` is the player's selected OpenRouter model (validated server-side).
-- The three trailing flags are owned by the server's auth/secret layer:
--   * `isCreator`       — this player may provision secrets (place owner / admin);
--                          drives the in-GUI OpenRouter API-token button.
--   * `needsPassphrase` — an authorized player while the encryption passphrase is
--                          unprovisioned; drives the passphrase-entry overlay.
--   * `needsApiKey`     — an authorized player while the passphrase is set but the
--                          OpenRouter key is still missing; auto-opens the API-token
--                          modal (e.g. right after the passphrase is provisioned).
export type ClientState = {
	activeChatId: ChatId?,
	continueSession: boolean,
	tokenBalance: number,
	model: string,
	isCreator: boolean,
	needsPassphrase: boolean,
	needsApiKey: boolean,
	chats: { ChatSummary },
	messages: { ChatMessage }, -- messages of the active chat only
	lastUsage: UsageStats,
}

-- Messages pushed Server -> Client over the AgentSyncEvent RemoteEvent. A
-- tagged union; the client treats every payload as strictly read-only and
-- merely updates its mirror + GUI in response.
--   * "snapshot" replaces the client's whole view after any state change
--     (ask / new chat / switch chat / toggle). It carries the active chat's
--     messages, the chat list, usage and balance — the client renders it wholesale.
--   * "tokens" is a lightweight balance update used when another package grants
--     tokens while the player is idle (no snapshot otherwise pending).
export type SyncPayload =
	{ kind: "snapshot", state: ClientState }
	| { kind: "tokens", balance: number }

-- Result envelope returned by the AgentRequestFunction for an "ask" intent.
-- Carries the spec's (Final Answer, InputTokens, OutputTokens, TotalTokens).
export type AskResult = {
	ok: boolean,
	answer: string?,
	usage: UsageStats?,
	reason: string?, -- failure reason when ok == false
}

-- Generic acknowledgement for non-ask intents (newChat / switchChat / toggle).
export type AckResult = {
	ok: boolean,
	chatId: ChatId?,
	reason: string?,
}

return nil
