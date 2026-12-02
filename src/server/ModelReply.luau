--!strict
-- ModelReply holds the pure parsing of the model's replies in the 3-step
-- workflow: matching a named id against the known ids (step 1 and step 2) and
-- extracting the tool choice + JSON arguments (step 2). It takes strings and
-- returns values; it makes no calls and holds no state.

local HttpService = game:GetService("HttpService")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local AgentsShared = ReplicatedStorage:WaitForChild("AgentsShared")
local Types = require(AgentsShared:WaitForChild("Types"))

local ModelReply = {}

-- Finds which of `ids` the model named in `text`. Tries an exact (punctuation-
-- stripped) match first, then a longest-first substring match so a specific id
-- wins over a shorter one it contains.
function ModelReply.matchId(text: string, ids: { string }): string?
	local lowered = string.lower(text)
	local compact = (lowered:gsub("[^%w_%-]", ""))
	for _, id in ids do
		if compact == id then
			return id
		end
	end

	local sorted = table.clone(ids)
	table.sort(sorted, function(a, b)
		return #a > #b
	end)
	for _, id in sorted do
		if string.find(lowered, id, 1, true) ~= nil then
			return id
		end
	end
	return nil
end

-- Extracts the first JSON object embedded in a model reply (models sometimes
-- wrap JSON in prose or code fences). Returns the decoded table or nil.
function ModelReply.extractJson(text: string): any?
	local first = string.find(text, "{", 1, true)
	if first == nil then
		return nil
	end
	local last: number? = nil
	for index = #text, first, -1 do
		if string.sub(text, index, index) == "}" then
			last = index
			break
		end
	end
	if last == nil then
		return nil
	end

	local candidate = string.sub(text, first, last)
	local ok, decoded = pcall(function()
		return HttpService:JSONDecode(candidate)
	end)
	if ok and type(decoded) == "table" then
		return decoded
	end
	return nil
end

-- Parses the step-2 reply into the chosen tool id and its arguments. Prefers
-- the embedded JSON `{"tool": ..., "args": {...}}`; falls back to scanning the
-- raw reply for a tool id when the JSON is unusable. Returns (nil, args) when no
-- tool can be identified; args default to an empty table.
function ModelReply.parseToolChoice(text: string, toolIds: { string }): (string?, Types.ToolArgs)
	local decoded = ModelReply.extractJson(text)
	local chosenToolId: string? = nil
	local args: Types.ToolArgs = {}
	if decoded ~= nil then
		if type(decoded.tool) == "string" then
			chosenToolId = ModelReply.matchId(decoded.tool, toolIds)
		end
		if type(decoded.args) == "table" then
			args = decoded.args
		end
	end
	-- Fall back to scanning the raw reply if the JSON was unusable.
	if chosenToolId == nil then
		chosenToolId = ModelReply.matchId(text, toolIds)
	end
	return chosenToolId, args
end

return ModelReply
