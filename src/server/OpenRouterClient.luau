--!strict
-- OpenRouterClient is the single owner of HTTP traffic to OpenRouter. It wraps
-- HttpService:RequestAsync, injects the decrypted API key from ApiKeyStore, and
-- normalises the response into (content, usage). Every other module talks to
-- the AI through here, so the key and the wire format live in exactly one place.
--
-- Each call returns either (true, completion) or (false, reason). The completion
-- carries the assistant text plus the per-call token usage parsed from the API,
-- which AgentService sums across the 3 workflow steps.

local HttpService = game:GetService("HttpService")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local AgentsShared = ReplicatedStorage:WaitForChild("AgentsShared")
local Constants = require(AgentsShared:WaitForChild("Constants"))
local Types = require(AgentsShared:WaitForChild("Types"))
local ApiKeyStore = require(script.Parent:WaitForChild("ApiKeyStore"))

type UsageStats = Types.UsageStats

-- One message in the OpenRouter chat format (defined in shared Types; re-exported
-- so `OpenRouterClient.ChatTurn` keeps working).
export type ChatTurn = Types.ChatTurn

-- Normalised successful completion.
export type Completion = {
	content: string,
	usage: UsageStats,
}

local OpenRouterClient = {}

-- Coerces a possibly-missing usage field to a number (the API always sends
-- these, but we never trust an external payload's shape).
local function num(value: any): number
	return if type(value) == "number" then value else 0
end

-- Sends a chat completion request. `temperature` defaults low so the selection
-- steps (1 and 2) are as deterministic as possible. `model` selects the
-- OpenRouter model; the caller passes the player's validated choice, falling
-- back to the configured default.
function OpenRouterClient.chat(messages: { ChatTurn }, temperature: number?, model: string?): (boolean, any)
	local key = ApiKeyStore.get()
	if key == nil then
		return false, "OpenRouter API key is not configured"
	end

	local body = HttpService:JSONEncode({
		model = model or Constants.DEFAULT_MODEL,
		messages = messages,
		temperature = temperature or 0.2,
	})

	for attempt = 1, Constants.MAX_RETRIES do
		local ok, response = pcall(function()
			return HttpService:RequestAsync({
				Url = Constants.OPENROUTER_URL,
				Method = "POST",
				Headers = {
					["Content-Type"] = "application/json",
					["Authorization"] = "Bearer " .. key,
					-- OpenRouter attribution headers (optional but recommended).
					["HTTP-Referer"] = Constants.OPENROUTER_REFERER,
					["X-Title"] = Constants.OPENROUTER_TITLE,
				},
				Body = body,
			})
		end)

		if ok and type(response) == "table" then
			if response.Success and response.StatusCode == 200 then
				local decoded: any = nil
				local decodeOk = pcall(function()
					decoded = HttpService:JSONDecode(response.Body)
				end)
				if not decodeOk or type(decoded) ~= "table" then
					return false, "could not decode OpenRouter response"
				end

				local choices = decoded.choices
				local content = choices and choices[1] and choices[1].message and choices[1].message.content
				if type(content) ~= "string" then
					return false, "OpenRouter response missing message content"
				end

				local usage = decoded.usage or {}
				local completion: Completion = {
					content = content,
					usage = {
						input = num(usage.prompt_tokens),
						output = num(usage.completion_tokens),
						total = num(usage.total_tokens),
					},
				}
				return true, completion
			end

			-- A 4xx (bad key, rate limit, etc.) won't fix itself on retry; only
			-- retry transient 5xx / network failures.
			local status = response.StatusCode
			if status and status < 500 then
				return false, string.format("OpenRouter request failed (HTTP %d)", status)
			end
			warn(string.format("[agents] OpenRouter request failed (attempt %d/%d, HTTP %s)", attempt, Constants.MAX_RETRIES, tostring(status)))
		else
			warn(string.format("[agents] OpenRouter request error (attempt %d/%d): %s", attempt, Constants.MAX_RETRIES, tostring(response)))
		end

		if attempt < Constants.MAX_RETRIES then
			task.wait(Constants.RETRY_BASE * 2 ^ (attempt - 1))
		end
	end

	return false, "OpenRouter request failed after retries"
end

return OpenRouterClient
