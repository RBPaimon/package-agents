--!strict
-- SessionManager owns players' chat memory. Sessions live ONLY in SERVER RAM:
-- a fresh session is created when a player joins and dropped when they leave.
-- Chat history is intentionally NOT persisted to any DataStore, so it never
-- survives a leave, rejoin, or server restart.
--
-- Each player may hold several concurrent chat threads (Chat IDs). All of this
-- is server-authoritative; the client only ever receives a read-only view.

local HttpService = game:GetService("HttpService")

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local AgentsShared = ReplicatedStorage:WaitForChild("AgentsShared")
local Types = require(AgentsShared:WaitForChild("Types"))
local Constants = require(AgentsShared:WaitForChild("Constants"))
local Text = require(AgentsShared:WaitForChild("Text"))
local Usage = require(script.Parent:WaitForChild("Usage"))

type ChatId = Types.ChatId
type ChatSession = Types.ChatSession
type ChatMessage = Types.ChatMessage
type ChatRole = Types.ChatRole
type ClientState = Types.ClientState
type UsageStats = Types.UsageStats

-- Per-player in-memory state. `chats` is keyed by id for O(1) access; `order`
-- preserves creation order for listing and round-robin switching.
type PlayerState = {
	chats: { [ChatId]: ChatSession },
	order: { ChatId },
	activeChatId: ChatId?,
	continueSession: boolean,
	model: string,
	lastUsage: UsageStats,
}

-- Auth/secret-provisioning flags supplied by the caller. The bootstrap owns the
-- Roblox creator/admin checks and the secret stores; passing the resolved flags
-- in keeps this module decoupled from authorization. They map straight onto the
-- matching ClientState fields.
type AuthFlags = {
	isCreator: boolean,
	needsPassphrase: boolean,
	needsApiKey: boolean,
}

local SessionManager = {}

local states: { [number]: PlayerState } = {}

-- Title of a chat that has no user prompt yet; it is replaced by the first one.
local DEFAULT_CHAT_TITLE = "New Chat"
-- Longest auto-derived title, in characters, before it is cut with an ellipsis.
local AUTO_TITLE_LENGTH = 24

-- True only for a model on the server-side allowlist; never trust a client value.
local function isAllowedModel(model: any): boolean
	return type(model) == "string" and table.find(Constants.AVAILABLE_MODELS, model) ~= nil
end

local function newChatSession(): ChatSession
	local now = os.time()
	return {
		id = HttpService:GenerateGUID(false),
		title = DEFAULT_CHAT_TITLE,
		messages = {},
		createdAt = now,
		updatedAt = now,
	}
end

-- Inserts a chat into a player's state (map + order), as active if requested.
local function addChat(state: PlayerState, chat: ChatSession, makeActive: boolean)
	state.chats[chat.id] = chat
	table.insert(state.order, chat.id)
	if makeActive then
		state.activeChatId = chat.id
	end
end

-- Sessions are in-memory only, so there is nothing to configure. Kept for a
-- stable bootstrap API (symmetry with the persisted services).
function SessionManager.setup() end

-- Starts a fresh in-memory session for the player with a single active chat.
-- Nothing is read from a DataStore — chat history never carries across joins.
function SessionManager.load(player: Player)
	local state: PlayerState = {
		chats = {},
		order = {},
		activeChatId = nil,
		continueSession = true,
		model = Constants.DEFAULT_MODEL,
		lastUsage = Usage.zero(),
	}
	addChat(state, newChatSession(), true)
	states[player.UserId] = state
end

-- Drops a player's in-memory session on leave. Nothing is written out, so the
-- chat history is simply discarded.
function SessionManager.unload(userId: number)
	states[userId] = nil
end

function SessionManager.hasSession(userId: number): boolean
	return states[userId] ~= nil
end

function SessionManager.getActiveChatId(userId: number): ChatId?
	local state = states[userId]
	return if state then state.activeChatId else nil
end

-- Returns the active chat, creating one if somehow absent.
function SessionManager.ensureActiveChat(userId: number): ChatSession?
	local state = states[userId]
	if state == nil then
		return nil
	end
	local active = if state.activeChatId then state.chats[state.activeChatId] else nil
	if active == nil then
		local chat = newChatSession()
		addChat(state, chat, true)
		active = chat
	end
	return active
end

-- Creates a new chat thread and makes it active. Fails when the player is at
-- the per-player chat cap.
function SessionManager.newChat(userId: number): (ChatId?, string?)
	local state = states[userId]
	if state == nil then
		return nil, "no active session"
	end
	if #state.order >= Constants.MAX_CHATS_PER_PLAYER then
		return nil, string.format("chat limit reached (%d)", Constants.MAX_CHATS_PER_PLAYER)
	end
	local chat = newChatSession()
	addChat(state, chat, true)
	return chat.id, nil
end

-- Switches the active chat to `chatId`. Validates the player actually owns that
-- chat — the client cannot switch to a thread it does not have.
function SessionManager.switchChat(userId: number, chatId: ChatId): (boolean, string?)
	local state = states[userId]
	if state == nil then
		return false, "no active session"
	end
	if type(chatId) ~= "string" or state.chats[chatId] == nil then
		return false, "unknown chat"
	end
	state.activeChatId = chatId
	return true, nil
end

-- Round-robins to the next chat thread (used by the Switch Chat button). If the
-- player has only one chat, a new one is created so the button always advances.
function SessionManager.cycleChat(userId: number): (ChatId?, string?)
	local state = states[userId]
	if state == nil then
		return nil, "no active session"
	end
	if #state.order <= 1 then
		return SessionManager.newChat(userId)
	end
	local currentIndex = table.find(state.order, state.activeChatId)
	local nextIndex = if currentIndex then (currentIndex % #state.order) + 1 else 1
	local nextId = state.order[nextIndex]
	state.activeChatId = nextId
	return nextId, nil
end

-- Renames a chat thread to a player-supplied title. Validates ownership and the
-- title (string, non-empty after trimming, length-capped). The client can never
-- rename a thread it does not own.
function SessionManager.renameChat(userId: number, chatId: ChatId, title: string): (boolean, string?)
	local state = states[userId]
	if state == nil then
		return false, "no active session"
	end
	if type(chatId) ~= "string" then
		return false, "unknown chat"
	end
	local chat = state.chats[chatId]
	if chat == nil then
		return false, "unknown chat"
	end
	if type(title) ~= "string" then
		return false, "title must be a string"
	end
	local trimmed = Text.trim(title)
	if #trimmed == 0 then
		return false, "title is empty"
	end
	if #trimmed > Constants.MAX_CHAT_TITLE_LENGTH then
		trimmed = string.sub(trimmed, 1, Constants.MAX_CHAT_TITLE_LENGTH)
	end
	chat.title = trimmed
	chat.updatedAt = os.time()
	return true, nil
end

-- Sets the "continue session" flag (whether prior turns are sent as context).
function SessionManager.setContinue(userId: number, enabled: boolean)
	local state = states[userId]
	if state ~= nil then
		state.continueSession = enabled
	end
end

function SessionManager.getContinue(userId: number): boolean
	local state = states[userId]
	return if state then state.continueSession else false
end

-- Returns the player's selected model (default when no session).
function SessionManager.getModel(userId: number): string
	local state = states[userId]
	return if state then state.model else Constants.DEFAULT_MODEL
end

-- Sets the player's model. Rejects anything not on the server-side allowlist so
-- a client cannot select an unlisted (e.g. costly) model.
function SessionManager.setModel(userId: number, model: string): (boolean, string?)
	local state = states[userId]
	if state == nil then
		return false, "no active session"
	end
	if not isAllowedModel(model) then
		return false, "unknown model"
	end
	state.model = model
	return true
end

-- Appends a message to a chat, trims the history to the cap, and derives the
-- chat title from the first user prompt. Returns the stored message.
function SessionManager.appendMessage(userId: number, chatId: ChatId, role: ChatRole, content: string): ChatMessage?
	local state = states[userId]
	if state == nil then
		return nil
	end
	local chat = state.chats[chatId]
	if chat == nil then
		return nil
	end

	local message: ChatMessage = { role = role, content = content, timestamp = os.time() }
	table.insert(chat.messages, message)

	-- Ring-buffer: drop oldest messages beyond the cap.
	while #chat.messages > Constants.MAX_MESSAGES_PER_CHAT do
		table.remove(chat.messages, 1)
	end

	-- Title the thread after its first real user prompt.
	if role == "user" and chat.title == DEFAULT_CHAT_TITLE then
		local trimmed = Text.trim(content)
		if #trimmed > 0 then
			chat.title = if #trimmed > AUTO_TITLE_LENGTH then string.sub(trimmed, 1, AUTO_TITLE_LENGTH) .. "…" else trimmed
		end
	end

	chat.updatedAt = os.time()
	return message
end

-- Returns prior messages of a chat to use as AI context, but only when
-- "continue session" is ON; otherwise the prompt is treated as isolated and an
-- empty list is returned. Capped to the most recent MAX_CONTEXT_MESSAGES.
function SessionManager.getContextMessages(userId: number, chatId: ChatId): { ChatMessage }
	local state = states[userId]
	if state == nil or not state.continueSession then
		return {}
	end
	local chat = state.chats[chatId]
	if chat == nil then
		return {}
	end

	local result: { ChatMessage } = {}
	local startIndex = math.max(1, #chat.messages - Constants.MAX_CONTEXT_MESSAGES + 1)
	for index = startIndex, #chat.messages do
		table.insert(result, chat.messages[index])
	end
	return result
end

function SessionManager.setLastUsage(userId: number, usage: UsageStats)
	local state = states[userId]
	if state ~= nil then
		state.lastUsage = usage
	end
end

-- Builds the full read-only ClientState for the player. `tokenBalance` (owned by
-- TokenService) and the `auth` flags (owned by the passphrase/auth layer) are
-- supplied by the caller so this module stays decoupled from them.
function SessionManager.buildState(userId: number, tokenBalance: number, auth: AuthFlags): ClientState?
	local state = states[userId]
	if state == nil then
		return nil
	end

	local chats: { Types.ChatSummary } = {}
	for _, chatId in state.order do
		local chat = state.chats[chatId]
		if chat ~= nil then
			table.insert(chats, { id = chat.id, title = chat.title })
		end
	end

	local activeMessages: { ChatMessage } = {}
	local active = if state.activeChatId then state.chats[state.activeChatId] else nil
	if active ~= nil then
		activeMessages = active.messages
	end

	return {
		activeChatId = state.activeChatId,
		continueSession = state.continueSession,
		tokenBalance = tokenBalance,
		model = state.model,
		isCreator = auth.isCreator,
		needsPassphrase = auth.needsPassphrase,
		needsApiKey = auth.needsApiKey,
		chats = chats,
		messages = activeMessages,
		lastUsage = state.lastUsage,
	}
end

return SessionManager
