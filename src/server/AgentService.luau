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
local Usage = require(script.Parent:WaitForChild("Usage"))
local ModelReply = require(script.Parent:WaitForChild("ModelReply"))
local WorkflowPrompts = require(script.Parent:WaitForChild("WorkflowPrompts"))

type AskResult = Types.AskResult
type UsageStats = Types.UsageStats

local AgentService = {}

local function fail(reason: string): AskResult
	return { ok = false, reason = reason }
end

-- Lists the ids of a set of registry entries (categories or tools), in order.
local function idsOf(entries: { any }): { string }
	local ids: { string } = {}
	for _, entry in entries do
		table.insert(ids, entry.id)
	end
	return ids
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
	local usage: UsageStats = Usage.zero()

	-- ── Step 1: Category Selection ───────────────────────────────────────────
	local step1Ok, step1 = OpenRouterClient.chat(WorkflowPrompts.categorySelection(prompt, categories), nil, model)
	if not step1Ok then
		return fail(tostring(step1))
	end
	Usage.accumulate(usage, step1.usage)

	local chosenCategory = ModelReply.matchId(step1.content, idsOf(categories))
	if chosenCategory == nil then
		return fail("could not determine a category for that request")
	end

	-- ── Step 2: Tool Selection (only the chosen category's tools) ─────────────
	local tools = ToolRegistry.getToolsInCategory(chosenCategory)
	if #tools == 0 then
		return fail(string.format("category '%s' has no tools", chosenCategory))
	end

	local step2Ok, step2 = OpenRouterClient.chat(WorkflowPrompts.toolSelection(prompt, chosenCategory, tools), nil, model)
	if not step2Ok then
		return fail(tostring(step2))
	end
	Usage.accumulate(usage, step2.usage)

	-- Parse the tool id + args defensively.
	local chosenToolId, args = ModelReply.parseToolChoice(step2.content, idsOf(tools))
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
		resultText = WorkflowPrompts.serializeResult(execResult)
	else
		-- Surface the failure to the model so it can apologise gracefully
		-- instead of erroring the whole request.
		resultText = WorkflowPrompts.serializeResult({ error = tostring(execResult) })
	end

	-- Prior turns (only present when "continue session" is ON) go before the request.
	local priorTurns = WorkflowPrompts.toChatTurns(SessionManager.getContextMessages(userId, chatId))
	local messages = WorkflowPrompts.finalAnswer(prompt, chosenToolId, resultText, priorTurns)

	local step3Ok, step3 = OpenRouterClient.chat(messages, 0.6, model)
	if not step3Ok then
		return fail(tostring(step3))
	end
	Usage.accumulate(usage, step3.usage)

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
