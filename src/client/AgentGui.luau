--!strict
-- AgentGui builds the player's AI chat panel. The panel is split into three
-- regions:
--
--   ┌─────────────────────────────┐
--   │            UPPER            │  Agent config: title + token balance + close,
--   │                             │  model dropdown, (creator) OpenRouter token
--   ├──────────────┬──────────────┤  button, chat-thread switcher + rename + new,
--   │     LEFT     │    RIGHT     │  and the "continue session" toggle.
--   │ chat result  │ user prompt  │  LEFT  — the scrolling chat history + usage.
--   └──────────────┴──────────────┘  RIGHT — a wide, multi-line prompt box so the
--                                            player can type long prompts, + Send.
--
-- It is presentation only. It RENDERS from AgentController (the read-only mirror
-- of server state) and SENDS user intents through the `request` callback handed
-- in by the bootstrap (which invokes the server RemoteFunction). It never holds
-- authoritative state: the chat history, token balance, usage, the selected
-- model, whether the player is a creator and whether a secret is needed all come
-- from the server. Creators are not charged tokens, so their balance reads
-- "Unlimited" rather than a number.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local AgentsShared = ReplicatedStorage:WaitForChild("AgentsShared")

local Types = require(AgentsShared:WaitForChild("Types"))
local Constants = require(AgentsShared:WaitForChild("Constants"))
local Text = require(AgentsShared:WaitForChild("Text"))
local AgentController = require(script.Parent:WaitForChild("AgentController"))

type ClientState = Types.ClientState
type ChatMessage = Types.ChatMessage
type ChatRole = Types.ChatRole
type ChatSummary = Types.ChatSummary

-- A request callback: invokes the server and returns its result table. Provided
-- by init.client so this module stays free of networking details.
type RequestFn = (payload: { [string]: any }) -> any

local AgentGui = {}

-- Theme.
local COLOR_BG = Color3.fromRGB(24, 26, 32)
local COLOR_PANEL = Color3.fromRGB(32, 35, 43)
local COLOR_INPUT = Color3.fromRGB(40, 44, 54)
local COLOR_TEXT = Color3.fromRGB(235, 238, 245)
local COLOR_MUTED = Color3.fromRGB(150, 156, 168)
local COLOR_ACCENT = Color3.fromRGB(90, 140, 255)
local COLOR_USER = Color3.fromRGB(54, 88, 160)
local COLOR_AI = Color3.fromRGB(44, 48, 58)
local COLOR_GREEN = Color3.fromRGB(56, 161, 92)
local COLOR_RED = Color3.fromRGB(176, 64, 72)

-- Layout metrics. The UPPER region stacks its rows with a UIListLayout, so its
-- height is the sum of the rows plus the gaps between them; the creator-only API
-- key row adds one more row. The LOWER region fills whatever is left and is split
-- left/right. render() positions the lower region from the same numbers.
local PANEL_W = 720
local PANEL_H = 560
local PANEL_PAD = 12
local HEADER_H = 30
local ROW_H = 28
local CONTINUE_H = 34
local UPPER_GAP = 8
local REGION_GAP = 10

local function corner(parent: Instance, radius: number)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius)
	c.Parent = parent
end

local function padding(parent: Instance, amount: number)
	local p = Instance.new("UIPadding")
	p.PaddingTop = UDim.new(0, amount)
	p.PaddingBottom = UDim.new(0, amount)
	p.PaddingLeft = UDim.new(0, amount)
	p.PaddingRight = UDim.new(0, amount)
	p.Parent = parent
end

-- Adds left/right padding to an input-like control.
local function sidePadding(parent: Instance, amount: number)
	local p = Instance.new("UIPadding")
	p.PaddingLeft = UDim.new(0, amount)
	p.PaddingRight = UDim.new(0, amount)
	p.Parent = parent
end

-- Height of the UPPER (agent config) region. The API-key row exists only for a
-- creator, so it adds a row + a gap to the stack.
local function upperHeight(isCreator: boolean): number
	-- header + model + chat + continue (always present)
	local total = HEADER_H + ROW_H + ROW_H + CONTINUE_H
	local rows = 4
	if isCreator then
		total += ROW_H
		rows += 1
	end
	return total + (rows - 1) * UPPER_GAP
end

-- Builds the panel and wires it to the controller + request callback. Returns
-- the main ScreenGui.
function AgentGui.mount(request: RequestFn): ScreenGui
	local localPlayer = Players.LocalPlayer :: Player
	local playerGui = localPlayer:WaitForChild("PlayerGui")

	local screenGui = Instance.new("ScreenGui")
	screenGui.Name = "AgentChat"
	screenGui.ResetOnSpawn = false
	screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

	-- A separate inset-ignoring layer hosts floating elements (the dropdown menus,
	-- the hover tooltip and the provisioning modals) so they can be positioned by
	-- true screen pixels.
	local overlayGui = Instance.new("ScreenGui")
	overlayGui.Name = "AgentChatOverlay"
	overlayGui.ResetOnSpawn = false
	overlayGui.IgnoreGuiInset = true
	overlayGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	overlayGui.DisplayOrder = 5

	-- Launcher button (always visible), toggles the panel.
	local launcher = Instance.new("TextButton")
	launcher.Name = "Launcher"
	launcher.AnchorPoint = Vector2.new(1, 1)
	launcher.Position = UDim2.new(1, -20, 1, -20)
	launcher.Size = UDim2.fromOffset(120, 38)
	launcher.BackgroundColor3 = COLOR_ACCENT
	launcher.BorderSizePixel = 0
	launcher.Font = Enum.Font.GothamBold
	launcher.TextSize = 15
	launcher.TextColor3 = COLOR_TEXT
	launcher.AutoButtonColor = true
	launcher.Text = "Ask AI"
	launcher.Parent = screenGui
	corner(launcher, 8)

	-- Main panel, hidden until opened. Centered on screen. The panel is wide so
	-- the side-by-side chat/prompt split has room to breathe.
	local panel = Instance.new("Frame")
	panel.Name = "Panel"
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.5)
	panel.Size = UDim2.fromOffset(PANEL_W, PANEL_H)
	panel.BackgroundColor3 = COLOR_PANEL
	panel.BorderSizePixel = 0
	panel.Visible = false
	panel.Parent = screenGui
	corner(panel, 12)
	padding(panel, PANEL_PAD)

	-- ── UPPER region: agent config ───────────────────────────────────────────
	-- Holds the header, model selector, (creator) API-token button, chat-thread
	-- controls and the continue toggle, stacked by a UIListLayout. Its height is
	-- set in render() from upperHeight() so the lower region can sit beneath it.
	local upper = Instance.new("Frame")
	upper.Name = "Upper"
	upper.Position = UDim2.new(0, 0, 0, 0)
	upper.Size = UDim2.new(1, 0, 0, upperHeight(false))
	upper.BackgroundTransparency = 1
	upper.Parent = panel

	local upperLayout = Instance.new("UIListLayout")
	upperLayout.FillDirection = Enum.FillDirection.Vertical
	upperLayout.SortOrder = Enum.SortOrder.LayoutOrder
	upperLayout.Padding = UDim.new(0, UPPER_GAP)
	upperLayout.Parent = upper

	-- ── Header: title + token balance + close ────────────────────────────────
	local header = Instance.new("Frame")
	header.Name = "Header"
	header.LayoutOrder = 1
	header.Size = UDim2.new(1, 0, 0, HEADER_H)
	header.BackgroundTransparency = 1
	header.Parent = upper

	local title = Instance.new("TextLabel")
	title.Size = UDim2.new(1, -190, 1, 0)
	title.BackgroundTransparency = 1
	title.Font = Enum.Font.GothamBold
	title.TextSize = 18
	title.TextColor3 = COLOR_TEXT
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.Text = "AI Assistant"
	title.Parent = header

	local tokenLabel = Instance.new("TextLabel")
	tokenLabel.Name = "Tokens"
	tokenLabel.AnchorPoint = Vector2.new(1, 0)
	tokenLabel.Position = UDim2.new(1, -34, 0, 0)
	tokenLabel.Size = UDim2.new(0, 150, 1, 0)
	tokenLabel.BackgroundTransparency = 1
	tokenLabel.Font = Enum.Font.GothamMedium
	tokenLabel.TextSize = 13
	tokenLabel.TextColor3 = COLOR_ACCENT
	tokenLabel.TextXAlignment = Enum.TextXAlignment.Right
	tokenLabel.Text = "Tokens: 0"
	tokenLabel.Parent = header

	local closeButton = Instance.new("TextButton")
	closeButton.Name = "Close"
	closeButton.AnchorPoint = Vector2.new(1, 0)
	closeButton.Position = UDim2.new(1, 0, 0, 2)
	closeButton.Size = UDim2.fromOffset(26, 26)
	closeButton.BackgroundColor3 = COLOR_INPUT
	closeButton.BorderSizePixel = 0
	closeButton.Font = Enum.Font.GothamBold
	closeButton.TextSize = 14
	closeButton.TextColor3 = COLOR_TEXT
	closeButton.Text = "X"
	closeButton.Parent = header
	corner(closeButton, 6)

	-- ── Model selector (dropdown) ────────────────────────────────────────────
	local modelRow = Instance.new("Frame")
	modelRow.Name = "ModelRow"
	modelRow.LayoutOrder = 2
	modelRow.Size = UDim2.new(1, 0, 0, ROW_H)
	modelRow.BackgroundTransparency = 1
	modelRow.Parent = upper

	local modelLabel = Instance.new("TextLabel")
	modelLabel.Size = UDim2.new(0, 52, 1, 0)
	modelLabel.BackgroundTransparency = 1
	modelLabel.Font = Enum.Font.GothamMedium
	modelLabel.TextSize = 13
	modelLabel.TextColor3 = COLOR_MUTED
	modelLabel.TextXAlignment = Enum.TextXAlignment.Left
	modelLabel.Text = "Model:"
	modelLabel.Parent = modelRow

	local modelDropdown = Instance.new("TextButton")
	modelDropdown.Name = "ModelDropdown"
	modelDropdown.Position = UDim2.new(0, 56, 0, 0)
	modelDropdown.Size = UDim2.new(1, -56, 1, 0)
	modelDropdown.BackgroundColor3 = COLOR_INPUT
	modelDropdown.BorderSizePixel = 0
	modelDropdown.Font = Enum.Font.GothamMedium
	modelDropdown.TextSize = 13
	modelDropdown.TextColor3 = COLOR_TEXT
	modelDropdown.TextXAlignment = Enum.TextXAlignment.Left
	modelDropdown.TextTruncate = Enum.TextTruncate.AtEnd
	modelDropdown.Text = "Select model  ▼"
	modelDropdown.Parent = modelRow
	corner(modelDropdown, 6)
	sidePadding(modelDropdown, 10)

	-- The dropdown menu lives on the overlay layer so it floats above the panel.
	local modelMenu = Instance.new("Frame")
	modelMenu.Name = "ModelMenu"
	modelMenu.BackgroundColor3 = COLOR_INPUT
	modelMenu.BorderSizePixel = 0
	modelMenu.Visible = false
	modelMenu.ZIndex = 20
	modelMenu.Parent = overlayGui
	corner(modelMenu, 6)
	local modelMenuLayout = Instance.new("UIListLayout")
	modelMenuLayout.SortOrder = Enum.SortOrder.LayoutOrder
	modelMenuLayout.Parent = modelMenu

	local function hideModelMenu()
		modelMenu.Visible = false
	end

	-- One option button per allowlisted model (the set is static and shared).
	for index, modelId in Constants.AVAILABLE_MODELS do
		local option = Instance.new("TextButton")
		option.Name = "Model_" .. index
		option.LayoutOrder = index
		option.Size = UDim2.new(1, 0, 0, 28)
		option.BackgroundColor3 = COLOR_INPUT
		option.AutoButtonColor = true
		option.BorderSizePixel = 0
		option.Font = Enum.Font.Gotham
		option.TextSize = 13
		option.TextColor3 = COLOR_TEXT
		option.TextXAlignment = Enum.TextXAlignment.Left
		option.Text = "  " .. modelId
		option.ZIndex = 20
		option.Parent = modelMenu
		option.Activated:Connect(function()
			hideModelMenu()
			task.spawn(request, { action = "setModel", model = modelId })
		end)
	end

	-- ── OpenRouter API-token controls (creator/admin only) ───────────────────
	-- This row is parented into the upper region only for an authorized player
	-- (see render), so non-creators never see it and the layout reserves no space.
	local apiKeyRow = Instance.new("Frame")
	apiKeyRow.Name = "ApiKeyRow"
	apiKeyRow.LayoutOrder = 3
	apiKeyRow.Size = UDim2.new(1, 0, 0, ROW_H)
	apiKeyRow.BackgroundTransparency = 1

	local apiKeyLabel = Instance.new("TextLabel")
	apiKeyLabel.Size = UDim2.new(0, 64, 1, 0)
	apiKeyLabel.BackgroundTransparency = 1
	apiKeyLabel.Font = Enum.Font.GothamMedium
	apiKeyLabel.TextSize = 13
	apiKeyLabel.TextColor3 = COLOR_MUTED
	apiKeyLabel.TextXAlignment = Enum.TextXAlignment.Left
	apiKeyLabel.Text = "API Key:"
	apiKeyLabel.Parent = apiKeyRow

	local apiKeyButton = Instance.new("TextButton")
	apiKeyButton.Name = "ApiKeyButton"
	apiKeyButton.Position = UDim2.new(0, 68, 0, 0)
	apiKeyButton.Size = UDim2.new(1, -68, 1, 0)
	apiKeyButton.BackgroundColor3 = COLOR_INPUT
	apiKeyButton.BorderSizePixel = 0
	apiKeyButton.Font = Enum.Font.GothamMedium
	apiKeyButton.TextSize = 13
	apiKeyButton.TextColor3 = COLOR_TEXT
	apiKeyButton.Text = "Set / Change OpenRouter Token"
	apiKeyButton.Parent = apiKeyRow
	corner(apiKeyButton, 6)

	-- ── Chat-thread controls: dropdown switcher + rename + new ───────────────
	local chatBar = Instance.new("Frame")
	chatBar.Name = "ChatBar"
	chatBar.LayoutOrder = 4
	chatBar.Size = UDim2.new(1, 0, 0, ROW_H)
	chatBar.BackgroundTransparency = 1
	chatBar.Parent = upper

	-- The chat dropdown shows the active thread and (when there is more than one)
	-- opens a menu to switch. With a single chat there is nothing to switch to, so
	-- it is non-interactive and shows only the title.
	local chatDropdown = Instance.new("TextButton")
	chatDropdown.Name = "ChatDropdown"
	chatDropdown.Position = UDim2.new(0, 0, 0, 0)
	chatDropdown.Size = UDim2.new(1, -84, 1, 0)
	chatDropdown.BackgroundColor3 = COLOR_INPUT
	chatDropdown.BorderSizePixel = 0
	chatDropdown.Font = Enum.Font.Gotham
	chatDropdown.TextSize = 13
	chatDropdown.TextColor3 = COLOR_TEXT
	chatDropdown.TextXAlignment = Enum.TextXAlignment.Left
	chatDropdown.TextTruncate = Enum.TextTruncate.AtEnd
	chatDropdown.Text = "Chat"
	chatDropdown.Parent = chatBar
	corner(chatDropdown, 6)
	sidePadding(chatDropdown, 8)

	-- Inline rename box, occupying the dropdown's slot while renaming.
	local renameBox = Instance.new("TextBox")
	renameBox.Name = "RenameBox"
	renameBox.Position = UDim2.new(0, 0, 0, 0)
	renameBox.Size = UDim2.new(1, -84, 1, 0)
	renameBox.BackgroundColor3 = COLOR_INPUT
	renameBox.BorderSizePixel = 0
	renameBox.Font = Enum.Font.Gotham
	renameBox.TextSize = 13
	renameBox.TextColor3 = COLOR_TEXT
	renameBox.PlaceholderText = "Chat name..."
	renameBox.PlaceholderColor3 = COLOR_MUTED
	renameBox.Text = ""
	renameBox.ClearTextOnFocus = false
	renameBox.TextXAlignment = Enum.TextXAlignment.Left
	renameBox.TextTruncate = Enum.TextTruncate.AtEnd
	renameBox.Visible = false
	renameBox.Parent = chatBar
	corner(renameBox, 6)
	sidePadding(renameBox, 8)

	local renameButton = Instance.new("TextButton")
	renameButton.Name = "Rename"
	renameButton.AnchorPoint = Vector2.new(1, 0)
	renameButton.Position = UDim2.new(1, -32, 0, 0)
	renameButton.Size = UDim2.fromOffset(48, ROW_H)
	renameButton.BackgroundColor3 = COLOR_INPUT
	renameButton.BorderSizePixel = 0
	renameButton.Font = Enum.Font.GothamMedium
	renameButton.TextSize = 13
	renameButton.TextColor3 = COLOR_TEXT
	renameButton.Text = "Edit"
	renameButton.Parent = chatBar
	corner(renameButton, 6)

	local newChatButton = Instance.new("TextButton")
	newChatButton.Name = "NewChat"
	newChatButton.AnchorPoint = Vector2.new(1, 0)
	newChatButton.Position = UDim2.new(1, 0, 0, 0)
	newChatButton.Size = UDim2.fromOffset(ROW_H, ROW_H)
	newChatButton.BackgroundColor3 = COLOR_ACCENT
	newChatButton.BorderSizePixel = 0
	newChatButton.Font = Enum.Font.GothamBold
	newChatButton.TextSize = 18
	newChatButton.TextColor3 = COLOR_TEXT
	newChatButton.Text = "+"
	newChatButton.Parent = chatBar
	corner(newChatButton, 6)

	-- The chat menu floats on the overlay (rebuilt on open from current state).
	local chatMenu = Instance.new("Frame")
	chatMenu.Name = "ChatMenu"
	chatMenu.BackgroundColor3 = COLOR_INPUT
	chatMenu.BorderSizePixel = 0
	chatMenu.Visible = false
	chatMenu.ZIndex = 20
	chatMenu.Parent = overlayGui
	corner(chatMenu, 6)
	local chatMenuLayout = Instance.new("UIListLayout")
	chatMenuLayout.SortOrder = Enum.SortOrder.LayoutOrder
	chatMenuLayout.Parent = chatMenu

	local chatOptions: { Instance } = {}
	local function hideChatMenu()
		chatMenu.Visible = false
	end

	-- Rebuilds the switch menu from the current chat list, highlighting the active
	-- thread. Each option sends a validated switchChat intent.
	local function rebuildChatMenu(chats: { ChatSummary }, activeChatId: Types.ChatId?)
		for _, button in chatOptions do
			button:Destroy()
		end
		table.clear(chatOptions)
		for index, summary in chats do
			local option = Instance.new("TextButton")
			option.Name = "Chat_" .. index
			option.LayoutOrder = index
			option.Size = UDim2.new(1, 0, 0, 28)
			option.BackgroundColor3 = if summary.id == activeChatId then COLOR_ACCENT else COLOR_INPUT
			option.AutoButtonColor = true
			option.BorderSizePixel = 0
			option.Font = Enum.Font.Gotham
			option.TextSize = 13
			option.TextColor3 = COLOR_TEXT
			option.TextXAlignment = Enum.TextXAlignment.Left
			option.TextTruncate = Enum.TextTruncate.AtEnd
			option.Text = "  " .. summary.title
			option.ZIndex = 20
			option.Parent = chatMenu
			local chatId = summary.id
			option.Activated:Connect(function()
				hideChatMenu()
				task.spawn(request, { action = "switchChat", chatId = chatId })
			end)
			table.insert(chatOptions, option)
		end
	end

	-- ── Continue-session toggle ──────────────────────────────────────────────
	-- ON => the prompt continues the same conversation; OFF => each prompt stands
	-- alone. A hover tooltip explains it. Lives in the config region.
	local continueRow = Instance.new("Frame")
	continueRow.Name = "ContinueRow"
	continueRow.LayoutOrder = 5
	continueRow.Size = UDim2.new(1, 0, 0, CONTINUE_H)
	continueRow.BackgroundTransparency = 1
	continueRow.Parent = upper

	local continueLabel = Instance.new("TextLabel")
	continueLabel.Size = UDim2.new(1, -100, 1, 0)
	continueLabel.BackgroundTransparency = 1
	continueLabel.Font = Enum.Font.GothamMedium
	continueLabel.TextSize = 13
	continueLabel.TextColor3 = COLOR_MUTED
	continueLabel.TextXAlignment = Enum.TextXAlignment.Left
	continueLabel.Text = "Continue session:"
	continueLabel.Parent = continueRow

	local toggleButton = Instance.new("TextButton")
	toggleButton.Name = "ContinueToggle"
	toggleButton.AnchorPoint = Vector2.new(1, 0.5)
	toggleButton.Position = UDim2.new(1, 0, 0.5, 0)
	toggleButton.Size = UDim2.fromOffset(90, 30)
	toggleButton.BackgroundColor3 = COLOR_RED
	toggleButton.BorderSizePixel = 0
	toggleButton.Font = Enum.Font.GothamBold
	toggleButton.TextSize = 15
	toggleButton.TextColor3 = COLOR_TEXT
	toggleButton.Text = "OFF"
	toggleButton.Parent = continueRow
	corner(toggleButton, 8)

	-- Hover tooltip for the continue toggle (floats above it on the overlay).
	local tooltip = Instance.new("TextLabel")
	tooltip.Name = "ContinueTooltip"
	tooltip.AnchorPoint = Vector2.new(1, 1)
	tooltip.AutomaticSize = Enum.AutomaticSize.Y
	tooltip.Size = UDim2.fromOffset(240, 0)
	tooltip.BackgroundColor3 = COLOR_BG
	tooltip.BackgroundTransparency = 0.05
	tooltip.BorderSizePixel = 0
	tooltip.Font = Enum.Font.Gotham
	tooltip.TextSize = 12
	tooltip.TextColor3 = COLOR_TEXT
	tooltip.TextWrapped = true
	tooltip.TextXAlignment = Enum.TextXAlignment.Left
	tooltip.TextYAlignment = Enum.TextYAlignment.Top
	tooltip.Text = "When ON, your prompt continues this conversation — the AI remembers earlier messages in this chat. When OFF, each prompt is answered on its own."
	tooltip.Visible = false
	tooltip.ZIndex = 40
	tooltip.Parent = overlayGui
	corner(tooltip, 6)
	padding(tooltip, 8)

	-- ── LOWER region: chat result (left) + user prompt (right) ───────────────
	-- Positioned/sized in render() to sit beneath the upper region.
	local lower = Instance.new("Frame")
	lower.Name = "Lower"
	lower.Position = UDim2.new(0, 0, 0, upperHeight(false) + REGION_GAP)
	lower.Size = UDim2.new(1, 0, 1, -(upperHeight(false) + REGION_GAP))
	lower.BackgroundTransparency = 1
	lower.Parent = panel

	-- LEFT: the scrolling chat history plus the usage readout pinned at its foot.
	local leftPanel = Instance.new("Frame")
	leftPanel.Name = "ChatResult"
	leftPanel.Position = UDim2.new(0, 0, 0, 0)
	leftPanel.Size = UDim2.new(0.5, -REGION_GAP / 2, 1, 0)
	leftPanel.BackgroundTransparency = 1
	leftPanel.Parent = lower

	local scroller = Instance.new("ScrollingFrame")
	scroller.Name = "History"
	scroller.Position = UDim2.new(0, 0, 0, 0)
	scroller.Size = UDim2.new(1, 0, 1, -24)
	scroller.BackgroundColor3 = COLOR_BG
	scroller.BorderSizePixel = 0
	scroller.ScrollBarThickness = 6
	scroller.ScrollBarImageColor3 = COLOR_ACCENT
	scroller.CanvasSize = UDim2.new()
	scroller.AutomaticCanvasSize = Enum.AutomaticSize.Y
	scroller.Parent = leftPanel
	corner(scroller, 8)

	local historyLayout = Instance.new("UIListLayout")
	historyLayout.SortOrder = Enum.SortOrder.LayoutOrder
	historyLayout.Padding = UDim.new(0, 6)
	historyLayout.Parent = scroller
	local historyPad = Instance.new("UIPadding")
	historyPad.PaddingTop = UDim.new(0, 6)
	historyPad.PaddingBottom = UDim.new(0, 6)
	historyPad.PaddingLeft = UDim.new(0, 6)
	historyPad.PaddingRight = UDim.new(0, 6)
	historyPad.Parent = scroller

	local usageLabel = Instance.new("TextLabel")
	usageLabel.Name = "Usage"
	usageLabel.AnchorPoint = Vector2.new(0, 1)
	usageLabel.Position = UDim2.new(0, 0, 1, 0)
	usageLabel.Size = UDim2.new(1, 0, 0, 18)
	usageLabel.BackgroundTransparency = 1
	usageLabel.Font = Enum.Font.Gotham
	usageLabel.TextSize = 13
	usageLabel.TextColor3 = COLOR_MUTED
	usageLabel.TextXAlignment = Enum.TextXAlignment.Left
	usageLabel.Text = "Input: 0 | Output: 0 | Total: 0"
	usageLabel.Parent = leftPanel

	-- RIGHT: a wide, multi-line prompt box (room for long prompts) + a Send button
	-- spanning the foot.
	local rightPanel = Instance.new("Frame")
	rightPanel.Name = "UserPrompt"
	rightPanel.Position = UDim2.new(0.5, REGION_GAP / 2, 0, 0)
	rightPanel.Size = UDim2.new(0.5, -REGION_GAP / 2, 1, 0)
	rightPanel.BackgroundTransparency = 1
	rightPanel.Parent = lower

	-- Idle placeholder; the "waiting for AI" animation swaps this out while a
	-- request is in flight and restores it afterwards.
	local PROMPT_PLACEHOLDER = "Ask the AI anything… long prompts welcome. Enter adds a new line; press Send when ready."

	local promptBox = Instance.new("TextBox")
	promptBox.Name = "Prompt"
	promptBox.Position = UDim2.new(0, 0, 0, 0)
	promptBox.Size = UDim2.new(1, 0, 1, -48)
	promptBox.BackgroundColor3 = COLOR_INPUT
	promptBox.BorderSizePixel = 0
	promptBox.Font = Enum.Font.Gotham
	promptBox.TextSize = 14
	promptBox.TextColor3 = COLOR_TEXT
	promptBox.PlaceholderText = PROMPT_PLACEHOLDER
	promptBox.PlaceholderColor3 = COLOR_MUTED
	promptBox.Text = ""
	promptBox.ClearTextOnFocus = false
	promptBox.MultiLine = true
	promptBox.ClipsDescendants = true
	promptBox.TextWrapped = true
	promptBox.TextXAlignment = Enum.TextXAlignment.Left
	promptBox.TextYAlignment = Enum.TextYAlignment.Top
	promptBox.Parent = rightPanel
	corner(promptBox, 8)
	padding(promptBox, 10)

	-- A gentle background pulse played while waiting for the AI response, paired
	-- with the animated placeholder below. Loops (-1) and reverses for a breathe.
	local promptPulse = TweenService:Create(
		promptBox,
		TweenInfo.new(0.8, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
		{ BackgroundColor3 = COLOR_INPUT:Lerp(COLOR_ACCENT, 0.28) }
	)

	local sendButton = Instance.new("TextButton")
	sendButton.Name = "Send"
	sendButton.AnchorPoint = Vector2.new(0, 1)
	sendButton.Position = UDim2.new(0, 0, 1, 0)
	sendButton.Size = UDim2.new(1, 0, 0, 40)
	sendButton.BackgroundColor3 = COLOR_ACCENT
	sendButton.BorderSizePixel = 0
	sendButton.Font = Enum.Font.GothamBold
	sendButton.TextSize = 15
	sendButton.TextColor3 = COLOR_TEXT
	sendButton.Text = "Send"
	sendButton.Parent = rightPanel
	corner(sendButton, 8)

	-- ── Passphrase modal (overlay; shown only to authorized players) ─────────
	local backdrop = Instance.new("Frame")
	backdrop.Name = "PassphraseBackdrop"
	backdrop.Size = UDim2.fromScale(1, 1)
	backdrop.BackgroundColor3 = Color3.fromRGB(0, 0, 0)
	backdrop.BackgroundTransparency = 0.45
	backdrop.BorderSizePixel = 0
	backdrop.Visible = false
	-- Active blocks click-through so the prompt behaves as a modal.
	backdrop.Active = true
	backdrop.ZIndex = 30
	backdrop.Parent = overlayGui

	local modal = Instance.new("Frame")
	modal.Name = "PassphraseModal"
	modal.AnchorPoint = Vector2.new(0.5, 0.5)
	modal.Position = UDim2.fromScale(0.5, 0.5)
	modal.Size = UDim2.fromOffset(380, 240)
	modal.BackgroundColor3 = COLOR_PANEL
	modal.BorderSizePixel = 0
	modal.ZIndex = 31
	modal.Parent = backdrop
	corner(modal, 12)
	padding(modal, 16)

	local modalLayout = Instance.new("UIListLayout")
	modalLayout.SortOrder = Enum.SortOrder.LayoutOrder
	modalLayout.Padding = UDim.new(0, 10)
	modalLayout.Parent = modal

	local modalTitle = Instance.new("TextLabel")
	modalTitle.LayoutOrder = 1
	modalTitle.Size = UDim2.new(1, 0, 0, 24)
	modalTitle.BackgroundTransparency = 1
	modalTitle.Font = Enum.Font.GothamBold
	modalTitle.TextSize = 17
	modalTitle.TextColor3 = COLOR_TEXT
	modalTitle.TextXAlignment = Enum.TextXAlignment.Left
	modalTitle.Text = "Set Encryption Passphrase"
	modalTitle.ZIndex = 31
	modalTitle.Parent = modal

	local modalBody = Instance.new("TextLabel")
	modalBody.LayoutOrder = 2
	modalBody.Size = UDim2.new(1, 0, 0, 60)
	modalBody.BackgroundTransparency = 1
	modalBody.Font = Enum.Font.Gotham
	modalBody.TextSize = 13
	modalBody.TextColor3 = COLOR_MUTED
	modalBody.TextWrapped = true
	modalBody.TextXAlignment = Enum.TextXAlignment.Left
	modalBody.TextYAlignment = Enum.TextYAlignment.Top
	modalBody.Text = "No passphrase is set. It encrypts the stored OpenRouter key and is required to unlock the AI. Enter one (min 8 characters) to provision it."
	modalBody.ZIndex = 31
	modalBody.Parent = modal

	local passphraseBox = Instance.new("TextBox")
	passphraseBox.Name = "PassphraseInput"
	passphraseBox.LayoutOrder = 3
	passphraseBox.Size = UDim2.new(1, 0, 0, 38)
	passphraseBox.BackgroundColor3 = COLOR_INPUT
	passphraseBox.BorderSizePixel = 0
	passphraseBox.Font = Enum.Font.Gotham
	passphraseBox.TextSize = 14
	passphraseBox.TextColor3 = COLOR_TEXT
	passphraseBox.PlaceholderText = "Enter passphrase..."
	passphraseBox.PlaceholderColor3 = COLOR_MUTED
	passphraseBox.Text = ""
	passphraseBox.ClearTextOnFocus = false
	passphraseBox.TextXAlignment = Enum.TextXAlignment.Left
	passphraseBox.ZIndex = 31
	passphraseBox.Parent = modal
	corner(passphraseBox, 8)
	sidePadding(passphraseBox, 10)

	local modalStatus = Instance.new("TextLabel")
	modalStatus.LayoutOrder = 4
	modalStatus.Size = UDim2.new(1, 0, 0, 16)
	modalStatus.BackgroundTransparency = 1
	modalStatus.Font = Enum.Font.Gotham
	modalStatus.TextSize = 12
	modalStatus.TextColor3 = COLOR_RED
	modalStatus.TextXAlignment = Enum.TextXAlignment.Left
	modalStatus.Text = ""
	modalStatus.ZIndex = 31
	modalStatus.Parent = modal

	local saveButton = Instance.new("TextButton")
	saveButton.Name = "SavePassphrase"
	saveButton.LayoutOrder = 5
	saveButton.Size = UDim2.new(1, 0, 0, 38)
	saveButton.BackgroundColor3 = COLOR_ACCENT
	saveButton.BorderSizePixel = 0
	saveButton.Font = Enum.Font.GothamBold
	saveButton.TextSize = 14
	saveButton.TextColor3 = COLOR_TEXT
	saveButton.Text = "Save Passphrase"
	saveButton.ZIndex = 31
	saveButton.Parent = modal
	corner(saveButton, 8)

	local function submitPassphrase()
		local text = passphraseBox.Text
		if #text < 8 then
			modalStatus.TextColor3 = COLOR_RED
			modalStatus.Text = "Passphrase must be at least 8 characters."
			return
		end
		modalStatus.TextColor3 = COLOR_MUTED
		modalStatus.Text = "Saving..."
		saveButton.AutoButtonColor = false
		task.spawn(function()
			local ok, result = pcall(request, { action = "setPassphrase", passphrase = text })
			saveButton.AutoButtonColor = true
			if ok and type(result) == "table" and result.ok then
				passphraseBox.Text = ""
				modalStatus.Text = ""
				-- The server snapshot clears needsPassphrase (hiding this modal) and,
				-- when no key is stored yet, sets needsApiKey to pop the token modal.
			else
				modalStatus.TextColor3 = COLOR_RED
				local reason = if type(result) == "table" then result.reason else "request failed"
				modalStatus.Text = "Failed: " .. tostring(reason)
			end
		end)
	end

	saveButton.Activated:Connect(submitPassphrase)
	passphraseBox.FocusLost:Connect(function(enterPressed: boolean)
		if enterPressed then
			submitPassphrase()
		end
	end)

	-- ── OpenRouter API-token modal (overlay; authorized players) ─────────────
	-- Opens automatically when the server reports needsApiKey (e.g. right after the
	-- passphrase is provisioned) and can be reopened anytime via the API-key button.
	-- Unlike the passphrase modal it is dismissable (a creator may set it later).
	local apiKeyBackdrop = Instance.new("Frame")
	apiKeyBackdrop.Name = "ApiKeyBackdrop"
	apiKeyBackdrop.Size = UDim2.fromScale(1, 1)
	apiKeyBackdrop.BackgroundColor3 = Color3.fromRGB(0, 0, 0)
	apiKeyBackdrop.BackgroundTransparency = 0.45
	apiKeyBackdrop.BorderSizePixel = 0
	apiKeyBackdrop.Visible = false
	apiKeyBackdrop.Active = true
	apiKeyBackdrop.ZIndex = 32
	apiKeyBackdrop.Parent = overlayGui

	local apiKeyModal = Instance.new("Frame")
	apiKeyModal.Name = "ApiKeyModal"
	apiKeyModal.AnchorPoint = Vector2.new(0.5, 0.5)
	apiKeyModal.Position = UDim2.fromScale(0.5, 0.5)
	apiKeyModal.Size = UDim2.fromOffset(400, 260)
	apiKeyModal.BackgroundColor3 = COLOR_PANEL
	apiKeyModal.BorderSizePixel = 0
	apiKeyModal.ZIndex = 33
	apiKeyModal.Parent = apiKeyBackdrop
	corner(apiKeyModal, 12)
	padding(apiKeyModal, 16)

	local apiKeyClose = Instance.new("TextButton")
	apiKeyClose.Name = "Close"
	apiKeyClose.AnchorPoint = Vector2.new(1, 0)
	apiKeyClose.Position = UDim2.new(1, 0, 0, 0)
	apiKeyClose.Size = UDim2.fromOffset(26, 26)
	apiKeyClose.BackgroundColor3 = COLOR_INPUT
	apiKeyClose.BorderSizePixel = 0
	apiKeyClose.Font = Enum.Font.GothamBold
	apiKeyClose.TextSize = 14
	apiKeyClose.TextColor3 = COLOR_TEXT
	apiKeyClose.Text = "X"
	apiKeyClose.ZIndex = 34
	apiKeyClose.Parent = apiKeyModal
	corner(apiKeyClose, 6)

	local apiKeyModalLayout = Instance.new("UIListLayout")
	apiKeyModalLayout.SortOrder = Enum.SortOrder.LayoutOrder
	apiKeyModalLayout.Padding = UDim.new(0, 10)
	apiKeyModalLayout.Parent = apiKeyModal

	local apiKeyTitle = Instance.new("TextLabel")
	apiKeyTitle.LayoutOrder = 1
	apiKeyTitle.Size = UDim2.new(1, -30, 0, 24)
	apiKeyTitle.BackgroundTransparency = 1
	apiKeyTitle.Font = Enum.Font.GothamBold
	apiKeyTitle.TextSize = 17
	apiKeyTitle.TextColor3 = COLOR_TEXT
	apiKeyTitle.TextXAlignment = Enum.TextXAlignment.Left
	apiKeyTitle.Text = "OpenRouter API Token"
	apiKeyTitle.ZIndex = 33
	apiKeyTitle.Parent = apiKeyModal

	local apiKeyBody = Instance.new("TextLabel")
	apiKeyBody.LayoutOrder = 2
	apiKeyBody.Size = UDim2.new(1, 0, 0, 72)
	apiKeyBody.BackgroundTransparency = 1
	apiKeyBody.Font = Enum.Font.Gotham
	apiKeyBody.TextSize = 13
	apiKeyBody.TextColor3 = COLOR_MUTED
	apiKeyBody.TextWrapped = true
	apiKeyBody.TextXAlignment = Enum.TextXAlignment.Left
	apiKeyBody.TextYAlignment = Enum.TextYAlignment.Top
	apiKeyBody.Text = "Paste your OpenRouter API token. It is encrypted with the passphrase and stored server-side only — it never replicates to other players. Saving here sets or replaces the current token."
	apiKeyBody.ZIndex = 33
	apiKeyBody.Parent = apiKeyModal

	local apiKeyBox = Instance.new("TextBox")
	apiKeyBox.Name = "ApiKeyInput"
	apiKeyBox.LayoutOrder = 3
	apiKeyBox.Size = UDim2.new(1, 0, 0, 38)
	apiKeyBox.BackgroundColor3 = COLOR_INPUT
	apiKeyBox.BorderSizePixel = 0
	apiKeyBox.Font = Enum.Font.Gotham
	apiKeyBox.TextSize = 14
	apiKeyBox.TextColor3 = COLOR_TEXT
	apiKeyBox.PlaceholderText = "sk-or-..."
	apiKeyBox.PlaceholderColor3 = COLOR_MUTED
	apiKeyBox.Text = ""
	apiKeyBox.ClearTextOnFocus = false
	apiKeyBox.TextXAlignment = Enum.TextXAlignment.Left
	apiKeyBox.TextTruncate = Enum.TextTruncate.AtEnd
	apiKeyBox.ZIndex = 33
	apiKeyBox.Parent = apiKeyModal
	corner(apiKeyBox, 8)
	sidePadding(apiKeyBox, 10)

	local apiKeyStatus = Instance.new("TextLabel")
	apiKeyStatus.LayoutOrder = 4
	apiKeyStatus.Size = UDim2.new(1, 0, 0, 16)
	apiKeyStatus.BackgroundTransparency = 1
	apiKeyStatus.Font = Enum.Font.Gotham
	apiKeyStatus.TextSize = 12
	apiKeyStatus.TextColor3 = COLOR_RED
	apiKeyStatus.TextXAlignment = Enum.TextXAlignment.Left
	apiKeyStatus.Text = ""
	apiKeyStatus.ZIndex = 33
	apiKeyStatus.Parent = apiKeyModal

	local apiKeySave = Instance.new("TextButton")
	apiKeySave.Name = "SaveApiKey"
	apiKeySave.LayoutOrder = 5
	apiKeySave.Size = UDim2.new(1, 0, 0, 38)
	apiKeySave.BackgroundColor3 = COLOR_ACCENT
	apiKeySave.BorderSizePixel = 0
	apiKeySave.Font = Enum.Font.GothamBold
	apiKeySave.TextSize = 14
	apiKeySave.TextColor3 = COLOR_TEXT
	apiKeySave.Text = "Save Token"
	apiKeySave.ZIndex = 33
	apiKeySave.Parent = apiKeyModal
	corner(apiKeySave, 8)

	-- Modal visibility is local UI state: the server only tells us whether a key is
	-- *needed*; opening/closing is the user's choice.
	local apiKeyModalOpen = false
	local prevNeedsApiKey = false

	local function setApiKeyModal(open: boolean)
		apiKeyModalOpen = open
		apiKeyBackdrop.Visible = open
		if open then
			apiKeyStatus.Text = ""
			apiKeyBox:CaptureFocus()
		end
	end

	local function submitApiKey()
		local text = Text.trim(apiKeyBox.Text)
		if #text == 0 then
			apiKeyStatus.TextColor3 = COLOR_RED
			apiKeyStatus.Text = "Enter your OpenRouter API token."
			return
		end
		apiKeyStatus.TextColor3 = COLOR_MUTED
		apiKeyStatus.Text = "Saving..."
		apiKeySave.AutoButtonColor = false
		task.spawn(function()
			local ok, result = pcall(request, { action = "setApiKey", apiKey = text })
			apiKeySave.AutoButtonColor = true
			if ok and type(result) == "table" and result.ok then
				apiKeyBox.Text = ""
				setApiKeyModal(false)
			else
				apiKeyStatus.TextColor3 = COLOR_RED
				local reason = if type(result) == "table" then result.reason else "request failed"
				apiKeyStatus.Text = "Failed: " .. tostring(reason)
			end
		end)
	end

	apiKeySave.Activated:Connect(submitApiKey)
	apiKeyClose.Activated:Connect(function()
		setApiKeyModal(false)
	end)
	apiKeyButton.Activated:Connect(function()
		hideModelMenu()
		hideChatMenu()
		setApiKeyModal(true)
	end)
	apiKeyBox.FocusLost:Connect(function(enterPressed: boolean)
		if enterPressed then
			submitApiKey()
		end
	end)

	-- ── Rendering from read-only state ───────────────────────────────────────
	local bubbles: { Instance } = {}

	-- The player's just-sent prompt, shown in the chat immediately (optimistic)
	-- while the server runs the AI workflow. It is cleared once the authoritative
	-- snapshot that includes it arrives (see render), or on a failed request.
	local pendingPrompt: string? = nil

	-- Builds one chat bubble and appends it to the history + bubble list. A muted
	-- "pending" user bubble (the optimistic prompt) renders a touch dimmer so it
	-- reads as not-yet-confirmed.
	local function addBubble(role: ChatRole, content: string, index: number, pending: boolean)
		local isUser = role == "user"
		local frame = Instance.new("Frame")
		frame.Name = "Message"
		frame.LayoutOrder = index
		frame.Size = UDim2.new(1, -6, 0, 0)
		frame.AutomaticSize = Enum.AutomaticSize.Y
		frame.BackgroundColor3 = if isUser then COLOR_USER else COLOR_AI
		frame.BackgroundTransparency = if pending then 0.35 else 0
		frame.BorderSizePixel = 0
		frame.Parent = scroller
		corner(frame, 8)
		local framePad = Instance.new("UIPadding")
		framePad.PaddingTop = UDim.new(0, 6)
		framePad.PaddingBottom = UDim.new(0, 6)
		framePad.PaddingLeft = UDim.new(0, 8)
		framePad.PaddingRight = UDim.new(0, 8)
		framePad.Parent = frame

		local label = Instance.new("TextLabel")
		label.Size = UDim2.new(1, 0, 0, 0)
		label.AutomaticSize = Enum.AutomaticSize.Y
		label.BackgroundTransparency = 1
		label.Font = Enum.Font.Gotham
		label.TextSize = 14
		label.TextColor3 = COLOR_TEXT
		label.TextWrapped = true
		label.TextXAlignment = Enum.TextXAlignment.Left
		label.TextYAlignment = Enum.TextYAlignment.Top
		label.Text = (if isUser then "You: " else "AI: ") .. content
		label.Parent = frame

		table.insert(bubbles, frame)
	end

	local function renderMessages(messages: { ChatMessage })
		for _, bubble in bubbles do
			bubble:Destroy()
		end
		table.clear(bubbles)

		for index, message in messages do
			addBubble(message.role, message.content, index, false)
		end

		-- Optimistic prompt: show it right after the authoritative history so the
		-- player sees their message instantly, before the AI answer comes back.
		if pendingPrompt ~= nil then
			addBubble("user", pendingPrompt, #messages + 1, true)
		end

		-- Keep the newest message in view.
		task.defer(function()
			scroller.CanvasPosition = Vector2.new(0, scroller.AbsoluteCanvasSize.Y)
		end)
	end

	local function applyContinueVisual(enabled: boolean)
		toggleButton.Text = if enabled then "ON" else "OFF"
		toggleButton.BackgroundColor3 = if enabled then COLOR_GREEN else COLOR_RED
	end

	-- Returns the active thread's title and the total thread count (used for both
	-- the dropdown header and to seed the rename flow).
	local function activeChatInfo(state: ClientState): (number, string)
		local total = #state.chats
		local activeTitle = ""
		for _, summary in state.chats do
			if summary.id == state.activeChatId then
				activeTitle = summary.title
			end
		end
		return total, activeTitle
	end

	local function render(state: ClientState)
		-- Creators are never charged tokens (they bypass the gate and the per-request
		-- charge server-side), so show their balance as Unlimited rather than a count.
		tokenLabel.Text = if state.isCreator then "Tokens: Unlimited" else string.format("Tokens: %d", state.tokenBalance)
		usageLabel.Text = string.format(
			"Input: %d | Output: %d | Total: %d",
			state.lastUsage.input,
			state.lastUsage.output,
			state.lastUsage.total
		)
		applyContinueVisual(state.continueSession)
		modelDropdown.Text = (if state.model ~= "" then state.model else "Select model") .. "  ▼"

		-- Passphrase modal: visible only when the server says this player needs it.
		backdrop.Visible = state.needsPassphrase

		-- API-token affordances are creator-only. Parent the row once (so the upper
		-- layout reserves space for it only then) and resize the two regions so the
		-- lower split sits beneath the taller config area.
		if state.isCreator and apiKeyRow.Parent == nil then
			apiKeyRow.Parent = upper
		end
		local upperH = upperHeight(state.isCreator)
		upper.Size = UDim2.new(1, 0, 0, upperH)
		lower.Position = UDim2.new(0, 0, 0, upperH + REGION_GAP)
		lower.Size = UDim2.new(1, 0, 1, -(upperH + REGION_GAP))
		apiKeyButton.Text = if state.needsApiKey then "Set OpenRouter Token" else "Change OpenRouter Token"

		-- Auto-open the API-token modal the first time a key becomes needed.
		if state.needsApiKey and not prevNeedsApiKey then
			setApiKeyModal(true)
		end
		prevNeedsApiKey = state.needsApiKey

		-- Chat dropdown header: just the chat name, with a dropdown arrow only when
		-- there is more than one thread to switch between.
		local total, activeTitle = activeChatInfo(state)
		local switchable = total > 1
		chatDropdown.Active = switchable
		chatDropdown.AutoButtonColor = switchable
		if total == 0 then
			chatDropdown.Text = "No chats"
		elseif switchable then
			chatDropdown.Text = activeTitle .. "  ▼"
		else
			chatDropdown.Text = activeTitle
		end

		-- Once the authoritative history includes our optimistic prompt (the most
		-- recent user turn matches it), the snapshot has committed it — drop the
		-- pending copy so renderMessages doesn't show it twice.
		if pendingPrompt ~= nil then
			for index = #state.messages, 1, -1 do
				local message = state.messages[index]
				if message.role == "user" then
					if message.content == pendingPrompt then
						pendingPrompt = nil
					end
					break
				end
			end
		end

		renderMessages(state.messages)
	end

	-- The controller is the single source of truth; re-render on every change.
	AgentController.onChanged(render)

	-- ── Intent wiring (send commands; never mutate state locally) ────────────
	local busy = false
	-- Bumped on every busy transition so a stale animation loop from a prior
	-- request stops as soon as a new one starts (or the request ends).
	local thinkingToken = 0

	-- Drives the "waiting for AI" animation inside the prompt box: the background
	-- gently pulses and the placeholder cycles its trailing dots, so the input
	-- reads as actively working while the answer is computed.
	local function setBusy(value: boolean)
		busy = value
		thinkingToken += 1
		sendButton.Text = if value then "Thinking…" else "Send"
		sendButton.AutoButtonColor = not value
		promptBox.TextEditable = not value

		if value then
			promptPulse:Play()
			local myToken = thinkingToken
			task.spawn(function()
				local dots = 0
				while busy and thinkingToken == myToken do
					promptBox.PlaceholderText = "Waiting for AI response" .. string.rep(".", dots)
					dots = (dots + 1) % 4
					task.wait(0.35)
				end
			end)
		else
			promptPulse:Cancel()
			promptBox.BackgroundColor3 = COLOR_INPUT
			promptBox.PlaceholderText = PROMPT_PLACEHOLDER
		end
	end

	local function submitPrompt()
		if busy then
			return
		end
		local text = Text.trim(promptBox.Text)
		if #text == 0 then
			return
		end
		promptBox.Text = ""

		-- Show the player's message in the chat immediately (optimistic) instead of
		-- waiting for the AI round-trip; the snapshot reconciles it on arrival.
		pendingPrompt = text
		renderMessages(AgentController.getState().messages)

		setBusy(true)
		task.spawn(function()
			-- The server appends the turn and pushes a snapshot that re-renders the
			-- history + usage; on success that snapshot clears pendingPrompt (render).
			local ok, result = pcall(request, { action = "ask", prompt = text })
			if not ok or type(result) ~= "table" or not result.ok then
				local reason = if type(result) == "table" then result.reason else "request failed"
				usageLabel.Text = "Error: " .. tostring(reason)
				-- The request never committed; drop the optimistic bubble.
				pendingPrompt = nil
				renderMessages(AgentController.getState().messages)
			end
			setBusy(false)
		end)
	end

	-- Send is the only submit for the wide prompt box: it is multi-line, so Enter
	-- inserts a newline (long prompts welcome) rather than sending.
	sendButton.Activated:Connect(submitPrompt)

	toggleButton.Activated:Connect(function()
		-- Optimistic visual flip for snappy feedback; the server snapshot
		-- reconciles the authoritative value.
		local desired = not AgentController.getState().continueSession
		applyContinueVisual(desired)
		task.spawn(request, { action = "setContinue", enabled = desired })
	end)
	toggleButton.MouseEnter:Connect(function()
		local pos = toggleButton.AbsolutePosition
		local size = toggleButton.AbsoluteSize
		-- Anchor the tooltip's bottom-right just above the toggle so it grows upward.
		tooltip.Position = UDim2.fromOffset(pos.X + size.X, pos.Y - 8)
		tooltip.Visible = true
	end)
	toggleButton.MouseLeave:Connect(function()
		tooltip.Visible = false
	end)

	-- Chat dropdown opens the switch menu (only meaningful with >1 thread).
	chatDropdown.Activated:Connect(function()
		if chatMenu.Visible then
			hideChatMenu()
			return
		end
		local current = AgentController.getState()
		if #current.chats <= 1 then
			return
		end
		hideModelMenu()
		rebuildChatMenu(current.chats, current.activeChatId)
		local pos = chatDropdown.AbsolutePosition
		local size = chatDropdown.AbsoluteSize
		chatMenu.Position = UDim2.fromOffset(pos.X, pos.Y + size.Y + 2)
		chatMenu.Size = UDim2.fromOffset(size.X, #current.chats * 28)
		chatMenu.Visible = true
	end)

	-- Inline rename of the active thread. We pin the chat id at edit-start so a
	-- mid-edit snapshot can't retarget the rename.
	local renamingChatId: Types.ChatId? = nil

	renameButton.Activated:Connect(function()
		local current = AgentController.getState()
		local chatId = current.activeChatId
		if chatId == nil then
			return
		end
		local _, activeTitle = activeChatInfo(current)
		renamingChatId = chatId
		hideModelMenu()
		hideChatMenu()
		chatDropdown.Visible = false
		renameBox.Visible = true
		renameBox.Text = activeTitle
		renameBox:CaptureFocus()
	end)
	renameBox.FocusLost:Connect(function()
		local chatId = renamingChatId
		renamingChatId = nil
		renameBox.Visible = false
		chatDropdown.Visible = true
		if chatId == nil then
			return
		end
		local title = Text.trim(renameBox.Text)
		if #title == 0 then
			return -- empty: treat as cancel, keep the old title
		end
		task.spawn(request, { action = "renameChat", chatId = chatId, title = title })
	end)

	newChatButton.Activated:Connect(function()
		hideChatMenu()
		task.spawn(request, { action = "newChat" })
	end)

	launcher.Activated:Connect(function()
		panel.Visible = not panel.Visible
		if not panel.Visible then
			hideModelMenu()
			hideChatMenu()
		end
	end)
	closeButton.Activated:Connect(function()
		panel.Visible = false
		hideModelMenu()
		hideChatMenu()
	end)

	modelDropdown.Activated:Connect(function()
		if modelMenu.Visible then
			hideModelMenu()
			return
		end
		-- Position the menu directly under the dropdown using true screen pixels
		-- (the overlay ignores the GUI inset, so AbsolutePosition lines up).
		hideChatMenu()
		local pos = modelDropdown.AbsolutePosition
		local size = modelDropdown.AbsoluteSize
		modelMenu.Position = UDim2.fromOffset(pos.X, pos.Y + size.Y + 2)
		modelMenu.Size = UDim2.fromOffset(size.X, #Constants.AVAILABLE_MODELS * 28)
		modelMenu.Visible = true
	end)

	screenGui.Parent = playerGui
	overlayGui.Parent = playerGui
	return screenGui
end

return AgentGui
