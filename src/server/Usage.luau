--!strict
-- Usage holds the pure arithmetic on UsageStats (input / output / total tokens):
-- creating an empty tally and adding one call's usage into a running total.
-- AgentService sums the three workflow calls with it; SessionManager seeds a new
-- session's lastUsage from it.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local AgentsShared = ReplicatedStorage:WaitForChild("AgentsShared")
local Types = require(AgentsShared:WaitForChild("Types"))

type UsageStats = Types.UsageStats

local Usage = {}

-- Returns a fresh all-zero tally.
function Usage.zero(): UsageStats
	return { input = 0, output = 0, total = 0 }
end

-- Adds `usage` into `acc` in place.
function Usage.accumulate(acc: UsageStats, usage: UsageStats)
	acc.input += usage.input
	acc.output += usage.output
	acc.total += usage.total
end

return Usage
