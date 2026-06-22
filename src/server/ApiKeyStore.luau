--!strict
-- ApiKeyStore is the secure source of the OpenRouter API key. The key is NEVER
-- hardcoded and NEVER replicated to clients. It is stored ENCRYPTED AT REST in
-- the global DataStore and decrypted in memory on the server only:
--
--     local ciphertext = DataStoreService:GetDataStore("AgentSystem")
--         :GetAsync("OpenRouterAPIKey")          -- Base64 ciphertext, not plaintext
--     local key = Crypto.decrypt(ciphertext, PassphraseStore.get())
--
-- The decryption passphrase is itself NOT hardcoded — it is provisioned at
-- runtime (an authorized player types it into the GUI) and held by PassphraseStore.
--
-- Operators provision the key out-of-band with a one-off admin script that
-- encrypts the plaintext first (after the passphrase exists), so the key never
-- lives in source control AND a DataStore dump never reveals it:
--
--     local cipher = ApiKeyStore.encryptForStorage("sk-or-...")
--     DataStoreService:GetDataStore("AgentSystem"):SetAsync("OpenRouterAPIKey", cipher)
--
-- Everything that needs the key (OpenRouterClient) reads the decrypted value
-- from here; this module is the only place the plaintext key is held.

local DataStoreService = game:GetService("DataStoreService")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local AgentsShared = ReplicatedStorage:WaitForChild("AgentsShared")
local Constants = require(AgentsShared:WaitForChild("Constants"))
local Crypto = require(script.Parent:WaitForChild("Crypto"))
local PassphraseStore = require(script.Parent:WaitForChild("PassphraseStore"))

local ApiKeyStore = {}

-- Cached plaintext key. nil until a successful fetch+decrypt; never exposed
-- off the server.
local cachedKey: string? = nil
local fetched = false

-- Upper bound for an in-GUI key entry (OpenRouter keys are well under this);
-- guards against a client posting an oversized blob to the DataStore.
local MAX_API_KEY_LENGTH = 256

-- Bounded-retry wrapper for DataStore writes. (false, nil) once exhausted.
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

-- Loads (or reloads) the key from the global DataStore with bounded retries and
-- decrypts it with the runtime-provisioned passphrase. Returns true once a
-- non-empty key is cached. Safe to call again (e.g. right after the passphrase
-- is provisioned).
function ApiKeyStore.init(): boolean
	local passphrase = PassphraseStore.get()
	if passphrase == nil then
		-- No passphrase yet: the key cannot be decrypted. The AI stays disabled
		-- until an authorized player provisions the passphrase via the GUI.
		return false
	end

	local store = DataStoreService:GetDataStore(Constants.CONFIG_DATASTORE)

	for attempt = 1, Constants.MAX_RETRIES do
		local ok, value = pcall(function()
			return store:GetAsync(Constants.API_KEY_DATASTORE_KEY)
		end)

		if ok then
			fetched = true
			if type(value) == "string" and #value > 0 then
				-- Stored value is ciphertext; decrypt with the provisioned
				-- passphrase. A nil result means the value is not encrypted with
				-- this passphrase (or was tampered with) — refuse it.
				local decrypted = Crypto.decrypt(value, passphrase)
				if decrypted ~= nil and #decrypted > 0 then
					cachedKey = decrypted
					print("[agents] OpenRouter API key loaded and decrypted from the AgentSystem DataStore.")
					return true
				end
				warn(
					"[agents] Stored OpenRouter key failed to decrypt (wrong passphrase, or it was not encrypted via "
						.. "ApiKeyStore.encryptForStorage). The AI is disabled until a valid encrypted key is provisioned."
				)
				return false
			end
			warn(
				string.format(
					"[agents] No OpenRouter API key found at %s:%s. Provision an ENCRYPTED key (see ApiKeyStore.encryptForStorage); the AI is disabled until then.",
					Constants.CONFIG_DATASTORE,
					Constants.API_KEY_DATASTORE_KEY
				)
			)
			return false
		end

		warn(string.format("[agents] failed to read OpenRouter API key (attempt %d/%d): %s", attempt, Constants.MAX_RETRIES, tostring(value)))
		if attempt < Constants.MAX_RETRIES then
			task.wait(Constants.RETRY_BASE * 2 ^ (attempt - 1))
		end
	end

	return false
end

-- Encrypts a plaintext OpenRouter key into the Base64 ciphertext that must be
-- written to the DataStore. Requires the passphrase to be provisioned first.
-- Run this once from a trusted server-side admin script to provision/rotate the
-- key; never commit the plaintext.
function ApiKeyStore.encryptForStorage(plaintextKey: string): string
	local passphrase = PassphraseStore.get()
	assert(passphrase ~= nil, "cannot encrypt the key before the passphrase is provisioned")
	return Crypto.encrypt(plaintextKey, passphrase)
end

-- Encrypts and stores a new OpenRouter key, then caches the plaintext in memory
-- so the AI is usable immediately. This is the in-GUI path an authorized player
-- uses to set or rotate the key; it requires the passphrase to be provisioned
-- first and only ever writes ciphertext (never plaintext) to the DataStore.
-- Authorization of the caller is enforced by the request dispatcher BEFORE this
-- is called — never trust the client.
function ApiKeyStore.provision(plaintextKey: string): (boolean, string?)
	if type(plaintextKey) ~= "string" then
		return false, "API key must be a string"
	end
	local trimmed = (plaintextKey:gsub("^%s*(.-)%s*$", "%1"))
	if #trimmed == 0 then
		return false, "API key is empty"
	end
	if #trimmed > MAX_API_KEY_LENGTH then
		return false, string.format("API key exceeds %d characters", MAX_API_KEY_LENGTH)
	end
	local passphrase = PassphraseStore.get()
	if passphrase == nil then
		return false, "set the encryption passphrase first"
	end

	local ciphertext = Crypto.encrypt(trimmed, passphrase)
	local store = DataStoreService:GetDataStore(Constants.CONFIG_DATASTORE)
	local stored = select(1, withRetry("api key provision", function()
		store:UpdateAsync(Constants.API_KEY_DATASTORE_KEY, function()
			return ciphertext
		end)
		return nil
	end))
	if not stored then
		return false, "could not store the API key, please try again"
	end

	-- Cache the plaintext we just stored (no need to re-read and decrypt it).
	cachedKey = trimmed
	fetched = true
	return true, nil
end

-- Returns the cached plaintext key, or nil if none is loaded. Server-only.
function ApiKeyStore.get(): string?
	return cachedKey
end

-- True when a usable key is cached and the AI can make requests.
function ApiKeyStore.isReady(): boolean
	return cachedKey ~= nil
end

-- True once a fetch has been attempted (success or "no/invalid key").
function ApiKeyStore.hasFetched(): boolean
	return fetched
end

return ApiKeyStore
