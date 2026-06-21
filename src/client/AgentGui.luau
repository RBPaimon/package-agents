--!strict
-- AgentGui builds the player's AI chat panel: a prompt input, a scrolling chat
-- history, a "continue session" toggle, chat-thread controls, a usage readout
-- and a token balance.
--
-- It is presentation only. It RENDERS from AgentController (the read-only mirror
-- of server state) and SENDS user intents through the `request` callback handed
-- in by the bootstrap (which invokes the server RemoteFunction). It never holds
-- authoritative state: the chat history, token balance and usage all come from
-- the server, and the panel simply reflects the latest snapshot.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local AgentsShared = ReplicatedStorage:WaitForChild("AgentsShared")

local Types = require(AgentsShared:WaitForChild("Types"))
local AgentController = require(script.Parent:WaitForChild("AgentController"))

type ClientState = Types.ClientState
type ChatMessage = Types.ChatMessage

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

-- Builds the panel and wires it to the controller + request callback. Returns
-- the ScreenGui.
function AgentGui.mount(request: RequestFn): ScreenGui
	local localPlayer = Players.LocalPlayer :: Player
	local playerGui = localPlayer:WaitForChild("PlayerGui")

	local screenGui = Instance.new("ScreenGui")
	screenGui.Name = "AgentChat"
	screenGui.ResetOnSpawn = false
	screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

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

	-- Main panel, hidden until opened.
	local panel = Instance.new("Frame")
	panel.Name = "Panel"
	panel.AnchorPoint = Vector2.new(1, 1)
	panel.Position = UDim2.new(1, -20, 1, -68)
	panel.Size = UDim2.fromOffset(380, 520)
	panel.BackgroundColor3 = COLOR_PANEL
	panel.BorderSizePixel = 0
	panel.Visible = false
	panel.Parent = screenGui
	corner(panel, 12)
	padding(panel, 12)

	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Vertical
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, 8)
	layout.Parent = panel

	-- ── Header: title + token balance + close ───────────────────────────────
	local header = Instance.new("Frame")
	header.Name = "Header"
	header.LayoutOrder = 1
	header.Size = UDim2.new(1, 0, 0, 26)
	header.BackgroundTransparency = 1
	header.Parent = panel

	local title = Instance.new("TextLabel")
	title.Size = UDim2.new(1, -150, 1, 0)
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
	tokenLabel.Size = UDim2.new(0, 116, 1, 0)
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
	closeButton.Position = UDim2.new(1, 0, 0, 0)
	closeButton.Size = UDim2.fromOffset(26, 26)
	closeButton.BackgroundColor3 = COLOR_INPUT
	closeButton.BorderSizePixel = 0
	closeButton.Font = Enum.Font.GothamBold
	closeButton.TextSize = 14
	closeButton.TextColor3 = COLOR_TEXT
	closeButton.Text = "X"
	closeButton.Parent = header
	corner(closeButton, 6)

	-- ── Chat-thread controls ─────────────────────────────────────────────────
	local chatBar = Instance.new("Frame")
	chatBar.Name = "ChatBar"
	chatBar.LayoutOrder = 2
	chatBar.Size = UDim2.new(1, 0, 0, 28)
	chatBar.BackgroundTransparency = 1
	chatBar.Parent = panel

	local chatTitle = Instance.new("TextLabel")
	chatTitle.Size = UDim2.new(1, -150, 1, 0)
	chatTitle.BackgroundColor3 = COLOR_BG
	chatTitle.BorderSizePixel = 0
	chatTitle.Font = Enum.Font.Gotham
	chatTitle.TextSize = 13
	chatTitle.TextColor3 = COLOR_MUTED
	chatTitle.TextXAlignment = Enum.TextXAlignment.Left
	chatTitle.Text = "Chat"
	chatTitle.Parent = chatBar
	corner(chatTitle, 6)
	local chatTitlePad = Instance.new("UIPadding")
	chatTitlePad.PaddingLeft = UDim.new(0, 8)
	chatTitlePad.Parent = chatTitle

	local switchButton = Instance.new("TextButton")
	switchButton.Name = "Switch"
	switchButton.AnchorPoint = Vector2.new(1, 0)
	switchButton.Position = UDim2.new(1, -38, 0, 0)
	switchButton.Size = UDim2.fromOffset(104, 28)
	switchButton.BackgroundColor3 = COLOR_INPUT
	switchButton.BorderSizePixel = 0
	switchButton.Font = Enum.Font.GothamMedium
	switchButton.TextSize = 13
	switchButton.TextColor3 = COLOR_TEXT
	switchButton.Text = "Switch Chat"
	switchButton.Parent = chatBar
	corner(switchButton, 6)

	local newChatButton = Instance.new("TextButton")
	newChatButton.Name = "NewChat"
	newChatButton.AnchorPoint = Vector2.new(1, 0)
	newChatButton.Position = UDim2.new(1, 0, 0, 0)
	newChatButton.Size = UDim2.fromOffset(28, 28)
	newChatButton.BackgroundColor3 = COLOR_ACCENT
	newChatButton.BorderSizePixel = 0
	newChatButton.Font = Enum.Font.GothamBold
	newChatButton.TextSize = 18
	newChatButton.TextColor3 = COLOR_TEXT
	newChatButton.Text = "+"
	newChatButton.Parent = chatBar
	corner(newChatButton, 6)

	-- ── Scrolling chat history ───────────────────────────────────────────────
	local scroller = Instance.new("ScrollingFrame")
	scroller.Name = "History"
	scroller.LayoutOrder = 3
	scroller.Size = UDim2.new(1, 0, 1, -150)
	scroller.BackgroundColor3 = COLOR_BG
	scroller.BorderSizePixel = 0
	scroller.ScrollBarThickness = 6
	scroller.ScrollBarImageColor3 = COLOR_ACCENT
	scroller.CanvasSize = UDim2.new()
	scroller.AutomaticCanvasSize = Enum.AutomaticSize.Y
	scroller.Parent = panel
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

	-- ── Usage readout ────────────────────────────────────────────────────────
	local usageLabel = Instance.new("TextLabel")
	usageLabel.Name = "Usage"
	usageLabel.LayoutOrder = 4
	usageLabel.Size = UDim2.new(1, 0, 0, 18)
	usageLabel.BackgroundTransparency = 1
	usageLabel.Font = Enum.Font.Gotham
	usageLabel.TextSize = 13
	usageLabel.TextColor3 = COLOR_MUTED
	usageLabel.TextXAlignment = Enum.TextXAlignment.Left
	usageLabel.Text = "Input: 0 | Output: 0 | Total: 0"
	usageLabel.Parent = panel

	-- ── Input row: prompt + continue toggle + send ───────────────────────────
	local inputRow = Instance.new("Frame")
	inputRow.Name = "InputRow"
	inputRow.LayoutOrder = 5
	inputRow.Size = UDim2.new(1, 0, 0, 40)
	inputRow.BackgroundTransparency = 1
	inputRow.Parent = panel

	local promptBox = Instance.new("TextBox")
	promptBox.Name = "Prompt"
	promptBox.Size = UDim2.new(1, -168, 1, 0)
	promptBox.BackgroundColor3 = COLOR_INPUT
	promptBox.BorderSizePixel = 0
	promptBox.Font = Enum.Font.Gotham
	promptBox.TextSize = 14
	promptBox.TextColor3 = COLOR_TEXT
	promptBox.PlaceholderText = "Ask the AI..."
	promptBox.PlaceholderColor3 = COLOR_MUTED
	promptBox.Text = ""
	promptBox.ClearTextOnFocus = false
	promptBox.TextXAlignment = Enum.TextXAlignment.Left
	promptBox.TextTruncate = Enum.TextTruncate.AtEnd
	promptBox.Parent = inputRow
	corner(promptBox, 8)
	local promptPad = Instance.new("UIPadding")
	promptPad.PaddingLeft = UDim.new(0, 10)
	promptPad.PaddingRight = UDim.new(0, 10)
	promptPad.Parent = promptBox

	-- Continue Session toggle: ON => "TEXT ON" / green, OFF => "TEXT OFF" / red.
	local toggleButton = Instance.new("TextButton")
	toggleButton.Name = "ContinueToggle"
	toggleButton.AnchorPoint = Vector2.new(1, 0)
	toggleButton.Position = UDim2.new(1, -64, 0, 0)
	toggleButton.Size = UDim2.fromOffset(90, 40)
	toggleButton.BackgroundColor3 = COLOR_RED
	toggleButton.BorderSizePixel = 0
	toggleButton.Font = Enum.Font.GothamBold
	toggleButton.TextSize = 13
	toggleButton.TextColor3 = COLOR_TEXT
	toggleButton.Text = "TEXT OFF"
	toggleButton.Parent = inputRow
	corner(toggleButton, 8)

	local sendButton = Instance.new("TextButton")
	sendButton.Name = "Send"
	sendButton.AnchorPoint = Vector2.new(1, 0)
	sendButton.Position = UDim2.new(1, 0, 0, 0)
	sendButton.Size = UDim2.fromOffset(58, 40)
	sendButton.BackgroundColor3 = COLOR_ACCENT
	sendButton.BorderSizePixel = 0
	sendButton.Font = Enum.Font.GothamBold
	sendButton.TextSize = 14
	sendButton.TextColor3 = COLOR_TEXT
	sendButton.Text = "Send"
	sendButton.Parent = inputRow
	corner(sendButton, 8)

	-- ── Rendering from read-only state ───────────────────────────────────────
	local bubbles: { Instance } = {}

	local function renderMessages(messages: { ChatMessage })
		for _, bubble in bubbles do
			bubble:Destroy()
		end
		table.clear(bubbles)

		for index, message in messages do
			local isUser = message.role == "user"
			local frame = Instance.new("Frame")
			frame.Name = "Message"
			frame.LayoutOrder = index
			frame.Size = UDim2.new(1, -6, 0, 0)
			frame.AutomaticSize = Enum.AutomaticSize.Y
			frame.BackgroundColor3 = if isUser then COLOR_USER else COLOR_AI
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
			label.Text = (if isUser then "You: " else "AI: ") .. message.content
			label.Parent = frame

			table.insert(bubbles, frame)
		end

		-- Keep the newest message in view.
		task.defer(function()
			scroller.CanvasPosition = Vector2.new(0, scroller.AbsoluteCanvasSize.Y)
		end)
	end

	local function applyContinueVisual(enabled: boolean)
		toggleButton.Text = if enabled then "TEXT ON" else "TEXT OFF"
		toggleButton.BackgroundColor3 = if enabled then COLOR_GREEN else COLOR_RED
	end

	local function render(state: ClientState)
		tokenLabel.Text = string.format("Tokens: %d", state.tokenBalance)
		usageLabel.Text = string.format(
			"Input: %d | Output: %d | Total: %d",
			state.lastUsage.input,
			state.lastUsage.output,
			state.lastUsage.total
		)
		applyContinueVisual(state.continueSession)

		-- Chat header: position of the active chat among the player's threads.
		local activeIndex, total = 0, #state.chats
		local activeTitle = ""
		for index, summary in state.chats do
			if summary.id == state.activeChatId then
				activeIndex = index
				activeTitle = summary.title
			end
		end
		chatTitle.Text = if total > 0
			then string.format("Chat %d/%d: %s", activeIndex, total, activeTitle)
			else "No chats"

		renderMessages(state.messages)
	end

	-- The controller is the single source of truth; re-render on every change.
	AgentController.onChanged(render)

	-- ── Intent wiring (send commands; never mutate state locally) ────────────
	local busy = false

	local function setBusy(value: boolean)
		busy = value
		sendButton.Text = if value then "..." else "Send"
		sendButton.AutoButtonColor = not value
		promptBox.TextEditable = not value
	end

	local function submitPrompt()
		if busy then
			return
		end
		local text = (promptBox.Text:gsub("^%s*(.-)%s*$", "%1"))
		if #text == 0 then
			return
		end
		promptBox.Text = ""
		setBusy(true)
		task.spawn(function()
			-- The server appends the turn and pushes a snapshot that re-renders
			-- the history + usage; we only need ok/err handling here.
			local ok, result = pcall(request, { action = "ask", prompt = text })
			if not ok or type(result) ~= "table" or not result.ok then
				local reason = if type(result) == "table" then result.reason else "request failed"
				usageLabel.Text = "Error: " .. tostring(reason)
			end
			setBusy(false)
		end)
	end

	sendButton.Activated:Connect(submitPrompt)
	promptBox.FocusLost:Connect(function(enterPressed: boolean)
		if enterPressed then
			submitPrompt()
		end
	end)

	toggleButton.Activated:Connect(function()
		-- Optimistic visual flip for snappy feedback; the server snapshot
		-- reconciles the authoritative value.
		local desired = not AgentController.getState().continueSession
		applyContinueVisual(desired)
		task.spawn(request, { action = "setContinue", enabled = desired })
	end)

	switchButton.Activated:Connect(function()
		task.spawn(request, { action = "cycleChat" })
	end)

	newChatButton.Activated:Connect(function()
		task.spawn(request, { action = "newChat" })
	end)

	launcher.Activated:Connect(function()
		panel.Visible = not panel.Visible
	end)
	closeButton.Activated:Connect(function()
		panel.Visible = false
	end)

	screenGui.Parent = playerGui
	return screenGui
end

return AgentGui
