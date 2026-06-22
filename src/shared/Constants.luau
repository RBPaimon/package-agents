--!strict
-- Centralised constants shared across server and client. Keeping these in
-- Shared prevents magic strings from drifting between the secure server core
-- (DataStores, OpenRouter HTTP) and the RemoteEvent/RemoteFunction transport.
--
-- NOTE: nothing secret lives here. The OpenRouter API key is NEVER hardcoded;
-- it is fetched at runtime from the global DataStore (see ApiKeyStore) and kept
-- server-side only. This file is replicated to clients, so treat it as public.

local Constants = {
	-- ── Remote instance names (created by the server under AgentsShared) ──
	-- The client waits for these by name; it never creates them.
	SYNC_EVENT = "AgentSyncEvent", -- RemoteEvent, Server -> Client state pushes
	REQUEST_FUNCTION = "AgentRequestFunction", -- RemoteFunction, Client -> Server intents

	-- ── Secure OpenRouter configuration (server-only at runtime) ──
	-- The API key is read from DataStoreService:GetDataStore(CONFIG_DATASTORE)
	-- :GetAsync(API_KEY_DATASTORE_KEY) once at boot and cached in memory. The
	-- stored value is ENCRYPTED at rest (Base64 ciphertext) and decrypted
	-- server-side by ApiKeyStore via the Crypto module — never plaintext.
	CONFIG_DATASTORE = "AgentSystem",
	API_KEY_DATASTORE_KEY = "OpenRouterAPIKey",
	-- The encryption passphrase is NOT hardcoded. It is provisioned at runtime
	-- (an authorized player enters it via the GUI when missing) and stored under
	-- this key in the CONFIG_DATASTORE, then cached server-side by PassphraseStore.
	PASSPHRASE_DATASTORE_KEY = "EncryptionPassphrase",

	-- OpenRouter HTTP endpoint. The model is chosen per player from the allowlist
	-- below (validated server-side); DEFAULT_MODEL seeds new sessions. A cheaper
	-- model keeps the per-question token cost low.
	OPENROUTER_URL = "https://openrouter.ai/api/v1/chat/completions",
	DEFAULT_MODEL = "deepseek/deepseek-v4-flash",
	-- The set of models the client may select. The server rejects anything not in
	-- this list, so a client can never smuggle in an arbitrary/expensive model.
	AVAILABLE_MODELS = table.freeze({
		"deepseek/deepseek-v4-flash",
		"deepseek/deepseek-v4-pro",
		"openai/gpt-4o-mini",
	}),
	-- Optional attribution headers OpenRouter recommends; harmless if unused.
	OPENROUTER_REFERER = "https://github.com/RBPaimon/agents",
	OPENROUTER_TITLE = "RBPaimon Agents",

	-- ── Session persistence (SessionManager) ──
	-- Chat memory lives in server RAM while the player is in-game. On leave it
	-- is snapshotted to this DataStore with an os.time() timestamp; on rejoin it
	-- is restored only if it is younger than SESSION_RESTORE_WINDOW seconds.
	SESSION_DATASTORE = "AgentSessions_v1",
	SESSION_KEY_PREFIX = "Player_",
	SESSION_RESTORE_WINDOW = 60, -- seconds; stale sessions are discarded

	-- ── Token economy (TokenService) ──
	-- AI usage tokens are the currency players spend to ask questions. Balances
	-- persist in this DataStore; other packages (e.g. economy) grant tokens via
	-- TokenService.addToken.
	TOKEN_DATASTORE = "AgentTokens_v1",
	TOKEN_KEY_PREFIX = "Player_",
	-- A player must hold at least this many tokens to start a request. The exact
	-- cost (total OpenRouter tokens used) is deducted once the answer is ready.
	MIN_TOKENS_TO_ASK = 1,

	-- ── DataStore / HTTP resilience ──
	-- Failed calls are retried with exponential backoff: BASE * 2^(attempt-1).
	MAX_RETRIES = 4,
	RETRY_BASE = 1,

	-- How often (seconds) active token balances are auto-saved.
	AUTO_SAVE_INTERVAL = 60,

	-- ── Input bounds enforced on the server (never trust the client) ──
	MAX_PROMPT_LENGTH = 1000, -- characters; longer prompts are rejected
	MAX_CHATS_PER_PLAYER = 8, -- cap on concurrent chat threads
	MAX_MESSAGES_PER_CHAT = 50, -- ring-buffer cap on stored history
	MAX_CONTEXT_MESSAGES = 10, -- prior turns sent when "continue session" is ON
	MAX_CHAT_TITLE_LENGTH = 40, -- cap on a player-supplied chat rename

	-- Numeric guard rails for token amounts (doubles lose integer precision
	-- beyond 2^53; stay well under).
	MIN_TOKEN_AMOUNT = 0,
	MAX_SAFE_AMOUNT = 2 ^ 53 - 1,
}

table.freeze(Constants)

return Constants
