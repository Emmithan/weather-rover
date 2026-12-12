local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Crafting = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Crafting"))
local Layout = require(script.Parent.Layout)

local FieldKit = {}

local DARK = Color3.fromRGB(15, 20, 28)
local CARD = Color3.fromRGB(30, 38, 50)
local CYAN = Color3.fromRGB(0, 220, 255)
local MUTED = Color3.fromRGB(150, 160, 175)
local AMBER = Color3.fromRGB(255, 190, 60)
local GREEN = Color3.fromRGB(120, 220, 150)
local RED = Color3.fromRGB(255, 100, 90)
local ACTIVE = Color3.fromRGB(0, 150, 190)
local DISABLED = Color3.fromRGB(60, 66, 76)

local LAUNCH_DEBOUNCE = 1.5

local function new(class: string, props, parent: Instance?)
	local instance = Instance.new(class)
	for key, value in props do
		instance[key] = value
	end
	instance.Parent = parent
	return instance
end

local function text(parent: Instance, props)
	props.BackgroundTransparency = 1
	props.Font = props.Font or Enum.Font.GothamMedium
	props.TextXAlignment = props.TextXAlignment or Enum.TextXAlignment.Left
	return new("TextLabel", props, parent)
end

local function button(parent: Instance, props)
	props.BorderSizePixel = 0
	props.Font = props.Font or Enum.Font.GothamBold
	props.TextColor3 = Color3.new(1, 1, 1)
	local b = new("TextButton", props, parent)
	new("UICorner", { CornerRadius = UDim.new(0, 5) }, b)
	return b
end

function FieldKit.start()
	local player = Players.LocalPlayer
	local gui = new("ScreenGui", { Name = "FieldKit", ResetOnSpawn = false }, player:WaitForChild("PlayerGui"))
	gui = Layout.root(gui, 10)

	local launchRemote: RemoteFunction? = nil
	local craftRemote: RemoteFunction? = nil
	task.spawn(function()
		launchRemote = ReplicatedStorage:WaitForChild("LaunchBalloon") :: RemoteFunction
		craftRemote = ReplicatedStorage:WaitForChild("Craft") :: RemoteFunction
	end)

	local function parts(): number
		return player:GetAttribute("SondeParts") or 0
	end
	local function owned(key: string): number
		return player:GetAttribute(Crafting.RECIPES[key].attribute) or 0
	end

	-- The panel: your kits and how to launch them (top left, under Roblox's own buttons)
	local panel = new("Frame", {
		Position = UDim2.fromOffset(16, 76),
		Size = UDim2.fromOffset(250, 134),
		BackgroundColor3 = DARK,
		BackgroundTransparency = 0.15,
		BorderSizePixel = 0,
		Visible = false,
	}, gui)
	Layout.dock(panel, 1, "side")
	new("UICorner", { CornerRadius = UDim.new(0, 8) }, panel)
	new("UIStroke", { Color = CYAN, Transparency = 0.5, Thickness = 1.5 }, panel)

	text(panel, { Position = UDim2.fromOffset(12, 6), Size = UDim2.fromOffset(130, 14), Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = CYAN, Text = "FIELD BALLOONS" })
	local partsLabel = text(panel, {
		Position = UDim2.new(1, -130, 0, 6),
		Size = UDim2.fromOffset(118, 14),
		Font = Enum.Font.GothamBold,
		TextSize = 11,
		TextColor3 = MUTED,
		TextXAlignment = Enum.TextXAlignment.Right,
		Text = "",
	})

	local message = text(panel, { Position = UDim2.fromOffset(12, 112), Size = UDim2.new(1, -24, 0, 14), TextSize = 11, TextColor3 = AMBER, Text = "" })
	local messageId = 0
	local function say(line: string, color: Color3)
		messageId += 1
		local mine = messageId
		message.Text = line
		message.TextColor3 = color
		task.delay(4, function()
			if messageId == mine then
				message.Text = ""
			end
		end)
	end

	local lastLaunch = 0
	local function launch(key: string)
		if os.clock() - lastLaunch < LAUNCH_DEBOUNCE or not launchRemote then
			return
		end
		lastLaunch = os.clock()

		local recipe = Crafting.RECIPES[key]
		if owned(key) <= 0 then
			say("No " .. recipe.name .. "s. Press C to craft one.", AMBER)
			return
		end

		task.spawn(function()
			local ok, success, reply = pcall(function()
				return launchRemote:InvokeServer(key)
			end)
			if not ok then
				say("Couldn't reach the server", RED)
			else
				say(reply or "", if success then CYAN else AMBER)
			end
		end)
	end

	local rows = {}
	for index, key in Crafting.order do
		local y = 26 + (index - 1) * 28
		local label = text(panel, { Position = UDim2.fromOffset(12, y + 2), Size = UDim2.fromOffset(150, 20), Font = Enum.Font.GothamBold, TextSize = 13, TextColor3 = Color3.new(1, 1, 1), Text = "" })
		local launchButton = button(panel, {
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -12, 0, y),
			Size = UDim2.fromOffset(84, 22),
			TextSize = 12,
			Text = "LAUNCH",
		})
		launchButton.Activated:Connect(function()
			launch(key)
		end)
		rows[key] = { label = label, button = launchButton }
	end

	local craftOpen = button(panel, {
		Position = UDim2.fromOffset(12, 84),
		Size = UDim2.new(1, -24, 0, 22),
		BackgroundColor3 = Color3.fromRGB(45, 55, 70),
		TextSize = 12,
		Text = "CRAFT KITS  [C]",
	})

	-- The workshop window
	local window = new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(470, 360),
		BackgroundColor3 = DARK,
		BackgroundTransparency = 0.06,
		BorderSizePixel = 0,
		Visible = false,
	}, gui)
	new("UICorner", { CornerRadius = UDim.new(0, 10) }, window)

	text(window, { Position = UDim2.fromOffset(20, 12), Size = UDim2.new(1, -40, 0, 24), Font = Enum.Font.GothamBold, TextSize = 20, TextColor3 = CYAN, Text = "FIELD WORKSHOP" })
	local resources = text(window, { Position = UDim2.fromOffset(20, 40), Size = UDim2.new(1, -40, 0, 18), Font = Enum.Font.GothamBold, TextSize = 14, TextColor3 = Color3.new(1, 1, 1), Text = "" })
	local workshopMessage = text(window, { Position = UDim2.fromOffset(20, 330), Size = UDim2.new(1, -40, 0, 18), Font = Enum.Font.GothamBold, TextSize = 13, TextColor3 = GREEN, Text = "" })
	text(window, {
		Position = UDim2.fromOffset(20, 262),
		Size = UDim2.new(1, -40, 0, 60),
		TextSize = 12,
		TextColor3 = MUTED,
		TextWrapped = true,
		TextYAlignment = Enum.TextYAlignment.Top,
		Text = "Sonde parts come from every balloon that reports back from a weather station: 2 if it reaches the top, 1 if it's lost on the way. Field balloons earn credits for what they sample, and a flight through a severe storm counts as storm weather, which pays triple. Press G or B to launch, from your rover or on foot.",
	})

	local cards = {}
	for index, key in Crafting.order do
		local recipe = Crafting.RECIPES[key]
		local y = 68 + (index - 1) * 96

		local card = new("Frame", { Position = UDim2.fromOffset(20, y), Size = UDim2.new(1, -40, 0, 88), BackgroundColor3 = CARD, BorderSizePixel = 0 }, window)
		new("UICorner", { CornerRadius = UDim.new(0, 8) }, card)

		text(card, { Position = UDim2.fromOffset(14, 8), Size = UDim2.new(1, -140, 0, 20), Font = Enum.Font.GothamBold, TextSize = 16, TextColor3 = Color3.new(1, 1, 1), Text = string.format("%s  [%s]", recipe.name, recipe.key) })
		text(card, { Position = UDim2.fromOffset(14, 30), Size = UDim2.new(1, -140, 0, 30), TextSize = 12, TextColor3 = Color3.fromRGB(190, 200, 210), TextWrapped = true, TextYAlignment = Enum.TextYAlignment.Top, Text = recipe.description })
		local cost = text(card, { Position = UDim2.fromOffset(14, 64), Size = UDim2.new(1, -140, 0, 16), Font = Enum.Font.GothamBold, TextSize = 12, TextColor3 = MUTED, Text = "" })
		local craftButton = button(card, {
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -14, 0.5, 0),
			Size = UDim2.fromOffset(100, 36),
			TextSize = 14,
			Text = "CRAFT",
		})
		craftButton.Activated:Connect(function()
			if not craftRemote then
				return
			end
			task.spawn(function()
				local ok, success, reply = pcall(function()
					return craftRemote:InvokeServer(key)
				end)
				if ok then
					workshopMessage.Text = reply or ""
					workshopMessage.TextColor3 = if success then GREEN else AMBER
				end
			end)
		end)

		cards[key] = { cost = cost, button = craftButton }
	end

	local everHad = false
	local function refresh()
		local p = parts()
		partsLabel.Text = string.format("SONDE PARTS  %d", p)
		resources.Text = string.format("SONDE PARTS  %d     |     CREDITS  %d", p, player:GetAttribute("Credits") or 0)

		local any = p
		for key, row in rows do
			local n = owned(key)
			any += n
			local recipe = Crafting.RECIPES[key]
			row.label.Text = string.format("%s  x%d  [%s]", recipe.short, n, recipe.key)
			row.button.BackgroundColor3 = if n > 0 then ACTIVE else DISABLED
		end
		if any > 0 then
			everHad = true
		end

		for key, card in cards do
			local recipe = Crafting.RECIPES[key]
			local credits = player:GetAttribute("Credits") or 0
			local have = owned(key)
			local ready = p >= recipe.parts and credits >= recipe.credits and have < Crafting.MAX_CARRIED
			card.cost.Text = string.format(
				"%d parts + %d credits     carrying %d / %d",
				recipe.parts,
				recipe.credits,
				have,
				Crafting.MAX_CARRIED
			)
			card.cost.TextColor3 = if ready then GREEN else MUTED
			card.button.BackgroundColor3 = if ready then ACTIVE else DISABLED
		end

		panel.Visible = everHad or window.Visible
	end

	for _, attribute in { "SondeParts", "FieldKits", "ArmoredKits", "Credits" } do
		player:GetAttributeChangedSignal(attribute):Connect(refresh)
	end
	refresh()

	local function toggleWindow()
		window.Visible = not window.Visible
		workshopMessage.Text = ""
		refresh()
	end
	craftOpen.Activated:Connect(toggleWindow)

	UserInputService.InputBegan:Connect(function(input, processed)
		if processed then
			return
		end
		if input.KeyCode == Enum.KeyCode.C then
			toggleWindow()
		elseif input.KeyCode == Enum.KeyCode.G then
			launch("kit")
		elseif input.KeyCode == Enum.KeyCode.B then
			launch("armored")
		end
	end)
end

return FieldKit