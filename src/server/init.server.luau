--!strict
-- Agents server bootstrap. Wires the authoritative AI core to player lifecycle
-- and the client transport:
--   * PassphraseStore: runtime-provisioned encryption passphrase (not hardcoded).
--   * ApiKeyStore   : loads + decrypts the OpenRouter key from the DataStore.
--   * TokenService  : per-player AI-token currency (load/save + grants).
--   * SessionManager: chat memory + per-player model selection.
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

local PassphraseStore = require(script:WaitForChild("PassphraseStore"))
local ApiKeyStore = require(script:WaitForChild("ApiKeyStore"))
local TokenService = require(script:WaitForChild("TokenService"))
local SessionManager = require(script:WaitForChild("SessionManager"))
local AgentService = require(script:WaitForChild("AgentService"))
local Networking = require(script:WaitForChild("Networking"))
local ExampleTools = require(script:WaitForChild("ExampleTools"))

-- Players permitted to provision the encryption passphrase via the GUI. By
-- default only the place owner (works for personal places) plus this allowlist.
-- For a GROUP place, game.CreatorId is the group id, so add owner/admin UserIds
-- here. Keep this server-side; never trust a client claim of being an admin.
local ADMIN_USER_IDS: { number } = {
	-- 123456789,
}

local function isAuthorizedToProvision(player: Player): boolean
	if game.CreatorType == Enum.CreatorType.User and player.UserId == game.CreatorId then
		return true
	end
	return table.find(ADMIN_USER_IDS, player.UserId) ~= nil
end

-- Resolves the auth/secret flags for a player's snapshot. Only an authorized
-- player (place owner / admin) is ever asked to provision secrets:
--   * needsPassphrase — the passphrase is still missing (drives that modal).
--   * needsApiKey     — the passphrase is set but the OpenRouter key is still
--                       missing after a load attempt (drives the API-token modal,
--                       e.g. right after the passphrase has been provisioned).
local function authFlagsFor(player: Player)
	local creator = isAuthorizedToProvision(player)
	local provisioned = PassphraseStore.isProvisioned()
	return {
		isCreator = creator,
		needsPassphrase = creator and not provisioned,
		needsApiKey = creator and provisioned and ApiKeyStore.hasFetched() and not ApiKeyStore.isReady(),
	}
end

-- Configure persistence and seed the built-in example tools. Other packages may
-- register their own categories/tools by requiring AgentsShared.ToolRegistry.
TokenService.setup()
SessionManager.setup()
ExampleTools.register()

-- Builds and pushes the player's current read-only snapshot (chats, active
-- messages, usage, balance, model, and the secret-provisioning prompts). The
-- single way client state is refreshed.
local function pushState(player: Player)
	local state = SessionManager.buildState(
		player.UserId,
		TokenService.getBalance(player.UserId),
		authFlagsFor(player)
	)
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
		-- AgentService validates the prompt, runs the workflow with the player's
		-- selected model, appends to memory and charges tokens (creators/admins
		-- are exempt). We then push the refreshed snapshot and return the result.
		local result = AgentService.process(player, payload.prompt, isAuthorizedToProvision(player))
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
	elseif action == "renameChat" then
		-- Rename a chat thread. SessionManager validates ownership and the title.
		local ok, reason = SessionManager.renameChat(userId, payload.chatId, payload.title)
		if not ok then
			return { ok = false, reason = reason }
		end
		pushState(player)
		return { ok = true, chatId = payload.chatId }
	elseif action == "setContinue" then
		-- Coerce to a strict boolean — never store a client-supplied truthy value.
		SessionManager.setContinue(userId, payload.enabled == true)
		pushState(player)
		return { ok = true }
	elseif action == "setModel" then
		-- The model is validated against the server-side allowlist.
		local ok, reason = SessionManager.setModel(userId, payload.model)
		if not ok then
			return { ok = false, reason = reason }
		end
		pushState(player)
		return { ok = true, model = payload.model }
	elseif action == "setPassphrase" then
		-- Provision the encryption passphrase. Authorization is re-checked here
		-- (never trust the client): only the place owner / allowlisted admins,
		-- and only while it is still unprovisioned.
		if not isAuthorizedToProvision(player) then
			return { ok = false, reason = "not authorized" }
		end
		local ok, reason = PassphraseStore.set(payload.passphrase)
		if not ok then
			pushState(player)
			return { ok = false, reason = reason }
		end
		-- Passphrase is set: try to load + decrypt the key now, then refresh. If no
		-- key is stored yet, the refreshed snapshot sets needsApiKey, which pops the
		-- API-token modal so the creator can provide the key in the same flow.
		task.spawn(function()
			ApiKeyStore.init()
			pushState(player)
		end)
		pushState(player)
		return { ok = true }
	elseif action == "setApiKey" then
		-- Provision/rotate the OpenRouter key from the GUI. Authorization is
		-- re-checked here (never trust the client); ApiKeyStore encrypts it with
		-- the provisioned passphrase and only ever stores ciphertext.
		if not isAuthorizedToProvision(player) then
			return { ok = false, reason = "not authorized" }
		end
		local ok, reason = ApiKeyStore.provision(payload.apiKey)
		pushState(player)
		if not ok then
			return { ok = false, reason = reason }
		end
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

-- Off the boot path: load the passphrase, then (if present) load+decrypt the
-- key. If the passphrase is missing, the AI stays disabled and authorized
-- players are prompted to provision it via the GUI.
task.spawn(function()
	PassphraseStore.init()
	if PassphraseStore.isProvisioned() then
		ApiKeyStore.init()
	else
		warn("[agents] Encryption passphrase not provisioned. An authorized player must enter it via the GUI.")
	end
	-- Refresh any players already in-game so the prompt (or its absence) shows.
	for _, player in Players:GetPlayers() do
		pushState(player)
	end
end)

for _, player in Players:GetPlayers() do
	task.spawn(onPlayerAdded, player)
end
Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(onPlayerRemoving)

print(string.format("[agents] Agent system online (default model: %s, read-only client).", Constants.DEFAULT_MODEL))
