--!strict
-- ToolRegistry is the strict, in-house registry other packages register their
-- AI tools into. It is the single source of truth for which categories and
-- tools exist, and it is read by the server's 3-step workflow:
--   * Step 1 sends every category's id + description (cheap, narrow request).
--   * Step 2 sends the tools of the chosen category only (id + description).
--   * Step 3 executes the chosen tool via its `execute` function.
--
-- It lives in Shared so any package can require it to register, but tool
-- `execute` functions are only ever CALLED on the server (by AgentService).
-- The client never executes tools and never receives `execute`.
--
-- Strictness: registering a category or tool whose id already exists raises an
-- error. Ids are validated (non-empty, lowercase) so the AI can address them
-- unambiguously, and tools must name an already-registered category.

local Types = require(script.Parent:WaitForChild("Types"))

type CategoryId = Types.CategoryId
type ToolId = Types.ToolId
type Category = Types.Category
type Tool = Types.Tool

local ToolRegistry = {}

-- id -> Category, and insertion-ordered list for deterministic AI prompts.
local categoriesById: { [CategoryId]: Category } = {}
local orderedCategories: { Category } = {}

-- id -> Tool (tool ids are globally unique), plus a per-category index so
-- step 2 can fetch a category's tools in O(1) without scanning everything.
local toolsById: { [ToolId]: Tool } = {}
local toolsByCategory: { [CategoryId]: { Tool } } = {}

-- Shape a public registration accepts for a category.
export type CategoryOptions = {
	id: CategoryId,
	description: string,
}

-- Shape a public registration accepts for a tool.
export type ToolOptions = {
	category: CategoryId,
	id: ToolId,
	description: string,
	execute: (context: Types.ToolContext, args: Types.ToolArgs) -> any,
}

-- Validates an id is a non-empty, lowercase string. Lowercase keeps AI-returned
-- ids easy to match (the workflow lowercases model output before lookup).
local function assertValidId(label: string, id: any)
	assert(type(id) == "string" and #id > 0, string.format("%s id must be a non-empty string", label))
	assert(id == string.lower(id), string.format("%s id '%s' must be lowercase", label, tostring(id)))
end

-- Registers a category. Raises if the id is invalid or already registered.
function ToolRegistry.registerCategory(options: CategoryOptions): Category
	assert(type(options) == "table", "registerCategory expects an options table")
	assertValidId("category", options.id)
	assert(type(options.description) == "string" and #options.description > 0, "category description must be a non-empty string")
	assert(categoriesById[options.id] == nil, string.format("category '%s' is already registered", options.id))

	local category: Category = table.freeze({
		id = options.id,
		description = options.description,
	})
	categoriesById[category.id] = category
	table.insert(orderedCategories, category)
	toolsByCategory[category.id] = {}
	return category
end

-- Registers a tool inside an existing category. Raises if the category does not
-- exist, the id is invalid, or a tool with the same id already exists anywhere.
function ToolRegistry.registerTool(options: ToolOptions): Tool
	assert(type(options) == "table", "registerTool expects an options table")
	assertValidId("tool", options.id)
	assertValidId("category", options.category)
	assert(type(options.description) == "string" and #options.description > 0, "tool description must be a non-empty string")
	assert(type(options.execute) == "function", "tool execute must be a function")
	assert(
		categoriesById[options.category] ~= nil,
		string.format("cannot register tool '%s': category '%s' does not exist", options.id, options.category)
	)
	assert(toolsById[options.id] == nil, string.format("tool '%s' is already registered", options.id))

	local tool: Tool = table.freeze({
		id = options.id,
		category = options.category,
		description = options.description,
		execute = options.execute,
	})
	toolsById[tool.id] = tool
	table.insert(toolsByCategory[tool.category], tool)
	return tool
end

-- Returns the insertion-ordered list of every registered category. Used to
-- build the step-1 prompt. Iterate, never mutate (entries are frozen).
function ToolRegistry.getCategories(): { Category }
	return orderedCategories
end

-- Returns a category by id, or nil if unknown.
function ToolRegistry.getCategory(id: CategoryId): Category?
	return categoriesById[id]
end

-- Returns true when a category id is known.
function ToolRegistry.hasCategory(id: CategoryId): boolean
	return categoriesById[id] ~= nil
end

-- Returns the tools registered under a category (empty list if none/unknown).
-- Used to build the step-2 prompt for the chosen category only.
function ToolRegistry.getToolsInCategory(categoryId: CategoryId): { Tool }
	return toolsByCategory[categoryId] or {}
end

-- Returns a tool by its globally-unique id, or nil if unknown. Used in step 3
-- to fetch the chosen tool for execution.
function ToolRegistry.getTool(id: ToolId): Tool?
	return toolsById[id]
end

return ToolRegistry
