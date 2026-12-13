local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")

local Layers = require(script.Parent.MapLayers)
local Layout = require(script.Parent.Layout)

local MapSettings = {}

local DARK = Color3.fromRGB(15, 20, 28)
local CYAN = Color3.fromRGB(0, 220, 255)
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

function MapSettings.start()
	local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")

	local buttonGui = new("ScreenGui", { Name = "MapLayersButton", ResetOnSpawn = false }, playerGui)
	Layout.root(buttonGui, 3)
	local chip = new("TextButton", {
		Size = UDim2.fromOffset(190, 36),
		BackgroundColor3 = DARK,
		BackgroundTransparency = 0.2,
		BorderSizePixel = 0,
		Font = Enum.Font.GothamBold,
		TextSize = 14,
		TextColor3 = CYAN,
		Text = "MAP LAYERS [L]",
	}, buttonGui)
	new("UICorner", { CornerRadius = UDim.new(0, 8) }, chip)
	Layout.dock(chip, 4.9, "side")

	local gui = new("ScreenGui", { Name = "MapSettings", ResetOnSpawn = false }, playerGui)
	local root = Layout.root(gui, 25)
	local window = new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(400, 470),
		BackgroundColor3 = DARK,
		BackgroundTransparency = 0.04,
		BorderSizePixel = 0,
		Visible = false,
	}, root)
	new("UICorner", { CornerRadius = UDim.new(0, 10) }, window)
	new("UIStroke", { Color = CYAN, Transparency = 0.6, Thickness = 1.5 }, window)

	new("TextLabel", {
		BackgroundTransparency = 1, Position = UDim2.fromOffset(18, 12), Size = UDim2.fromOffset(300, 24),
		Font = Enum.Font.GothamBold, TextSize = 18, TextColor3 = CYAN, TextXAlignment = Enum.TextXAlignment.Left,
		Text = "MAP LAYERS",
	}, window)
	local close = new("TextButton", {
		AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -14, 0, 10), Size = UDim2.fromOffset(30, 30),
		BackgroundColor3 = OFF, BorderSizePixel = 0, Font = Enum.Font.GothamBold, TextSize = 18,
		TextColor3 = Color3.new(1, 1, 1), Text = "X",
	}, window)
	new("UICorner", { CornerRadius = UDim.new(0, 6) }, close)

	local function bulk(x: number, label: string, value: boolean)
		local b = new("TextButton", {
			Position = UDim2.fromOffset(x, 46), Size = UDim2.fromOffset(100, 24), BackgroundColor3 = OFF,
			BorderSizePixel = 0, Font = Enum.Font.GothamBold, TextSize = 12, TextColor3 = Color3.new(1, 1, 1), Text = label,
		}, window)
		new("UICorner", { CornerRadius = UDim.new(0, 5) }, b)
		b.Activated:Connect(function()
			for _, def in Layers.LIST do
				Layers.set(def[1], value)
			end
		end)
	end
	bulk(18, "ALL ON", true)
	bulk(124, "ALL OFF", false)
	new("TextLabel", {
		BackgroundTransparency = 1, Position = UDim2.fromOffset(236, 46), Size = UDim2.fromOffset(150, 24),
		Font = Enum.Font.Gotham, TextSize = 11, TextColor3 = Color3.fromRGB(150, 160, 175), TextXAlignment = Enum.TextXAlignment.Right,
		Text = "[N] full-screen map",
	}, window)

	local rows = {}
	for i, def in Layers.LIST do
		local y = 84 + (i - 1) * 31
		new("TextLabel", {
			BackgroundTransparency = 1, Position = UDim2.fromOffset(18, y), Size = UDim2.fromOffset(270, 26),
			Font = Enum.Font.GothamMedium, TextSize = 14, TextColor3 = Color3.new(1, 1, 1), TextXAlignment = Enum.TextXAlignment.Left,
			Text = def[2],
		}, window)
		local b = new("TextButton", {
			Position = UDim2.fromOffset(300, y), Size = UDim2.fromOffset(80, 26), BorderSizePixel = 0,
			Font = Enum.Font.GothamBold, TextSize = 12, TextColor3 = Color3.new(1, 1, 1),
		}, window)
		new("UICorner", { CornerRadius = UDim.new(0, 5) }, b)
		b.Activated:Connect(function()
			Layers.set(def[1], not Layers.get(def[1]))
		end)
		rows[def[1]] = b
	end

	local function refresh()
		for key, b in rows do
			local on = Layers.get(key)
			b.Text = if on then "ON" else "OFF"
			b.BackgroundColor3 = if on then ON else OFF
		end
	end
	Layers.onChange(refresh)
	refresh()

	local function toggle()
		window.Visible = not window.Visible
	end
	chip.Activated:Connect(toggle)
	close.Activated:Connect(toggle)
	UserInputService.InputBegan:Connect(function(input, processed)
		if not processed and input.KeyCode == Enum.KeyCode.L then
			toggle()
		end
	end)
end

return MapSettings