--!strict
-- AgentGui builds the player's AI chat panel: a prompt input, a scrolling chat
-- history, a model dropdown, a "continue session" toggle, chat-thread controls,
-- a usage readout and a token balance. It also shows a passphrase-entry modal
-- to authorized players when the encryption passphrase is not yet provisioned.
--
-- It is presentation only. It RENDERS from AgentController (the read-only mirror
-- of server state) and SENDS user intents through the `request` callback handed
-- in by the bootstrap (which invokes the server RemoteFunction). It never holds
-- authoritative state: the chat history, token balance, usage, the selected
-- model, and whether a passphrase is needed all come from the server.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local AgentsShared = ReplicatedStorage:WaitForChild("AgentsShared")

local Types = require(AgentsShared:WaitForChild("Types"))
local Constants = require(AgentsShared:WaitForChild("Constants"))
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
-- the main ScreenGui.
function AgentGui.mount(request: RequestFn): ScreenGui
	local localPlayer = Players.LocalPlayer :: Player
	local playerGui = localPlayer:WaitForChild("PlayerGui")

	local screenGui = Instance.new("ScreenGui")
	screenGui.Name = "AgentChat"
	screenGui.ResetOnSpawn = false
	screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

	-- A separate inset-ignoring layer hosts floating elements (the model menu
	-- and the passphrase modal) so they can be positioned by true screen pixels.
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

	-- Main panel, hidden until opened.
	local panel = Instance.new("Frame")
	panel.Name = "Panel"
	panel.AnchorPoint = Vector2.new(1, 1)
	panel.Position = UDim2.new(1, -20, 1, -68)
	panel.Size = UDim2.fromOffset(380, 540)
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

	-- ── Model selector (dropdown) ────────────────────────────────────────────
	local modelRow = Instance.new("Frame")
	modelRow.Name = "ModelRow"
	modelRow.LayoutOrder = 2
	modelRow.Size = UDim2.new(1, 0, 0, 28)
	modelRow.BackgroundTransparency = 1
	modelRow.Parent = panel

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
	local modelPad = Instance.new("UIPadding")
	modelPad.PaddingLeft = UDim.new(0, 10)
	modelPad.PaddingRight = UDim.new(0, 10)
	modelPad.Parent = modelDropdown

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

	modelDropdown.Activated:Connect(function()
		if modelMenu.Visible then
			hideModelMenu()
			return
		end
		-- Position the menu directly under the dropdown using true screen pixels
		-- (the overlay ignores the GUI inset, so AbsolutePosition lines up).
		local pos = modelDropdown.AbsolutePosition
		local size = modelDropdown.AbsoluteSize
		modelMenu.Position = UDim2.fromOffset(pos.X, pos.Y + size.Y + 2)
		modelMenu.Size = UDim2.fromOffset(size.X, #Constants.AVAILABLE_MODELS * 28)
		modelMenu.Visible = true
	end)

	-- ── Chat-thread controls ─────────────────────────────────────────────────
	local chatBar = Instance.new("Frame")
	chatBar.Name = "ChatBar"
	chatBar.LayoutOrder = 3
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
	scroller.LayoutOrder = 4
	scroller.Size = UDim2.new(1, 0, 1, -180)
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
	usageLabel.LayoutOrder = 5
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
	inputRow.LayoutOrder = 6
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
	local passphrasePad = Instance.new("UIPadding")
	passphrasePad.PaddingLeft = UDim.new(0, 10)
	passphrasePad.PaddingRight = UDim.new(0, 10)
	passphrasePad.Parent = passphraseBox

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
				-- The server snapshot will clear needsPassphrase and hide the modal.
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
		modelDropdown.Text = (if state.model ~= "" then state.model else "Select model") .. "  ▼"

		-- Passphrase modal: visible only when the server says this player needs it.
		backdrop.Visible = state.needsPassphrase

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
		if not panel.Visible then
			hideModelMenu()
		end
	end)
	closeButton.Activated:Connect(function()
		panel.Visible = false
		hideModelMenu()
	end)

	screenGui.Parent = playerGui
	overlayGui.Parent = playerGui
	return screenGui
end

return AgentGui
