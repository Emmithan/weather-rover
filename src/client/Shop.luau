local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Upgrades = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Upgrades"))
local Layout = require(script.Parent.Layout)

local Shop = {}

local LEVEL_ATTRIBUTE = { hull = "HullLevel", suspension = "SuspensionLevel", barometer = "BarometerLevel", speed = "SpeedLevel", radar = "RadarLevel" }

local CYAN = Color3.fromRGB(0, 220, 255)
local GOOD = Color3.fromRGB(120, 220, 150)
local BAD = Color3.fromRGB(255, 90, 80)
local DARK = Color3.fromRGB(15, 20, 28)

-- Small helper: makes an instance, sets its properties, and parents it
local function new(class: string, props, parent: Instance?)
	local instance = Instance.new(class)
	for key, value in props do
		instance[key] = value
	end
	instance.Parent = parent
	return instance
end

function Shop.start()
	local player = Players.LocalPlayer
	local buy = ReplicatedStorage:WaitForChild("BuyUpgrade")

	local gui = new("ScreenGui", { Name = "Shop", ResetOnSpawn = false }, player:WaitForChild("PlayerGui"))
	gui = Layout.root(gui, 10)

	-- Always-visible button with the credit balance
	local chip = new("TextButton", {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 16, 0.5, 0),
		Size = UDim2.fromOffset(190, 44),
		BackgroundColor3 = DARK,
		BackgroundTransparency = 0.2,
		BorderSizePixel = 0,
		Font = Enum.Font.GothamBold,
		TextSize = 15,
		TextColor3 = CYAN,
		Text = "0 CREDITS  |  UPGRADES [U]",
	}, gui)
	Layout.dock(chip, 3, "side")
	new("UICorner", { CornerRadius = UDim.new(0, 8) }, chip)

	-- The shop window
	local window = new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(470, 545),
		BackgroundColor3 = DARK,
		BackgroundTransparency = 0.08,
		BorderSizePixel = 0,
		Visible = false,
	}, gui)
	new("UICorner", { CornerRadius = UDim.new(0, 10) }, window)

	new("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(20, 14),
		Size = UDim2.new(1, -40, 0, 24),
		Font = Enum.Font.GothamBold,
		TextSize = 20,
		TextColor3 = CYAN,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = "ROVER UPGRADES",
	}, window)

	local balance = new("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(20, 14),
		Size = UDim2.new(1, -40, 0, 24),
		Font = Enum.Font.GothamMedium,
		TextSize = 16,
		TextColor3 = Color3.new(1, 1, 1),
		TextXAlignment = Enum.TextXAlignment.Right,
		Text = "0 credits",
	}, window)

	local rows = new("Frame", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(20, 52),
		Size = UDim2.new(1, -40, 0, 425),
	}, window)
	new("UIListLayout", { Padding = UDim.new(0, 8), SortOrder = Enum.SortOrder.LayoutOrder }, rows)

	local message = new("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.new(0, 20, 1, -58),
		Size = UDim2.new(1, -40, 0, 22),
		Font = Enum.Font.GothamMedium,
		TextSize = 15,
		TextColor3 = GOOD,
		Text = "",
	}, window)

	new("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.new(0, 20, 1, -30),
		Size = UDim2.new(1, -40, 0, 18),
		Font = Enum.Font.Gotham,
		TextSize = 12,
		TextColor3 = Color3.fromRGB(150, 160, 175),
		Text = "Survey data sites to earn credits. Close with 'U'",
	}, window)

	local messageId = 0
	local function say(text: string, color: Color3)
		messageId += 1
		local thisMessage = messageId
		message.Text = text
		message.TextColor3 = color
		task.delay(2.5, function()
			if thisMessage == messageId then
				message.Text = ""
			end
		end)
	end

	local function refresh()
		local credits = player:GetAttribute("Credits") or 0
		chip.Text = string.format("UPGRADES [U]", credits) --original = "%d CREDITS  |  UPGRADES [U]"
		balance.Text = string.format("%d credits", credits)

		for _, child in rows:GetChildren() do
			if child:IsA("Frame") then
				child:Destroy()
			end
		end

		for order, key in Upgrades.order do
			local info = Upgrades.list[key]
			local level = player:GetAttribute(LEVEL_ATTRIBUTE[key]) or 0
			local maxLevel = #info.costs

			local row = new("Frame", {
				LayoutOrder = order,
				Size = UDim2.new(1, 0, 0, 76),
				BackgroundColor3 = Color3.fromRGB(30, 38, 50),
				BorderSizePixel = 0,
			}, rows)
			new("UICorner", { CornerRadius = UDim.new(0, 8) }, row)

			new("TextLabel", {
				BackgroundTransparency = 1,
				Position = UDim2.fromOffset(14, 8),
				Size = UDim2.fromOffset(280, 22),
				Font = Enum.Font.GothamBold,
				TextSize = 17,
				TextColor3 = Color3.new(1, 1, 1),
				TextXAlignment = Enum.TextXAlignment.Left,
				Text = string.format("%s  (level %d / %d)", info.name, level, maxLevel),
			}, row)

			new("TextLabel", {
				BackgroundTransparency = 1,
				Position = UDim2.fromOffset(14, 34),
				Size = UDim2.fromOffset(280, 34),
				Font = Enum.Font.Gotham,
				TextSize = 13,
				TextColor3 = Color3.fromRGB(180, 190, 200),
				TextXAlignment = Enum.TextXAlignment.Left,
				TextYAlignment = Enum.TextYAlignment.Top,
				TextWrapped = true,
				Text = info.description,
			}, row)

			local maxed = level >= maxLevel
			local cost = info.costs[level + 1]
			local affordable = not maxed and credits >= cost

			local button = new("TextButton", {
				AnchorPoint = Vector2.new(1, 0.5),
				Position = UDim2.new(1, -12, 0.5, 0),
				Size = UDim2.fromOffset(104, 38),
				BackgroundColor3 = if maxed then Color3.fromRGB(60, 70, 85) elseif affordable then Color3.fromRGB(0, 150, 190) else Color3.fromRGB(70, 60, 62),
				BorderSizePixel = 0,
				Font = Enum.Font.GothamBold,
				TextSize = 15,
				TextColor3 = Color3.new(1, 1, 1),
				Text = if maxed then "MAXED" else string.format("Buy - %d", cost),
			}, row)
			new("UICorner", { CornerRadius = UDim.new(0, 6) }, button)

			button.Activated:Connect(function()
				if maxed then
					return
				end
				task.spawn(function()
					local ok, result = buy:InvokeServer(key)
					say(result, if ok then GOOD else BAD)
				end)
			end)
		end
	end

	-- Redraw whenever credits or levels change
	for _, attribute in { "Credits", "HullLevel", "SuspensionLevel", "BarometerLevel", "SpeedLevel", "RadarLevel" } do
		player:GetAttributeChangedSignal(attribute):Connect(refresh)
	end
	refresh()

	local function toggle()
		window.Visible = not window.Visible
	end
	chip.Activated:Connect(toggle)
	UserInputService.InputBegan:Connect(function(input, processed)
		if not processed and input.KeyCode == Enum.KeyCode.U then
			toggle()
		end
	end)
end

return Shop