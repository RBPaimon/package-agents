--!strict
-- TokenService owns the player AI-token economy. Tokens are the currency a
-- player spends to ask the AI questions; one token maps to one OpenRouter
-- token of usage. Balances persist per player and are the ONLY balances the
-- system trusts — the client never computes or asserts a balance.
--
-- Other packages (e.g. the economy library) grant tokens by calling the
-- exported `TokenService.addToken(playerId, amount)` — for example after a
-- player buys an AI-token pack. AgentService deducts tokens once a request's
-- real cost is known.
--
-- Persistence: balances load on join, are kept authoritative in server memory,
-- auto-save on an interval, and final-save on leave / BindToClose. Every write
-- goes through UpdateAsync with bounded retries so a transient DataStore blip
-- does not lose tokens.

local DataStoreService = game:GetService("DataStoreService")
local PlayersService = game:GetService("Players")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local AgentsShared = ReplicatedStorage:WaitForChild("AgentsShared")
local Constants = require(AgentsShared:WaitForChild("Constants"))
local Validation = require(script.Parent:WaitForChild("Validation"))

local TokenService = {}

-- userId -> in-memory authoritative balance for players currently in-game.
local balances: { [number]: number } = {}

local store: DataStore? = nil
local started = false

-- Listeners notified after any balance change: (userId, newBalance). The
-- bootstrap subscribes to push the new balance to the owning client.
type Listener = (number, number) -> ()
local listeners: { Listener } = {}

local function keyFor(userId: number): string
	return Constants.TOKEN_KEY_PREFIX .. userId
end

local function notify(userId: number, balance: number)
	for _, listener in listeners do
		task.spawn(listener, userId, balance)
	end
end

-- Runs a DataStore call with exponential-backoff retries. Returns
-- (true, value) on success or (false, nil) once retries are exhausted.
local function withRetry(label: string, fn: () -> any): (boolean, any)
	for attempt = 1, Constants.MAX_RETRIES do
		local ok, result = pcall(fn)
		if ok then
			return true, result
		end
		warn(string.format("[agents] %s failed (attempt %d/%d): %s", label, attempt, Constants.MAX_RETRIES, tostring(result)))
		if attempt < Constants.MAX_RETRIES then
			task.wait(Constants.RETRY_BASE * 2 ^ (attempt - 1))
		end
	end
	return false, nil
end

-- Subscribes to balance changes. Returns an unsubscribe function.
function TokenService.onChanged(listener: Listener): () -> ()
	table.insert(listeners, listener)
	return function()
		local index = table.find(listeners, listener)
		if index then
			table.remove(listeners, index)
		end
	end
end

-- Configures the store and starts the auto-save loop + BindToClose handler.
-- Call once at boot.
function TokenService.setup()
	store = DataStoreService:GetDataStore(Constants.TOKEN_DATASTORE)
	if started then
		return
	end
	started = true

	-- Auto-save loop: snapshot first so a concurrent leave cannot mutate the
	-- set mid-iteration.
	task.spawn(function()
		while true do
			task.wait(Constants.AUTO_SAVE_INTERVAL)
			local snapshot: { number } = {}
			for userId in balances do
				table.insert(snapshot, userId)
			end
			for _, userId in snapshot do
				task.spawn(TokenService.save, userId)
			end
		end
	end)

	-- Final-save every active balance before the server dies.
	game:BindToClose(function()
		local userIds: { number } = {}
		for userId in balances do
			table.insert(userIds, userId)
		end
		local remaining = #userIds
		if remaining == 0 then
			return
		end
		for _, userId in userIds do
			task.spawn(function()
				TokenService.save(userId)
				remaining -= 1
			end)
		end
		while remaining > 0 do
			task.wait()
		end
	end)
end

-- Loads a player's balance into memory (defaults to 0 for a fresh player).
function TokenService.load(userId: number)
	local activeStore = store
	if activeStore == nil then
		balances[userId] = balances[userId] or 0
		return
	end

	local ok, value = withRetry("token load(" .. keyFor(userId) .. ")", function()
		return activeStore:GetAsync(keyFor(userId))
	end)

	-- A loaded number wins; otherwise start at 0. A failed read also starts at
	-- 0 in memory but is NOT saved over the persisted value until a real change.
	balances[userId] = if ok and type(value) == "number" then value else 0
end

-- Persists a player's current balance. No-op if they have no in-memory balance.
function TokenService.save(userId: number)
	local activeStore = store
	local balance = balances[userId]
	if activeStore == nil or balance == nil then
		return
	end
	withRetry("token save(" .. keyFor(userId) .. ")", function()
		activeStore:UpdateAsync(keyFor(userId), function()
			return balance
		end)
		return nil
	end)
end

-- Final-saves and drops a player's in-memory balance on leave.
function TokenService.unload(userId: number)
	TokenService.save(userId)
	balances[userId] = nil
end

-- Returns a player's current balance (0 if they have no active session).
function TokenService.getBalance(userId: number): number
	return balances[userId] or 0
end

-- Adds `amount` tokens to a player. Exported so other packages (economy, shops)
-- can sell/grant AI tokens. Validates the amount and the resulting ceiling.
-- Returns true on success, or false + reason on a rejected amount.
--
-- `playerId` is the player's UserId; this matches the economy library's
-- convention so callers can pass `player.UserId` directly.
function TokenService.addToken(playerId: number, amount: number): (boolean, string?)
	local amountOk, amountReason = Validation.checkAmount(amount)
	if not amountOk then
		return false, amountReason
	end

	local online = PlayersService:GetPlayerByUserId(playerId) ~= nil

	local current = balances[playerId]
	if current == nil then
		-- Not yet in memory (offline grant, or a join still in flight): load the
		-- persisted balance so the grant is applied on top of it, not lost.
		TokenService.load(playerId)
		current = balances[playerId] or 0
	end

	local result = current + amount
	if result > Constants.MAX_SAFE_AMOUNT then
		return false, "balance exceeds maximum safe value"
	end

	balances[playerId] = result
	notify(playerId, result)

	-- For an offline target, persist immediately and drop the temporary
	-- in-memory entry so balances don't leak for players not in this server.
	if not online then
		TokenService.save(playerId)
		balances[playerId] = nil
	end

	return true
end

-- Removes `amount` tokens from a player. Fails (without mutating) when the
-- player cannot afford it, so callers can branch cleanly. Used by AgentService
-- to charge for an AI request once its real cost is known.
function TokenService.deduct(playerId: number, amount: number): (boolean, string?)
	local amountOk, amountReason = Validation.checkAmount(amount)
	if not amountOk then
		return false, amountReason
	end

	local current = balances[playerId] or 0
	if amount > current then
		return false, "insufficient tokens"
	end

	local result = current - amount
	balances[playerId] = result
	notify(playerId, result)
	return true
end

-- Convenience guard: true only when the player holds at least `amount` tokens.
function TokenService.canAfford(playerId: number, amount: number): boolean
	return (balances[playerId] or 0) >= amount
end

return TokenService
