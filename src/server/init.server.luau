--!strict
-- Agents server bootstrap. Wires the authoritative AI core to player lifecycle
-- and the client transport:
--   * ApiKeyStore   : loads + decrypts the OpenRouter key from the DataStore.
--   * TokenService  : per-player AI-token currency (load/save + grants).
--   * SessionManager: chat memory with the 1-minute cross-server restore window.
--   * AgentService  : the 3-step OpenRouter workflow.
--   * Networking    : the read-only sync event + the inbound request function.
--
-- The client is strictly read-only: every inbound request is validated here
-- against server-authoritative state before anything mutates, and the client
-- only ever receives snapshots it renders.

local Players = game:GetService("Players")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local AgentsShared = ReplicatedStorage:WaitForChild("AgentsShared")
local Constants = require(AgentsShared:WaitForChild("Constants"))

local ApiKeyStore = require(script:WaitForChild("ApiKeyStore"))
local TokenService = require(script:WaitForChild("TokenService"))
local SessionManager = require(script:WaitForChild("SessionManager"))
local AgentService = require(script:WaitForChild("AgentService"))
local Networking = require(script:WaitForChild("Networking"))
local ExampleTools = require(script:WaitForChild("ExampleTools"))

-- Configure persistence and seed the built-in example tools. Other packages may
-- register their own categories/tools by requiring AgentsShared.ToolRegistry.
TokenService.setup()
SessionManager.setup()
ExampleTools.register()

-- Builds and pushes the player's current read-only snapshot (chats, active
-- messages, usage, balance). The single way client state is refreshed.
local function pushState(player: Player)
	local state = SessionManager.buildState(player.UserId, TokenService.getBalance(player.UserId))
	if state then
		Networking.pushSnapshot(player, state)
	end
end

-- ── Inbound intents (validated; the client is never trusted) ─────────────────
Networking.onRequest(function(player: Player, payload: { [string]: any }): any
	local userId = player.UserId
	if not SessionManager.hasSession(userId) then
		return { ok = false, reason = "session not ready" }
	end

	local action = payload.action

	if action == "ask" then
		-- AgentService validates the prompt, runs the workflow, appends to
		-- memory and charges tokens. We then push the refreshed snapshot so the
		-- read-only client renders the new turn, and return the spec's
		-- (answer, input, output, total) to the caller.
		local result = AgentService.process(player, payload.prompt)
		pushState(player)
		return result
	elseif action == "newChat" then
		local chatId, reason = SessionManager.newChat(userId)
		if chatId == nil then
			return { ok = false, reason = reason }
		end
		pushState(player)
		return { ok = true, chatId = chatId }
	elseif action == "switchChat" then
		local ok, reason = SessionManager.switchChat(userId, payload.chatId)
		if not ok then
			return { ok = false, reason = reason }
		end
		pushState(player)
		return { ok = true, chatId = payload.chatId }
	elseif action == "cycleChat" then
		local chatId, reason = SessionManager.cycleChat(userId)
		if chatId == nil then
			return { ok = false, reason = reason }
		end
		pushState(player)
		return { ok = true, chatId = chatId }
	elseif action == "setContinue" then
		-- Coerce to a strict boolean — never store a client-supplied truthy value.
		SessionManager.setContinue(userId, payload.enabled == true)
		pushState(player)
		return { ok = true }
	elseif action == "getState" then
		pushState(player)
		return { ok = true }
	end

	return { ok = false, reason = "unknown action" }
end)

-- The client's no-argument "resend my state" request.
Networking.onSnapshotRequest(pushState)

-- Push balance changes (including grants from other packages via addToken) to
-- the owning client if they are in this server.
TokenService.onChanged(function(userId: number, balance: number)
	local player = Players:GetPlayerByUserId(userId)
	if player then
		Networking.pushTokens(player, balance)
	end
end)

-- ── Player lifecycle ─────────────────────────────────────────────────────────
local function onPlayerAdded(player: Player)
	TokenService.load(player.UserId)
	SessionManager.load(player)

	-- The player may have left while a DataStore call yielded; persist and drop.
	if player.Parent ~= Players then
		SessionManager.unload(player.UserId)
		TokenService.unload(player.UserId)
		return
	end

	pushState(player)
end

local function onPlayerRemoving(player: Player)
	SessionManager.unload(player.UserId)
	TokenService.unload(player.UserId)
end

-- Load the OpenRouter key off the boot path; asks before it is ready return a
-- friendly "not configured yet" rather than blocking startup.
task.spawn(ApiKeyStore.init)

for _, player in Players:GetPlayers() do
	task.spawn(onPlayerAdded, player)
end
Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(onPlayerRemoving)

print(string.format("[agents] Agent system online (model: %s, read-only client).", Constants.OPENROUTER_MODEL))
