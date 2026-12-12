local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local GlobalWind = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("GlobalWind"))
local Layout = require(script.Parent.Layout)

local SteeringReadout = {}

local CYAN = Color3.fromRGB(0, 220, 255)
local MUTED = Color3.fromRGB(150, 160, 175)

local function new(class: string, props, parent: Instance?)
	local instance = Instance.new(class)
	for key, value in props do
		instance[key] = value
	end
	instance.Parent = parent
	return instance
end

function SteeringReadout.start()
	local gui = new("ScreenGui", { Name = "SteeringReadout", ResetOnSpawn = false }, Players.LocalPlayer:WaitForChild("PlayerGui"))
	local root = Layout.root(gui)

	local chip = new("Frame", {
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -14),
		Size = UDim2.fromOffset(300, 40),
		BackgroundColor3 = Color3.fromRGB(15, 20, 28),
		BackgroundTransparency = 0.2,
		BorderSizePixel = 0,
	}, root)
	new("UICorner", { CornerRadius = UDim.new(0, 8) }, chip)

	-- The arrow points the way the steering wind is carrying storms
	local arrow = new("Frame", { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromOffset(24, 20), Size = UDim2.fromOffset(28, 28), BackgroundTransparency = 1 }, chip)
	new("Frame", { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.55), Size = UDim2.fromOffset(3, 20), BackgroundColor3 = CYAN, BorderSizePixel = 0 }, arrow)
	new("Frame", { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.12), Size = UDim2.fromOffset(9, 9), Rotation = 45, BackgroundColor3 = CYAN, BorderSizePixel = 0 }, arrow)

	new("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(48, 3),
		Size = UDim2.fromOffset(240, 12),
		Font = Enum.Font.GothamBold,
		TextSize = 10,
		TextColor3 = CYAN,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = "STEERING FLOW",
	}, chip)
	local main = new("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(48, 15),
		Size = UDim2.fromOffset(240, 22),
		Font = Enum.Font.GothamBold,
		TextSize = 16,
		TextColor3 = Color3.new(1, 1, 1),
		TextXAlignment = Enum.TextXAlignment.Left,
	}, chip)

	task.spawn(function()
		while true do
			local d = GlobalWind.describe()
			arrow.Rotation = d.bearing
			local turning = if math.abs(d.shift) < 0.5
				then "steady"
				else string.format("%s %.0f/min", if d.shift > 0 then "veering" else "backing", math.abs(d.shift))
			main.Text = string.format("toward %s  %d mph  (%s)", d.name, math.floor(d.mph + 0.5), turning)
			task.wait(0.5)
		end
	end)
end

return SteeringReadout