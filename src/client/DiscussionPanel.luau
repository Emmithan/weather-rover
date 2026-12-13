local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local ContextActionService = game:GetService("ContextActionService")

local Outlook = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Outlook"))
local Layout = require(script.Parent.Layout)
local OutlookMap = require(script.Parent.OutlookMap)

local DiscussionPanel = {}

local DARK = Color3.fromRGB(15, 20, 28)
local CYAN = Color3.fromRGB(0, 220, 255)
local MUTED = Color3.fromRGB(150, 160, 175)
local WHITE = Color3.new(1, 1, 1)
local ON = Color3.fromRGB(0, 150, 190)
local OFF = Color3.fromRGB(45, 55, 70)

local function new(class: string, props, parent: Instance?)
	local instance = Instance.new(class)
	for key, value in props do
		instance[key] = value
	end
	instance.Parent = parent
	return instance
end

function DiscussionPanel.start()
	local player = Players.LocalPlayer
	local playerGui = player:WaitForChild("PlayerGui")

	-- A button in the left column, so players can find it without knowing the O key
	local buttonGui = new("ScreenGui", { Name = "OutlookButton", ResetOnSpawn = false }, playerGui)
	Layout.root(buttonGui, 3)
	local chip = new("TextButton", {
		Size = UDim2.fromOffset(190, 44),
		BackgroundColor3 = DARK,
		BackgroundTransparency = 0.2,
		BorderSizePixel = 0,
		Font = Enum.Font.GothamBold,
		TextSize = 15,
		TextColor3 = CYAN,
		Text = "OUTLOOK [O]",
	}, buttonGui)
	new("UICorner", { CornerRadius = UDim.new(0, 8) }, chip)
	Layout.dock(chip, 4.8, "side")

	local gui = new("ScreenGui", { Name = "DiscussionPanel", ResetOnSpawn = false }, playerGui)
	local root = Layout.root(gui, 13)

	local window = new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(620, 480),
		BackgroundColor3 = DARK,
		BackgroundTransparency = 0.04,
		BorderSizePixel = 0,
		Visible = false,
	}, root)
	new("UICorner", { CornerRadius = UDim.new(0, 10) }, window)
	new("UIStroke", { Color = CYAN, Transparency = 0.6, Thickness = 1.5 }, window)

	new("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(20, 12),
		Size = UDim2.fromOffset(400, 24),
		Font = Enum.Font.GothamBold,
		TextSize = 19,
		TextColor3 = CYAN,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = "FORECAST DISCUSSION  [K]",
	}, window)
	local closeButton = new("TextButton", {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -14, 0, 10),
		Size = UDim2.fromOffset(30, 30),
		BackgroundColor3 = OFF,
		BorderSizePixel = 0,
		Font = Enum.Font.GothamBold,
		TextSize = 18,
		TextColor3 = WHITE,
		Text = "X",
	}, window)
	new("UICorner", { CornerRadius = UDim.new(0, 6) }, closeButton)

	local toggle = new("TextButton", {
		Position = UDim2.fromOffset(20, 46),
		Size = UDim2.fromOffset(210, 26),
		BorderSizePixel = 0,
		Font = Enum.Font.GothamBold,
		TextSize = 12,
		TextColor3 = WHITE,
	}, window)
	new("UICorner", { CornerRadius = UDim.new(0, 5) }, toggle)

	local issued = new("TextLabel", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -20, 0, 50),
		Size = UDim2.fromOffset(340, 18),
		Font = Enum.Font.GothamMedium,
		TextSize = 12,
		TextColor3 = MUTED,
		TextXAlignment = Enum.TextXAlignment.Right,
		Text = "",
	}, window)

	local list = new("ScrollingFrame", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(20, 84),
		Size = UDim2.new(1, -40, 1, -100),
		BorderSizePixel = 0,
		ScrollBarThickness = 6,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
	}, window)
	new("UIListLayout", { Padding = UDim.new(0, 6), SortOrder = Enum.SortOrder.LayoutOrder }, list)

	local function paragraph(order: number, textValue: string, size: number, color: Color3, bold: boolean)
		new("TextLabel", {
			LayoutOrder = order,
			BackgroundTransparency = 1,
			Size = UDim2.new(1, -12, 0, 0),
			AutomaticSize = Enum.AutomaticSize.Y,
			Font = if bold then Enum.Font.GothamBold else Enum.Font.GothamMedium,
			TextSize = size,
			TextColor3 = color,
			TextWrapped = true,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextYAlignment = Enum.TextYAlignment.Top,
			Text = textValue,
		}, list)
	end

	local function render()
		for _, child in list:GetChildren() do
			if child:IsA("TextLabel") then
				child:Destroy()
			end
		end

		local raw = ReplicatedStorage:GetAttribute("ForecastDiscussion")
		local ok, data = false, nil
		if type(raw) == "string" and raw ~= "" then
			ok, data = pcall(function()
				return HttpService:JSONDecode(raw)
			end)
		end
		if not ok or type(data) ~= "table" then
			issued.Text = ""
			paragraph(1, "The forecast office is preparing the first discussion. This takes about half a minute after the game starts.", 14, MUTED, false)
			return
		end

		issued.Text = data.issued or ""
		local info = Outlook.LEVELS[data.risk.level] or Outlook.LEVELS[0]
		paragraph(1, data.headline, 18, info.color, true)
		paragraph(2, string.format("Tornado %s   |   Hail and wind %s", Outlook.percentText(data.risk.tor), Outlook.percentText(data.risk.hw)), 13, WHITE, true)

		for i, section in data.sections do
			paragraph(i * 2 + 1, section.t, 12, CYAN, true)
			paragraph(i * 2 + 2, section.b, 14, Color3.fromRGB(215, 222, 232), false)
		end
	end

	local function refreshToggle()
		toggle.BackgroundColor3 = if OutlookMap.enabled then ON else OFF
		toggle.Text = if OutlookMap.enabled then "OUTLOOK ON MAP: ON" else "OUTLOOK ON MAP: OFF"
	end
	toggle.Activated:Connect(function()
		OutlookMap.setEnabled(not OutlookMap.enabled)
		refreshToggle()
	end)
	refreshToggle()

	local function toggleWindow()
		window.Visible = not window.Visible
		if window.Visible then
			render()
		end
	end
	chip.Activated:Connect(toggleWindow)
	closeButton.Activated:Connect(toggleWindow)

	ReplicatedStorage:GetAttributeChangedSignal("ForecastDiscussion"):Connect(function()
		if window.Visible then
			render()
		end
	end)

	ContextActionService:BindActionAtPriority("ToggleDiscussion", function(_, state)
		if state == Enum.UserInputState.Begin then
			toggleWindow()
		end
		return Enum.ContextActionResult.Sink
	end, false, Enum.ContextActionPriority.High.Value + 10, Enum.KeyCode.K)
end

return DiscussionPanel