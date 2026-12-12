local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Layout = require(script.Parent.Layout)

local HUD = {}

local CONDITION_TEXT = {
	settled = "settled weather",
	unsettled = "unsettled weather",
	storm = "STORM CONDITIONS",
}

local CONDITION_COLOR = {
	settled = Color3.fromRGB(0, 220, 255),
	unsettled = Color3.fromRGB(255, 190, 60),
	storm = Color3.fromRGB(255, 90, 80),
}

local function makeLabel(parent: Instance, text: string, position: UDim2, size: number, color: Color3): TextLabel
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Position = position
	label.Size = UDim2.new(1, -24, 0, size + 4)
	label.Font = Enum.Font.GothamMedium
	label.TextSize = size
	label.TextColor3 = color
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.Text = text
	label.Parent = parent
	return label
end

function HUD.start()
	local player = Players.LocalPlayer
	local playerGui = player:WaitForChild("PlayerGui")
	local readingEvent = ReplicatedStorage:WaitForChild("ReadingCollected")
	local sitesFolder = workspace:WaitForChild("Sites")
	local total = sitesFolder:GetAttribute("Total") or 0

	local gui = Instance.new("ScreenGui")
	gui.Name = "RoverHUD"
	gui.ResetOnSpawn = false
	gui.Parent = playerGui
	gui = Layout.root(gui)

	-- Info panel, bottom left
	local panel = Instance.new("Frame")
	panel.AnchorPoint = Vector2.new(0, 1)
	panel.Position = UDim2.new(0, 16, 1, -16)
	panel.Size = UDim2.fromOffset(300, 84)
	panel.BackgroundColor3 = Color3.fromRGB(15, 20, 28)
	panel.BackgroundTransparency = 0.2
	panel.BorderSizePixel = 0
	panel.Parent = gui
	Layout.dock(panel, 7, "side")

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 8)
	corner.Parent = panel

	makeLabel(panel, "FIELD SURVEY", UDim2.fromOffset(12, 8), 13, Color3.fromRGB(0, 220, 255))
	local countLabel = makeLabel(panel, "Sites surveyed: 0 / " .. total, UDim2.fromOffset(12, 30), 18, Color3.new(1, 1, 1))
	local readingLabel = makeLabel(panel, "No readings yet", UDim2.fromOffset(12, 56), 14, Color3.fromRGB(180, 190, 200))

	-- Pop-up message, top center
	local toast = Instance.new("TextLabel")
	toast.AnchorPoint = Vector2.new(0.5, 0)
	toast.Position = UDim2.new(0.5, 0, 0, 78)
	toast.Size = UDim2.fromOffset(700, 40)
	toast.BackgroundTransparency = 1
	toast.Font = Enum.Font.GothamBold
	toast.TextSize = 24
	toast.TextColor3 = Color3.fromRGB(0, 220, 255)
	toast.TextTransparency = 1
	toast.TextStrokeTransparency = 1
	toast.Parent = gui
	Layout.dock(toast, 3, "top")

	local toastId = 0

	readingEvent.OnClientEvent:Connect(function(reading)
		if reading.collected then
			countLabel.Text = string.format("Sites surveyed: %d / %d", reading.collected, reading.total)
		end
		readingLabel.Text = string.format(
			"%.1f °C  |  %.1f hPa  |  %.1f m/s",
			reading.temperature,
			reading.pressure,
			reading.wind
		)

		-- Show the pop-up, then fade it out
		toastId += 1
		local thisToast = toastId
		toast.Text = string.format("Reading logged - %s  (+%d credits)", CONDITION_TEXT[reading.conditions], reading.points or 0)
		toast.TextColor3 = CONDITION_COLOR[reading.conditions]
		toast.TextTransparency = 0
		toast.TextStrokeTransparency = 0.5
		task.delay(3, function()
			if thisToast == toastId then
				TweenService:Create(toast, TweenInfo.new(0.8), { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
			end
		end)

		-- Turn the beacon gray, but only on your screen
		local beacon = sitesFolder:FindFirstChild("Site_" .. reading.siteId)
		if beacon then
			beacon.Color = Color3.fromRGB(110, 110, 110)
			beacon.Transparency = 0.75
			local glow = beacon:FindFirstChildOfClass("PointLight")
			if glow then
				glow.Enabled = false
			end
		end
	end)
end

return HUD