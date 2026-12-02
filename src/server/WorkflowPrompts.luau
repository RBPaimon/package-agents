--!strict
-- WorkflowPrompts builds the messages sent to the model at each step of the
-- 3-step workflow, and the text forms those messages embed (registry listings,
-- serialised tool results, prior chat turns). It is pure: it takes values and
-- returns message lists; it makes no calls and reads no state.

local HttpService = game:GetService("HttpService")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local AgentsShared = ReplicatedStorage:WaitForChild("AgentsShared")
local Types = require(AgentsShared:WaitForChild("Types"))

type ChatTurn = Types.ChatTurn

local WorkflowPrompts = {}

-- Longest serialised tool result sent to the model, in characters.
local MAX_RESULT_LENGTH = 2000

-- Renders "- id: description" lines for a set of registry entries (categories
-- or tools — both expose `id` and `description`).
function WorkflowPrompts.describe(entries: { any }): string
	local lines: { string } = {}
	for _, entry in entries do
		table.insert(lines, string.format("- %s: %s", entry.id, entry.description))
	end
	return table.concat(lines, "\n")
end

-- Serialises a tool result to a compact, length-capped string for the model.
function WorkflowPrompts.serializeResult(result: any): string
	if type(result) == "string" then
		return result
	end
	local ok, encoded = pcall(function()
		return HttpService:JSONEncode(result)
	end)
	local text = if ok then encoded else tostring(result)
	if #text > MAX_RESULT_LENGTH then
		text = string.sub(text, 1, MAX_RESULT_LENGTH) .. "…(truncated)"
	end
	return text
end

-- Maps stored chat messages into AI context turns, keeping only user and
-- assistant messages.
function WorkflowPrompts.toChatTurns(messages: { Types.ChatMessage }): { ChatTurn }
	local turns: { ChatTurn } = {}
	for _, message in messages do
		if message.role == "user" or message.role == "assistant" then
			table.insert(turns, { role = message.role, content = message.content })
		end
	end
	return turns
end

-- Step 1: asks the model to pick one category for the prompt.
function WorkflowPrompts.categorySelection(prompt: string, categories: { Types.Category }): { ChatTurn }
	return {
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
				WorkflowPrompts.describe(categories)
			),
		},
	}
end

-- Step 2: asks the model to pick one tool of the chosen category and its args.
function WorkflowPrompts.toolSelection(prompt: string, categoryId: string, tools: { Types.Tool }): { ChatTurn }
	return {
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
				categoryId,
				WorkflowPrompts.describe(tools)
			),
		},
	}
end

-- Step 3: asks the model to write the final answer from the tool result. Prior
-- turns (present only when "continue session" is ON) go between the system
-- message and the request.
function WorkflowPrompts.finalAnswer(prompt: string, toolId: string, resultText: string, priorTurns: { ChatTurn }): { ChatTurn }
	local messages: { ChatTurn } = {
		{
			role = "system",
			content = "You are a friendly in-game assistant. Use the tool result to answer the user's "
				.. "request in clear, natural language. Do not mention tools, categories, or JSON.",
		},
	}
	for _, turn in priorTurns do
		table.insert(messages, turn)
	end
	table.insert(messages, {
		role = "user",
		content = string.format(
			'User request: "%s"\n\nResult from tool "%s":\n%s\n\nWrite the final answer for the user.',
			prompt,
			toolId,
			resultText
		),
	})
	return messages
end

return WorkflowPrompts
