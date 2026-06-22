--!strict
-- AgentService runs the cost-saving 3-step AI workflow. Instead of shipping the
-- entire tool catalogue to the model at once (expensive), it narrows the choice
-- in stages and only sends what each stage needs:
--
--   Step 1 — Category Selection: send the prompt + every category's id/description.
--            The model replies with ONE category id.
--   Step 2 — Tool Selection: send the prompt + the chosen category's tools only.
--            The model replies with a tool id + JSON arguments.
--   Step 3 — Execution & Final Answer: run the tool locally, then send the prompt
--            + the tool's result back so the model writes a human-readable answer.
--            Prior turns of the chat are included as context only when the
--            player's "continue session" toggle is ON.
--
-- Token usage (prompt/completion/total) is summed across all three HTTP calls
-- and the player's AI-token balance is charged once a final answer is produced.
-- This module is server-only and authoritative; the client never runs any of it.

local HttpService = game:GetService("HttpService")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local AgentsShared = ReplicatedStorage:WaitForChild("AgentsShared")
local Types = require(AgentsShared:WaitForChild("Types"))
local Constants = require(AgentsShared:WaitForChild("Constants"))
local ToolRegistry = require(AgentsShared:WaitForChild("ToolRegistry"))

local Validation = require(script.Parent:WaitForChild("Validation"))
local ApiKeyStore = require(script.Parent:WaitForChild("ApiKeyStore"))
local TokenService = require(script.Parent:WaitForChild("TokenService"))
local SessionManager = require(script.Parent:WaitForChild("SessionManager"))
local OpenRouterClient = require(script.Parent:WaitForChild("OpenRouterClient"))

type AskResult = Types.AskResult
type UsageStats = Types.UsageStats
type ChatTurn = OpenRouterClient.ChatTurn

local AgentService = {}

local function fail(reason: string): AskResult
	return { ok = false, reason = reason }
end

local function accumulate(acc: UsageStats, usage: UsageStats)
	acc.input += usage.input
	acc.output += usage.output
	acc.total += usage.total
end

-- Renders "- id: description" lines for a set of registry entries (categories
-- or tools — both expose `id` and `description`).
local function describe(entries: { any }): string
	local lines: { string } = {}
	for _, entry in entries do
		table.insert(lines, string.format("- %s: %s", entry.id, entry.description))
	end
	return table.concat(lines, "\n")
end

-- Finds which of `ids` the model named in `text`. Tries an exact (punctuation-
-- stripped) match first, then a longest-first substring match so a specific id
-- wins over a shorter one it contains.
local function matchId(text: string, ids: { string }): string?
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
local function extractJson(text: string): any?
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

-- Serialises a tool result to a compact, length-capped string for the model.
local function serializeResult(result: any): string
	if type(result) == "string" then
		return result
	end
	local ok, encoded = pcall(function()
		return HttpService:JSONEncode(result)
	end)
	local text = if ok then encoded else tostring(result)
	if #text > 2000 then
		text = string.sub(text, 1, 2000) .. "…(truncated)"
	end
	return text
end

-- Maps the chat's prior turns (when "continue session" is ON) into AI context.
local function contextTurns(userId: number, chatId: Types.ChatId): { ChatTurn }
	local turns: { ChatTurn } = {}
	for _, message in SessionManager.getContextMessages(userId, chatId) do
		if message.role == "user" or message.role == "assistant" then
			table.insert(turns, { role = message.role, content = message.content })
		end
	end
	return turns
end

-- Runs the full workflow for one prompt. Returns the final answer plus the
-- aggregated (input, output, total) usage, or ok=false with a reason.
-- When `bypassTokens` is true (authorized creators/admins) the token gate and
-- the per-request charge are both skipped, so they can use the AI without a
-- balance. Usage is still measured and reported either way.
function AgentService.process(player: Player, prompt: string, bypassTokens: boolean?): AskResult
	-- Never trust the inbound prompt: validate type, emptiness and length.
	local promptOk, promptReason = Validation.checkPrompt(prompt)
	if not promptOk then
		return fail(promptReason or "invalid prompt")
	end

	local userId = player.UserId
	if not SessionManager.hasSession(userId) then
		return fail("no active session")
	end

	if not ApiKeyStore.isReady() then
		return fail("the AI is not configured yet, please try again later")
	end

	-- Token gate: the player must hold at least the minimum to start (the exact
	-- cost is charged after the answer, once real usage is known). Creators/admins
	-- bypass the gate entirely so they can always exercise the AI.
	if not bypassTokens and TokenService.getBalance(userId) < Constants.MIN_TOKENS_TO_ASK then
		return fail("not enough AI tokens")
	end

	local categories = ToolRegistry.getCategories()
	if #categories == 0 then
		return fail("no tools are available")
	end

	local chat = SessionManager.ensureActiveChat(userId)
	if chat == nil then
		return fail("no active chat")
	end
	local chatId = chat.id
	-- The player's selected model (validated when set; defaults server-side).
	local model = SessionManager.getModel(userId)
	local usage: UsageStats = { input = 0, output = 0, total = 0 }

	-- ── Step 1: Category Selection ───────────────────────────────────────────
	local step1Ok, step1 = OpenRouterClient.chat({
		{
			role = "system",
			content = "You route a user's request to the single most relevant tool category. "
				.. "Reply with ONLY the category id from the list — no punctuation, no extra words.",
		},
		{
			role = "user",
			content = string.format(
				'User request: "%s"\n\nCategories:\n%s\n\nReply with only the category id.',
				prompt,
				describe(categories)
			),
		},
	}, nil, model)
	if not step1Ok then
		return fail(tostring(step1))
	end
	accumulate(usage, step1.usage)

	local categoryIds: { string } = {}
	for _, category in categories do
		table.insert(categoryIds, category.id)
	end
	local chosenCategory = matchId(step1.content, categoryIds)
	if chosenCategory == nil then
		return fail("could not determine a category for that request")
	end

	-- ── Step 2: Tool Selection (only the chosen category's tools) ─────────────
	local tools = ToolRegistry.getToolsInCategory(chosenCategory)
	if #tools == 0 then
		return fail(string.format("category '%s' has no tools", chosenCategory))
	end

	local step2Ok, step2 = OpenRouterClient.chat({
		{
			role = "system",
			content = "You pick one tool to satisfy the user's request and supply its arguments. "
				.. 'Reply with ONLY a compact JSON object: {"tool":"<tool id>","args":{...}}. '
				.. "Use an empty object for args when none are needed.",
		},
		{
			role = "user",
			content = string.format(
				'User request: "%s"\n\nTools in category "%s":\n%s\n\nReply with only the JSON object.',
				prompt,
				chosenCategory,
				describe(tools)
			),
		},
	}, nil, model)
	if not step2Ok then
		return fail(tostring(step2))
	end
	accumulate(usage, step2.usage)

	-- Parse the tool id + args defensively.
	local toolIds: { string } = {}
	for _, tool in tools do
		table.insert(toolIds, tool.id)
	end

	local decoded = extractJson(step2.content)
	local chosenToolId: string? = nil
	local args: Types.ToolArgs = {}
	if decoded ~= nil then
		if type(decoded.tool) == "string" then
			chosenToolId = matchId(decoded.tool, toolIds)
		end
		if type(decoded.args) == "table" then
			args = decoded.args
		end
	end
	-- Fall back to scanning the raw reply if the JSON was unusable.
	if chosenToolId == nil then
		chosenToolId = matchId(step2.content, toolIds)
	end
	if chosenToolId == nil then
		return fail("could not determine which tool to use")
	end

	local tool = ToolRegistry.getTool(chosenToolId)
	if tool == nil or tool.category ~= chosenCategory then
		return fail("selected tool is not available in that category")
	end

	-- ── Step 3: Execute locally, then compose the final answer ───────────────
	local context: Types.ToolContext = {
		player = player,
		userId = userId,
		chatId = chatId,
		prompt = prompt,
	}
	local execOk, execResult = pcall(tool.execute, context, args)
	local resultText: string
	if execOk then
		resultText = serializeResult(execResult)
	else
		-- Surface the failure to the model so it can apologise gracefully
		-- instead of erroring the whole request.
		resultText = serializeResult({ error = tostring(execResult) })
	end

	local messages: { ChatTurn } = {
		{
			role = "system",
			content = "You are a friendly in-game assistant. Use the tool result to answer the user's "
				.. "request in clear, natural language. Do not mention tools, categories, or JSON.",
		},
	}
	-- Prior turns first (only present when "continue session" is ON).
	for _, turn in contextTurns(userId, chatId) do
		table.insert(messages, turn)
	end
	table.insert(messages, {
		role = "user",
		content = string.format(
			'User request: "%s"\n\nResult from tool "%s":\n%s\n\nWrite the final answer for the user.',
			prompt,
			chosenToolId,
			resultText
		),
	})

	local step3Ok, step3 = OpenRouterClient.chat(messages, 0.6, model)
	if not step3Ok then
		return fail(tostring(step3))
	end
	accumulate(usage, step3.usage)

	local answer = step3.content

	-- Commit to session memory (user prompt + assistant answer).
	SessionManager.appendMessage(userId, chatId, "user", prompt)
	SessionManager.appendMessage(userId, chatId, "assistant", answer)
	SessionManager.setLastUsage(userId, usage)

	-- Charge the player for what the request actually cost (clamped so a small
	-- balance floors at zero rather than failing the already-delivered answer).
	-- Creators/admins are exempt and never charged.
	if not bypassTokens then
		local charge = math.min(usage.total, TokenService.getBalance(userId))
		if charge > 0 then
			TokenService.deduct(userId, charge)
		end
	end

	return { ok = true, answer = answer, usage = usage }
end

return AgentService
