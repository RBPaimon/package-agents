--!strict
-- Retry runs a yielding call (DataStore) with bounded exponential-backoff
-- retries: it waits RETRY_BASE * 2^(attempt - 1) seconds between attempts and
-- warns on each failure. It is the one home for the retry policy used by the
-- persistence modules (TokenService, ApiKeyStore, PassphraseStore).

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local AgentsShared = ReplicatedStorage:WaitForChild("AgentsShared")
local Constants = require(AgentsShared:WaitForChild("Constants"))

local Retry = {}

-- Runs `fn` with exponential-backoff retries. Returns (true, value) on success
-- or (false, nil) once retries are exhausted. `label` names the call in warnings.
function Retry.withRetry(label: string, fn: () -> any): (boolean, any)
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

return Retry
