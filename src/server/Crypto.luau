--!strict
-- Crypto provides dependency-free symmetric encryption used to protect the
-- OpenRouter API key AT REST in the DataStore. The key is stored as ciphertext
-- (a Base64 string) and decrypted in memory on the server only; a raw DataStore
-- dump never reveals the plaintext key.
--
-- Scheme (keep it honest — this is defense-in-depth, not AES):
--   ciphertext = Base64( version | nonceLen | nonce | tag(4) | XOR-stream )
--   * A keyed xorshift PRNG, seeded from passphrase+nonce, produces the
--     keystream XOR'd with the plaintext. A fresh random nonce per call means
--     identical plaintexts encrypt differently.
--   * A 4-byte keyed tag (MAC) over nonce+plaintext lets decrypt detect a wrong
--     passphrase or tampered/corrupted ciphertext and refuse (returns nil).
--
-- THREAT MODEL: this guards the key against anyone who can read the DataStore
-- but not the server source. The passphrase is the one root secret; it MUST
-- live server-side only (ServerScriptService is never replicated to clients)
-- and MUST NOT be moved into `src/shared`. Swap in a stronger cipher here if
-- your threat model needs it — the public encrypt/decrypt contract is stable.

local Crypto = {}

local VERSION = 1
local NONCE_LENGTH = 8
local TAG_LENGTH = 4

-- ── Base64 ──────────────────────────────────────────────────────────────────
local ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local DECODE_MAP: { [number]: number } = {}
for index = 1, #ALPHABET do
	DECODE_MAP[string.byte(ALPHABET, index)] = index - 1
end

local function base64Encode(data: string): string
	local out: { string } = {}
	local n = #data
	local index = 1
	while index <= n do
		local haveB2 = index + 1 <= n
		local haveB3 = index + 2 <= n
		local b1 = string.byte(data, index)
		local b2 = if haveB2 then string.byte(data, index + 1) else 0
		local b3 = if haveB3 then string.byte(data, index + 2) else 0
		local triple = bit32.bor(bit32.lshift(b1, 16), bit32.lshift(b2, 8), b3)
		local c1 = bit32.band(bit32.rshift(triple, 18), 63)
		local c2 = bit32.band(bit32.rshift(triple, 12), 63)
		local c3 = bit32.band(bit32.rshift(triple, 6), 63)
		local c4 = bit32.band(triple, 63)
		table.insert(out, string.sub(ALPHABET, c1 + 1, c1 + 1))
		table.insert(out, string.sub(ALPHABET, c2 + 1, c2 + 1))
		table.insert(out, if haveB2 then string.sub(ALPHABET, c3 + 1, c3 + 1) else "=")
		table.insert(out, if haveB3 then string.sub(ALPHABET, c4 + 1, c4 + 1) else "=")
		index += 3
	end
	return table.concat(out)
end

local function base64Decode(text: string): string?
	local cleaned = (text:gsub("%s", ""))
	local n = #cleaned
	if n == 0 or n % 4 ~= 0 then
		return nil
	end
	local out: { string } = {}
	local index = 1
	while index <= n do
		local ch3 = string.sub(cleaned, index + 2, index + 2)
		local ch4 = string.sub(cleaned, index + 3, index + 3)
		local pad3 = ch3 == "="
		local pad4 = ch4 == "="
		local v1 = DECODE_MAP[string.byte(cleaned, index)]
		local v2 = DECODE_MAP[string.byte(cleaned, index + 1)]
		local v3 = if pad3 then 0 else DECODE_MAP[string.byte(cleaned, index + 2)]
		local v4 = if pad4 then 0 else DECODE_MAP[string.byte(cleaned, index + 3)]
		if v1 == nil or v2 == nil or v3 == nil or v4 == nil then
			return nil
		end
		local triple = bit32.bor(bit32.lshift(v1, 18), bit32.lshift(v2, 12), bit32.lshift(v3, 6), v4)
		table.insert(out, string.char(bit32.band(bit32.rshift(triple, 16), 255)))
		if not pad3 then
			table.insert(out, string.char(bit32.band(bit32.rshift(triple, 8), 255)))
		end
		if not pad4 then
			table.insert(out, string.char(bit32.band(triple, 255)))
		end
		index += 4
	end
	return table.concat(out)
end

-- ── Keyed PRNG (xorshift32) ──────────────────────────────────────────────────
local function xorshift32(state: number): number
	state = bit32.bxor(state, bit32.lshift(state, 13))
	state = bit32.bxor(state, bit32.rshift(state, 17))
	state = bit32.bxor(state, bit32.lshift(state, 5))
	return state
end

-- Folds a secret string into a non-zero 32-bit state (xorshift needs non-zero).
local function deriveState(secret: string): number
	local state = 0x9E3779B9
	for i = 1, #secret do
		state = bit32.bxor(state, string.byte(secret, i))
		state = xorshift32(state)
	end
	if state == 0 then
		state = 1
	end
	return state
end

-- Symmetric keystream cipher: XORing twice with the same secret round-trips.
local function keystreamXor(data: string, secret: string): string
	local state = deriveState(secret)
	local out: { string } = table.create(#data)
	for i = 1, #data do
		state = xorshift32(state)
		out[i] = string.char(bit32.bxor(string.byte(data, i), bit32.band(state, 0xFF)))
	end
	return table.concat(out)
end

-- 4-byte keyed authentication tag over `data`, bound to the passphrase.
local function mac(passphrase: string, data: string): string
	local state = deriveState(passphrase .. "|mac")
	for i = 1, #data do
		state = bit32.bxor(state, string.byte(data, i))
		state = xorshift32(state)
	end
	return string.char(
		bit32.band(bit32.rshift(state, 24), 0xFF),
		bit32.band(bit32.rshift(state, 16), 0xFF),
		bit32.band(bit32.rshift(state, 8), 0xFF),
		bit32.band(state, 0xFF)
	)
end

local rng = Random.new()
local function randomNonce(length: number): string
	local out: { string } = table.create(length)
	for i = 1, length do
		out[i] = string.char(rng:NextInteger(0, 255))
	end
	return table.concat(out)
end

-- Encrypts `plaintext` under `passphrase`, returning a Base64 string safe to
-- store in a DataStore. Use this to provision the OpenRouter key (see
-- ApiKeyStore.encryptForStorage).
function Crypto.encrypt(plaintext: string, passphrase: string): string
	assert(type(plaintext) == "string", "plaintext must be a string")
	assert(type(passphrase) == "string" and #passphrase > 0, "passphrase must be a non-empty string")

	local nonce = randomNonce(NONCE_LENGTH)
	local cipher = keystreamXor(plaintext, passphrase .. "|" .. nonce)
	local tag = mac(passphrase, nonce .. plaintext)
	local blob = string.char(VERSION) .. string.char(NONCE_LENGTH) .. nonce .. tag .. cipher
	return base64Encode(blob)
end

-- Decrypts a Base64 ciphertext produced by `encrypt`. Returns the plaintext, or
-- nil if the input is malformed, the passphrase is wrong, or the tag fails
-- (tampering / corruption). Never raises, so a bad stored value can't crash boot.
function Crypto.decrypt(encoded: string, passphrase: string): string?
	if type(encoded) ~= "string" or type(passphrase) ~= "string" or #passphrase == 0 then
		return nil
	end

	local blob = base64Decode(encoded)
	if blob == nil or #blob < 2 then
		return nil
	end

	local version = string.byte(blob, 1)
	local nonceLen = string.byte(blob, 2)
	if version ~= VERSION then
		return nil
	end

	local headerEnd = 2 + nonceLen
	if #blob < headerEnd + TAG_LENGTH then
		return nil
	end

	local nonce = string.sub(blob, 3, headerEnd)
	local tag = string.sub(blob, headerEnd + 1, headerEnd + TAG_LENGTH)
	local cipher = string.sub(blob, headerEnd + TAG_LENGTH + 1)

	local plaintext = keystreamXor(cipher, passphrase .. "|" .. nonce)
	if mac(passphrase, nonce .. plaintext) ~= tag then
		return nil
	end
	return plaintext
end

return Crypto
