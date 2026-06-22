--!strict
-- Networking is the transport boundary between the authoritative server and the
-- read-only client. It owns the two remotes (created under AgentsShared so the
-- client can find them by name) and nothing else:
--
--   * AgentSyncEvent (RemoteEvent)  — Server -> Client ONLY for state. The
--     server pushes read-only snapshots / token updates. The single inbound use
--     is a no-argument "resend my state" request, answered purely from server
--     state; any data a client sends on it is ignored.
--   * AgentRequestFunction (RemoteFunction) — Client -> Server request/response
--     for intents (ask / new chat / switch / toggle). The acting Player is
--     injected by Roblox and trusted; every other argument is validated by the
--     handler before it touches authoritative state.
--
-- This module performs no business logic; init.server wires the handlers.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local AgentsShared = ReplicatedStorage:WaitForChild("AgentsShared")
local Types = require(AgentsShared:WaitForChild("Types"))
local Constants = require(AgentsShared:WaitForChild("Constants"))

local Networking = {}

local function ensureRemote(className: string, name: string): Instance
	local existing = AgentsShared:FindFirstChild(name)
	if existing and existing:IsA(className) then
		return existing
	end
	local remote = Instance.new(className)
	remote.Name = name
	remote.Parent = AgentsShared
	return remote
end

local syncEvent = ensureRemote("RemoteEvent", Constants.SYNC_EVENT) :: RemoteEvent
local requestFunction = ensureRemote("RemoteFunction", Constants.REQUEST_FUNCTION) :: RemoteFunction

-- Pushes the full read-only state snapshot to one player.
function Networking.pushSnapshot(player: Player, state: Types.ClientState)
	local payload: Types.SyncPayload = { kind = "snapshot", state = state }
	syncEvent:FireClient(player, payload)
end

-- Pushes a lightweight token-balance update to one player.
function Networking.pushTokens(player: Player, balance: number)
	local payload: Types.SyncPayload = { kind = "tokens", balance = balance }
	syncEvent:FireClient(player, payload)
end

-- Wires the no-argument snapshot request the client fires on join (in case it
-- started listening after the server's initial push). Data is ignored.
function Networking.onSnapshotRequest(handler: (player: Player) -> ())
	syncEvent.OnServerEvent:Connect(function(player: Player)
		handler(player)
	end)
end

-- Wires the inbound intent handler. The handler receives the trusted player and
-- the raw (untrusted) payload, and returns a result table sent back to the
-- caller. A malformed payload is normalised to an empty table so the handler
-- always validates from a known shape.
function Networking.onRequest(handler: (player: Player, payload: { [string]: any }) -> any)
	requestFunction.OnServerInvoke = function(player: Player, payload: any)
		local safePayload: { [string]: any } = if type(payload) == "table" then payload else {}
		return handler(player, safePayload)
	end
end

return Networking
