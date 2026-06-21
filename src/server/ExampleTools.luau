--!strict
-- ExampleTools registers a tiny built-in catalogue so the agent works the
-- moment the package is installed, and doubles as the reference for how OTHER
-- packages register their own categories and tools.
--
-- The pattern any package follows:
--   1. require the shared ToolRegistry.
--   2. registerCategory{ id, description } once.
--   3. registerTool{ category, id, description, execute } for each tool.
-- `execute(context, args)` runs on the server and returns any JSON-encodable
-- value; that value is fed to the AI in step 3 to compose the final answer.
--
-- Delete or replace these when shipping a real game — they are only a seed.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local AgentsShared = ReplicatedStorage:WaitForChild("AgentsShared")
local ToolRegistry = require(AgentsShared:WaitForChild("ToolRegistry"))
local Types = require(AgentsShared:WaitForChild("Types"))

local ExampleTools = {}

function ExampleTools.register()
	-- ── Category: information ────────────────────────────────────────────────
	ToolRegistry.registerCategory({
		id = "information",
		description = "General knowledge and live game information: time, server details, and the player.",
	})

	ToolRegistry.registerTool({
		category = "information",
		id = "get_server_time",
		description = "Returns the current server time. Use for any 'what time is it' style question.",
		execute = function(_context: Types.ToolContext, _args: Types.ToolArgs)
			return {
				unix = os.time(),
				iso = os.date("!%Y-%m-%dT%H:%M:%SZ"),
				uptime = math.floor(os.clock()),
			}
		end,
	})

	ToolRegistry.registerTool({
		category = "information",
		id = "whoami",
		description = "Returns details about the player who asked: display name, user id and account age.",
		execute = function(context: Types.ToolContext, _args: Types.ToolArgs)
			local player = context.player
			return {
				name = player.Name,
				displayName = player.DisplayName,
				userId = player.UserId,
				accountAgeDays = player.AccountAge,
			}
		end,
	})

	-- ── Category: math ───────────────────────────────────────────────────────
	ToolRegistry.registerCategory({
		id = "math",
		description = "Numeric calculations and arithmetic on numbers the user provides.",
	})

	ToolRegistry.registerTool({
		category = "math",
		id = "add_numbers",
		description = 'Adds a list of numbers. Args: { "numbers": [n, n, ...] }. Use for sums/totals.',
		execute = function(_context: Types.ToolContext, args: Types.ToolArgs)
			local numbers = args.numbers
			if type(numbers) ~= "table" then
				return { error = "expected args.numbers to be an array of numbers" }
			end
			local sum = 0
			local count = 0
			for _, value in numbers do
				if type(value) == "number" then
					sum += value
					count += 1
				end
			end
			return { sum = sum, count = count }
		end,
	})
end

return ExampleTools
