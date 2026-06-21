--!strict
-- ApiKeyStore is the secure source of the OpenRouter API key. The key is NEVER
-- hardcoded and NEVER replicated to clients. It is stored ENCRYPTED AT REST in
-- the global DataStore and decrypted in memory on the server only:
--
--     local ciphertext = DataStoreService:GetDataStore("AgentSystem")
--         :GetAsync("OpenRouterAPIKey")          -- Base64 ciphertext, not plaintext
--     local key = Crypto.decrypt(ciphertext, ENCRYPTION_PASSPHRASE)
--
-- Operators provision the key out-of-band with a one-off admin script that
-- encrypts the plaintext first, so the key never lives in source control AND a
-- DataStore dump never reveals it:
--
--     local cipher = ApiKeyStore.encryptForStorage("sk-or-...")
--     DataStoreService:GetDataStore("AgentSystem"):SetAsync("OpenRouterAPIKey", cipher)
--
-- Everything that needs the key (OpenRouterClient) reads the decrypted value
-- from here; this module is the only place the plaintext key is held, and it
-- exists solely on the server.

local DataStoreService = game:GetService("DataStoreService")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local AgentsShared = ReplicatedStorage:WaitForChild("AgentsShared")
local Constants = require(AgentsShared:WaitForChild("Constants"))
local Crypto = require(script.Parent:WaitForChild("Crypto"))

local ApiKeyStore = {}

-- The one root secret used to decrypt the stored key. It MUST stay server-side:
-- this module lives under ServerScriptService and is never replicated to
-- clients. CHANGE THIS before shipping, and NEVER move it into `src/shared`
-- (which IS replicated) or the client. Rotating it means re-encrypting and
-- re-storing the key with the new passphrase.
local ENCRYPTION_PASSPHRASE = "change-me-agents-openrouter-passphrase-v1"

-- Cached plaintext key. nil until a successful fetch+decrypt; never exposed
-- off the server.
local cachedKey: string? = nil
local fetched = false

-- Loads (or reloads) the key from the global DataStore with bounded retries and
-- decrypts it. Returns true once a non-empty key is cached. Safe to call again.
function ApiKeyStore.init(): boolean
	local store = DataStoreService:GetDataStore(Constants.CONFIG_DATASTORE)

	for attempt = 1, Constants.MAX_RETRIES do
		local ok, value = pcall(function()
			return store:GetAsync(Constants.API_KEY_DATASTORE_KEY)
		end)

		if ok then
			fetched = true
			if type(value) == "string" and #value > 0 then
				-- Stored value is ciphertext; decrypt with the server-only
				-- passphrase. A nil result means the value is not encrypted with
				-- this passphrase (or was tampered with) — refuse it rather than
				-- treating raw bytes as a key.
				local decrypted = Crypto.decrypt(value, ENCRYPTION_PASSPHRASE)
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
			-- The call succeeded but no key is provisioned: stop retrying and
			-- warn loudly. The AI stays offline until a key is set.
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
-- written to the DataStore. Run this once from a trusted server-side admin
-- script to provision/rotate the key; never commit the plaintext.
function ApiKeyStore.encryptForStorage(plaintextKey: string): string
	return Crypto.encrypt(plaintextKey, ENCRYPTION_PASSPHRASE)
end

-- Returns the cached plaintext key, or nil if none is loaded. Server-only.
function ApiKeyStore.get(): string?
	return cachedKey
end

-- True when a usable key is cached and the AI can make requests.
function ApiKeyStore.isReady(): boolean
	return cachedKey ~= nil
end

-- True once a fetch has been attempted (success or "no/invalid key"), so
-- callers can distinguish "still loading" from "loaded but unconfigured".
function ApiKeyStore.hasFetched(): boolean
	return fetched
end

return ApiKeyStore
