local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local StormInfo = require(Shared:WaitForChild("StormInfo"))
local WorldGen = require(Shared:WaitForChild("WorldGen"))
local Layout = require(script.Parent.Layout)
local MapData = require(script.Parent.MapData)
local Minimap = require(script.Parent.Minimap)
local SoundingViewer = require(script.Parent.SoundingViewer)
local Layout = require(script.Parent.Layout)

local ForecastPanel = {}

local COST = 12
local LEADS = { { 0, "NOW", 4 }, { 1, "+1 HR", 7 }, { 3, "+3 HR", 11 }, { 6, "+6 HR", 14 } } -- hours, name, seconds to run
local TARGETS = { { "here", "MY POSITION" }, { "storm", "NEAREST STORM" }, { "inflow", "STORM INFLOW" }, { "map", "PICK ON MAP" } }
local COMPASS = { "N", "NE", "E", "SE", "S", "SW", "W", "NW" }

local DARK = Color3.fromRGB(15, 20, 28)
local CYAN = Color3.fromRGB(0, 220, 255)
local MUTED = Color3.fromRGB(150, 160, 175)
local AMBER = Color3.fromRGB(255, 190, 60)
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

local function text(parent: Instance, props)
	props.BackgroundTransparency = 1
	props.Font = props.Font or Enum.Font.GothamMedium
	props.TextXAlignment = props.TextXAlignment or Enum.TextXAlignment.Left
	props.TextColor3 = props.TextColor3 or Color3.new(1, 1, 1)
	props.TextSize = props.TextSize or 13
	return new("TextLabel", props, parent)
end

local function button(parent: Instance, props)
	props.BorderSizePixel = 0
	props.Font = Enum.Font.GothamBold
	props.TextSize = props.TextSize or 12
	props.TextColor3 = Color3.new(1, 1, 1)
	local b = new("TextButton", props, parent)
	new("UICorner", { CornerRadius = UDim.new(0, 5) }, b)
	return b
end

local function where(from: Vector3, x: number, z: number): string
	local dx, dz = x - from.X, z - from.Z
	local bearing = math.deg(math.atan2(dx, -dz)) % 360
	return string.format("%d studs %s", math.floor(math.sqrt(dx * dx + dz * dz) + 0.5), COMPASS[math.floor(bearing / 45 + 0.5) % 8 + 1])
end

function ForecastPanel.start()
	local gui = new("ScreenGui", { Name = "ForecastPanel", ResetOnSpawn = false }, Players.LocalPlayer:WaitForChild("PlayerGui"))
	local root = Layout.root(gui, 12)

    	-- A button in the left column so players can find the forecast menu without knowing the F key
	local menuGui = new("ScreenGui", { Name = "ForecastButton", ResetOnSpawn = false }, Players.LocalPlayer:WaitForChild("PlayerGui"))
	local menuRoot = Layout.root(menuGui, 3)
	local chip = new("TextButton", {
		Size = UDim2.fromOffset(190, 44),
		BackgroundColor3 = DARK,
		BackgroundTransparency = 0.2,
		BorderSizePixel = 0,
		Font = Enum.Font.GothamBold,
		TextSize = 15,
		TextColor3 = CYAN,
		Text = "FORECAST [F]",
	}, menuRoot)
	new("UICorner", { CornerRadius = UDim.new(0, 8) }, chip)
	Layout.dock(chip, 5, "side")

	local target, leadIndex, picked, running = "here", 1, nil, false

	local window = new("Frame", {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 332, 0.5, 0),
		Size = UDim2.fromOffset(400, 330),
		BackgroundColor3 = DARK,
		BackgroundTransparency = 0.05,
		BorderSizePixel = 0,
		Visible = false,
	}, root)
	new("UICorner", { CornerRadius = UDim.new(0, 10) }, window)
	new("UIStroke", { Color = CYAN, Transparency = 0.6, Thickness = 1.5 }, window)

	text(window, { Position = UDim2.fromOffset(16, 10), Size = UDim2.fromOffset(300, 24), Font = Enum.Font.GothamBold, TextSize = 18, TextColor3 = CYAN, Text = "FORECAST SOUNDING  [F]" })
	local closeButton = button(window, {
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -12, 0, 8),
		Size = UDim2.fromOffset(28, 28),
		BackgroundColor3 = OFF,
		TextSize = 16,
		Text = "X",
	})

	text(window, { Position = UDim2.fromOffset(16, 44), Size = UDim2.fromOffset(200, 14), Font = Enum.Font.GothamBold, TextSize = 10, TextColor3 = MUTED, Text = "WHERE" })
	local targetButtons = {}
	for i, t in TARGETS do
		targetButtons[t[1]] = button(window, {
			Position = UDim2.fromOffset(16 + (i - 1) * 92, 60),
			Size = UDim2.fromOffset(88, 26),
			TextSize = 10,
			Text = t[2],
		})
	end
	local targetText = text(window, { Position = UDim2.fromOffset(16, 92), Size = UDim2.fromOffset(368, 18), TextSize = 12, TextColor3 = MUTED, Text = "" })

	text(window, { Position = UDim2.fromOffset(16, 122), Size = UDim2.fromOffset(200, 14), Font = Enum.Font.GothamBold, TextSize = 10, TextColor3 = MUTED, Text = "FOR WHEN" })
	local leadButtons = {}
	for i, lead in LEADS do
		leadButtons[i] = button(window, {
			Position = UDim2.fromOffset(16 + (i - 1) * 92, 138),
			Size = UDim2.fromOffset(88, 26),
			Text = lead[2],
		})
	end
	text(window, {
		Position = UDim2.fromOffset(16, 170),
		Size = UDim2.fromOffset(368, 46),
		TextSize = 11,
		TextColor3 = MUTED,
		TextWrapped = true,
		TextYAlignment = Enum.TextYAlignment.Top,
		Text = "NOW reads the air as it is, storms included. Later times can't see storms, only the background air (fronts, drylines, heating), and they get less accurate the further ahead you look.",
	})

	local runButton = button(window, { Position = UDim2.fromOffset(16, 226), Size = UDim2.fromOffset(368, 34), BackgroundColor3 = ON, TextSize = 14, Text = "RUN MODEL  (" .. COST .. " credits)" })
	local barBack = new("Frame", { Position = UDim2.fromOffset(16, 268), Size = UDim2.fromOffset(368, 6), BackgroundColor3 = Color3.fromRGB(40, 48, 60), BorderSizePixel = 0 }, window)
	local barFill = new("Frame", { Size = UDim2.fromScale(0, 1), BackgroundColor3 = CYAN, BorderSizePixel = 0 }, barBack)
	local message = text(window, { Position = UDim2.fromOffset(16, 284), Size = UDim2.fromOffset(368, 36), TextSize = 12, TextColor3 = AMBER, TextWrapped = true, TextYAlignment = Enum.TextYAlignment.Top, Text = "" })

	-- A marker on the minimap for a picked point
	local marker: Frame? = nil
	local function showMarker()
		local content = Minimap.content
		if not content then
			return
		end
		if not marker then
			marker = new("Frame", { AnchorPoint = Vector2.new(0.5, 0.5), Size = UDim2.fromOffset(14, 14), BackgroundTransparency = 1, ZIndex = 9 }, content)
			new("UICorner", { CornerRadius = UDim.new(1, 0) }, marker)
			new("UIStroke", { Color = AMBER, Thickness = 2 }, marker)
		end
		marker.Visible = picked ~= nil
		if picked then
			local half = WorldGen.SIZE / 2
			marker.Position = UDim2.fromScale((picked.X + half) / WorldGen.SIZE, (picked.Y + half) / WorldGen.SIZE)
		end
	end

	-- Works out the point to forecast for (x, z), or nil
	local function resolve(): (number?, number?)
		local here = MapData.playerPosition()
		if target == "here" then
			return here.X, here.Z
		elseif target == "map" then
			if picked then
				return picked.X, picked.Y
			end
			return nil, nil
		end

		local best, bestDistance = nil, math.huge
		for _, s in StormInfo.list() do
			if s.intensity > 0.2 then
				local d = Vector2.new(s.center.X - here.X, s.center.Z - here.Z).Magnitude
				if d < bestDistance then
					best, bestDistance = s, d
				end
			end
		end
		if not best then
			return nil, nil
		end
		if target == "storm" then
			return best.center.X, best.center.Z
		end
		local ahead = best.center + best.direction * best.radius * 1.3
		return ahead.X, ahead.Z
	end

	local function refresh()
		for key, b in targetButtons do
			b.BackgroundColor3 = if key == target then ON else OFF
		end
		for i, b in leadButtons do
			b.BackgroundColor3 = if i == leadIndex then ON else OFF
		end

		local here = MapData.playerPosition()
		local x, z = resolve()
		if x then
			targetText.Text = string.format("X %d   Z %d   (%s from you)", math.floor(x + 0.5), math.floor(z + 0.5), where(here, x, z))
		elseif target == "map" then
			targetText.Text = "Click a spot on the minimap"
		else
			targetText.Text = "No storm on the map right now"
		end
		showMarker()
	end

	local messageId = 0
	local function say(line: string)
		messageId += 1
		local mine = messageId
		message.Text = line
		task.delay(5, function()
			if messageId == mine then
				message.Text = ""
			end
		end)
	end

	for key, b in targetButtons do
		b.Activated:Connect(function()
			target = key
			refresh()
		end)
	end
	for i, b in leadButtons do
		b.Activated:Connect(function()
			leadIndex = i
			refresh()
		end)
	end

	runButton.Activated:Connect(function()
		if running then
			return
		end
		local x, z = resolve()
		if not x then
			say(if target == "map" then "Click a spot on the minimap first" else "No storm to forecast for")
			return
		end

		local lead = LEADS[leadIndex]
		running = true
		runButton.Text = "RUNNING MODEL..."
		barFill.Size = UDim2.fromScale(0, 1)
		TweenService:Create(barFill, TweenInfo.new(lead[3], Enum.EasingStyle.Linear), { Size = UDim2.fromScale(1, 1) }):Play()

		task.spawn(function()
			local remote = ReplicatedStorage:WaitForChild("RequestForecast", 5)
			local ok, success, result = false, false, "Couldn't reach the server"
			if remote then
				ok, success, result = pcall(function()
					return remote:InvokeServer(x, z, lead[1])
				end)
			end

			running = false
			runButton.Text = "RUN MODEL  (" .. COST .. " credits)"
			barFill.Size = UDim2.fromScale(0, 1)

			if not ok or not success then
				say(if type(result) == "string" then result else "The forecast failed")
				return
			end
			SoundingViewer.open({
				t = os.time(),
				site = 0,
				field = false,
				label = string.format("FORECAST  -  %s  -  X %d, Z %d", lead[2], math.floor(x + 0.5), math.floor(z + 0.5)),
				sum = { complete = true },
				prof = result.prof,
			})
		end)
	end)

	local function toggle()
		window.Visible = not window.Visible
		if window.Visible then
			refresh()
		elseif marker then
			marker.Visible = false
		end
	end
	closeButton.Activated:Connect(toggle)
    chip.Activated:Connect(toggle)

	UserInputService.InputBegan:Connect(function(input, processed)
		if input.KeyCode == Enum.KeyCode.F and not processed then
			toggle()
			return
		end

		-- Picking a point: click anywhere on the minimap
		if window.Visible and target == "map" and input.UserInputType == Enum.UserInputType.MouseButton1 then
			local content = Minimap.content
			local clip = content and content.Parent
			if not (content and clip) then
				return
			end
			local p, s = clip.AbsolutePosition, clip.AbsoluteSize
			local m = input.Position
			if m.X >= p.X and m.X <= p.X + s.X and m.Y >= p.Y and m.Y <= p.Y + s.Y then
				local size = WorldGen.SIZE
				picked = Vector2.new(
					math.clamp((m.X - content.AbsolutePosition.X) / content.AbsoluteSize.X * size - size / 2, -2000, 2000),
					math.clamp((m.Y - content.AbsolutePosition.Y) / content.AbsoluteSize.Y * size - size / 2, -2000, 2000)
				)
				refresh()
			end
		end
	end)
end

return ForecastPanel