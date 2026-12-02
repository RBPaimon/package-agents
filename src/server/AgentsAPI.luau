--!strict
-- AgentsAPI is the single public entry point of the Agents package for
-- server-side consumers (other packages, admin scripts). Require this module
-- instead of reaching into the individual services:
--
--     local AgentsAPI = require(ServerScriptService.Server.AgentsAPI)
--     AgentsAPI.registerCategory({ id = "economy", description = "..." })
--     AgentsAPI.addToken(player.UserId, 500)
--
-- It holds no state and no logic of its own: every function delegates to the
-- service that owns the operation (ToolRegistry, TokenService, AgentService,
-- ApiKeyStore). It deliberately does not require Networking, so requiring the
-- API never creates remotes; the bootstrap (init.server) owns that wiring.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local AgentsShared = ReplicatedStorage:WaitForChild("AgentsShared")
local Types = require(AgentsShared:WaitForChild("Types"))
local ToolRegistry = require(AgentsShared:WaitForChild("ToolRegistry"))

local TokenService = require(script.Parent:WaitForChild("TokenService"))
local AgentService = require(script.Parent:WaitForChild("AgentService"))
local ApiKeyStore = require(script.Parent:WaitForChild("ApiKeyStore"))

export type Category = Types.Category
export type Tool = Types.Tool
export type ToolContext = Types.ToolContext
export type ToolArgs = Types.ToolArgs
export type AskResult = Types.AskResult
export type UsageStats = Types.UsageStats
export type CategoryOptions = ToolRegistry.CategoryOptions
export type ToolOptions = ToolRegistry.ToolOptions

local AgentsAPI = {}

-- ── Tools (ToolRegistry) ─────────────────────────────────────────────────────

-- Registers a tool category. Raises if the id is invalid or already registered.
function AgentsAPI.registerCategory(options: CategoryOptions): Category
	return ToolRegistry.registerCategory(options)
end

-- Registers a tool under an existing category. Raises if the category is
-- unknown or the tool id is already registered.
function AgentsAPI.registerTool(options: ToolOptions): Tool
	return ToolRegistry.registerTool(options)
end

-- Returns every registered category, in registration order.
function AgentsAPI.getCategories(): { Category }
	return ToolRegistry.getCategories()
end

-- Returns the tools registered under a category (empty if unknown).
function AgentsAPI.getToolsInCategory(categoryId: string): { Tool }
	return ToolRegistry.getToolsInCategory(categoryId)
end

-- Returns a tool by id, or nil if unknown.
function AgentsAPI.getTool(toolId: string): Tool?
	return ToolRegistry.getTool(toolId)
end

-- ── Tokens (TokenService) ────────────────────────────────────────────────────

-- Grants `amount` AI tokens to a player (e.g. after a purchase). Returns false
-- and a reason on a rejected amount.
function AgentsAPI.addToken(playerId: number, amount: number): (boolean, string?)
	return TokenService.addToken(playerId, amount)
end

-- Removes `amount` tokens. Fails without mutating on an insufficient balance.
function AgentsAPI.deduct(playerId: number, amount: number): (boolean, string?)
	return TokenService.deduct(playerId, amount)
end

-- True only when the player holds at least `amount` tokens.
function AgentsAPI.canAfford(playerId: number, amount: number): boolean
	return TokenService.canAfford(playerId, amount)
end

-- Returns the player's current balance (0 if they have no session).
function AgentsAPI.getBalance(playerId: number): number
	return TokenService.getBalance(playerId)
end

-- Subscribes to balance changes `(userId, balance)`. Returns an unsubscribe fn.
function AgentsAPI.onTokensChanged(listener: (number, number) -> ()): () -> ()
	return TokenService.onChanged(listener)
end

-- ── Workflow (AgentService) ──────────────────────────────────────────────────

-- Runs the 3-step workflow for one prompt and returns the answer and usage, or
-- ok = false with a reason. `bypassTokens` skips the token gate and charge.
function AgentsAPI.process(player: Player, prompt: string, bypassTokens: boolean?): AskResult
	return AgentService.process(player, prompt, bypassTokens)
end

-- ── API key (ApiKeyStore) ────────────────────────────────────────────────────

-- True when a decrypted OpenRouter key is cached and the AI can answer.
function AgentsAPI.isReady(): boolean
	return ApiKeyStore.isReady()
end

-- Encrypts a plaintext OpenRouter key into the ciphertext to store in the
-- config DataStore. Raises if the passphrase is not provisioned yet.
function AgentsAPI.encryptForStorage(plaintextKey: string): string
	return ApiKeyStore.encryptForStorage(plaintextKey)
end

return AgentsAPI
