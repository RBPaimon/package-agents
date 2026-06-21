--!strict
-- Agents client bootstrap.
--
-- Listens to the server's AgentSyncEvent and feeds the read-only AgentController,
-- which AgentGui renders. User intents (ask / new chat / switch / toggle) are
-- sent through the AgentRequestFunction. This side only observes server state
-- and forwards inputs; it makes no decisions and holds no authoritative data.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local AgentsShared = ReplicatedStorage:WaitForChild("AgentsShared")

local Constants = require(AgentsShared:WaitForChild("Constants"))
local AgentController = require(script:WaitForChild("AgentController"))
local AgentGui = require(script:WaitForChild("AgentGui"))

local syncEvent = AgentsShared:WaitForChild(Constants.SYNC_EVENT) :: RemoteEvent
local requestFunction = AgentsShared:WaitForChild(Constants.REQUEST_FUNCTION) :: RemoteFunction

-- The single outbound channel for intents. The server validates everything;
-- here we just forward the request and return its result to the GUI.
local function request(payload: { [string]: any }): any
	return requestFunction:InvokeServer(payload)
end

AgentGui.mount(request)

-- Server is the only legitimate sender. We still validate the payload shape so
-- a malformed message can never error the UI, and we never write back: the
-- client is strictly read-only.
syncEvent.OnClientEvent:Connect(function(payload: any)
	if type(payload) ~= "table" then
		return
	end

	if payload.kind == "snapshot" then
		if type(payload.state) == "table" then
			AgentController.applySnapshot(payload.state)
		end
	elseif payload.kind == "tokens" then
		if type(payload.balance) == "number" then
			AgentController.applyTokens(payload.balance)
		end
	end
end)

-- Ask for a fresh snapshot in case we started listening after the server's
-- initial push. The request sends no data; the server answers from its own
-- authoritative state.
syncEvent:FireServer()

print("[agents] Agent client online (read-only)")
