--!strict
-- Pure argument validation for the agent system. The server never trusts an
-- input: prompts arriving from clients and token amounts arriving from other
-- server packages are both screened here before they touch memory, the AI, or
-- persistence. Returning (false, reason) instead of raising lets callers react
-- and surface a clean message rather than erroring a request.
--
-- The amount checks are an ordered, data-driven list (Lua has no switch): they
-- run in order and stop at the first failure, so later numeric tests never see
-- a non-number.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local AgentsShared = ReplicatedStorage:WaitForChild("AgentsShared")
local Constants = require(AgentsShared:WaitForChild("Constants"))
local Text = require(AgentsShared:WaitForChild("Text"))

local Validation = {}

type AmountCheck = {
	test: (amount: any) -> boolean,
	reason: string,
}

local AMOUNT_CHECKS: { AmountCheck } = {
	{ test = function(a) return type(a) == "number" end, reason = "amount must be a number" },
	{ test = function(a) return a == a end, reason = "amount is NaN" },
	{ test = function(a) return a ~= math.huge and a ~= -math.huge end, reason = "amount is infinite" },
	{ test = function(a) return a >= Constants.MIN_TOKEN_AMOUNT end, reason = "amount must be non-negative" },
	{ test = function(a) return math.floor(a) == a end, reason = "amount must be an integer" },
	{ test = function(a) return a <= Constants.MAX_SAFE_AMOUNT end, reason = "amount exceeds maximum safe value" },
}

-- Validates a token amount being added to or removed from a balance.
function Validation.checkAmount(amount: number): (boolean, string?)
	for _, check in AMOUNT_CHECKS do
		if not check.test(amount) then
			return false, check.reason
		end
	end
	return true, nil
end

-- Validates a player-supplied prompt. Rejects non-strings, blank prompts, and
-- anything over the configured length cap so a client cannot flood the AI or
-- blow up server memory.
function Validation.checkPrompt(prompt: any): (boolean, string?)
	if type(prompt) ~= "string" then
		return false, "prompt must be a string"
	end
	-- Trim surrounding whitespace before measuring emptiness.
	local trimmed = Text.trim(prompt)
	if #trimmed == 0 then
		return false, "prompt is empty"
	end
	if #prompt > Constants.MAX_PROMPT_LENGTH then
		return false, string.format("prompt exceeds %d characters", Constants.MAX_PROMPT_LENGTH)
	end
	return true, nil
end

return Validation
