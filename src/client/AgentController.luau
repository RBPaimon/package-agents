--!strict
-- AgentController is the read-only client view of the agent state. It holds the
-- latest snapshot the server pushed and exposes a change signal for the GUI.
--
-- It contains NO networking and NO mutation logic: the client never decides an
-- answer, a token balance, or which chat exists. It only reflects what the
-- server has already decided, and every value here is treated as strictly
-- read-only. The bootstrap (init.client) feeds applySnapshot / applyTokens from
-- the AgentSyncEvent; the GUI reads from here and renders.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local AgentsShared = ReplicatedStorage:WaitForChild("AgentsShared")
local Types = require(AgentsShared:WaitForChild("Types"))

type ClientState = Types.ClientState

local AgentController = {}

-- Local mirror, seeded with empty defaults so the GUI can render before the
-- first snapshot arrives.
local state: ClientState = {
	activeChatId = nil,
	continueSession = true,
	tokenBalance = 0,
	model = "",
	isCreator = false,
	needsPassphrase = false,
	needsApiKey = false,
	chats = {},
	messages = {},
	lastUsage = { input = 0, output = 0, total = 0 },
}

type Listener = (ClientState) -> ()
local listeners: { Listener } = {}

local function notify()
	for _, listener in listeners do
		task.spawn(listener, state)
	end
end

-- Returns the current read-only state snapshot.
function AgentController.getState(): ClientState
	return state
end

-- Subscribes to state changes. The listener is called immediately with the
-- current state, then on every subsequent change. Returns an unsubscribe fn.
function AgentController.onChanged(listener: Listener): () -> ()
	table.insert(listeners, listener)
	task.spawn(listener, state)
	return function()
		local index = table.find(listeners, listener)
		if index then
			table.remove(listeners, index)
		end
	end
end

-- Replaces the whole mirror with a server snapshot and notifies listeners.
function AgentController.applySnapshot(snapshot: ClientState)
	state = snapshot
	notify()
end

-- Applies a lightweight token-balance update (e.g. an idle grant) without a
-- full snapshot.
function AgentController.applyTokens(balance: number)
	state.tokenBalance = balance
	notify()
end

return AgentController
