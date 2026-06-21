--!strict
-- PassphraseStore owns the encryption passphrase used to decrypt the OpenRouter
-- API key. The passphrase is NOT hardcoded: it is provisioned at runtime by an
-- authorized player (entered through the GUI when missing) and persisted under
-- PASSPHRASE_DATASTORE_KEY in the global config DataStore, then cached in memory
-- on the server only.
--
-- This keeps the one root secret out of source control entirely: it never lives
-- in Git (it is typed in at runtime) and never replicates to clients (this
-- module is server-only, and the passphrase is only ever sent Client -> Server
-- once, by an authorized player, to set it).

local DataStoreService = game:GetService("DataStoreService")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local AgentsShared = ReplicatedStorage:WaitForChild("AgentsShared")
local Constants = require(AgentsShared:WaitForChild("Constants"))

local PassphraseStore = {}

-- Reject trivially weak passphrases at the provisioning boundary.
local MIN_PASSPHRASE_LENGTH = 8

local cached: string? = nil
local fetched = false

local function dataStore(): DataStore
	return DataStoreService:GetDataStore(Constants.CONFIG_DATASTORE)
end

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

-- Loads the passphrase from the DataStore into memory (bounded retries).
-- Returns true once a non-empty passphrase is cached. Safe to call again.
function PassphraseStore.init(): boolean
	local ok, value = withRetry("passphrase load", function()
		return dataStore():GetAsync(Constants.PASSPHRASE_DATASTORE_KEY)
	end)
	if ok then
		fetched = true
		if type(value) == "string" and #value > 0 then
			cached = value
			return true
		end
	end
	return false
end

-- True when a passphrase is cached and the key can be decrypted.
function PassphraseStore.isProvisioned(): boolean
	return cached ~= nil
end

-- True once a load has been attempted (so callers distinguish "loading" from
-- "loaded but unprovisioned").
function PassphraseStore.hasFetched(): boolean
	return fetched
end

-- Returns the cached passphrase, or nil. Server-only by design.
function PassphraseStore.get(): string?
	return cached
end

-- Provisions the passphrase for the first time. Refuses to overwrite an existing
-- one (so a late/contending caller cannot rotate or brick it), persists it with
-- an absence guard, then caches it. Authorization of the caller is enforced by
-- the request dispatcher BEFORE this is called — never trust the client.
function PassphraseStore.set(passphrase: string): (boolean, string?)
	if type(passphrase) ~= "string" then
		return false, "passphrase must be a string"
	end
	local trimmed = (passphrase:gsub("^%s*(.-)%s*$", "%1"))
	if #trimmed < MIN_PASSPHRASE_LENGTH then
		return false, string.format("passphrase must be at least %d characters", MIN_PASSPHRASE_LENGTH)
	end
	if cached ~= nil then
		return false, "passphrase already provisioned"
	end

	-- Persist only if absent. The callback captures any existing value so we can
	-- reconcile if another server provisioned first.
	local existing: string? = nil
	local committed = false
	local ok = select(1, withRetry("passphrase set", function()
		dataStore():UpdateAsync(Constants.PASSPHRASE_DATASTORE_KEY, function(old: any): any
			if type(old) == "string" and #old > 0 then
				existing = old
				return nil -- abort: do not overwrite an existing passphrase
			end
			committed = true
			return trimmed
		end)
		return nil
	end))

	if existing ~= nil then
		cached = existing
		return false, "passphrase already provisioned"
	end
	if not ok or not committed then
		return false, "could not store passphrase, please try again"
	end

	cached = trimmed
	return true
end

return PassphraseStore
