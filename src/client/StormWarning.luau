local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local StormInfo = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("StormInfo"))
local Layout = require(script.Parent.Layout)

local StormWarning = {}

local COMPASS = { "N", "NE", "E", "SE", "S", "SW", "W", "NW" }
local CALM = Color3.fromRGB(120, 220, 150)
local WATCH = Color3.fromRGB(255, 190, 60)
local DANGER = Color3.fromRGB(255, 90, 80)
local RAIN = Color3.fromRGB(110, 190, 255)
local FAR_STORM = 1400 -- a storm this far away isn't a threat, so the panel just says where it is

-- Compass direction from one point to another (north is toward -Z, east is +X)
local function compass(from: Vector3, to: Vector3): string
	local offset = to - from
	local angle = math.atan2(offset.X, -offset.Z)
	if angle < 0 then
		angle = angle + math.pi * 2
	end
	local index = math.floor(angle / (math.pi * 2) * 8 + 0.5) % 8 + 1
	return COMPASS[index]
end

local function makeLabel(parent: Instance, text: string, y: number, size: number, color: Color3): TextLabel
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Position = UDim2.fromOffset(12, y)
	label.Size = UDim2.new(1, -24, 0, size + 4)
	label.Font = Enum.Font.GothamMedium
	label.TextSize = size
	label.TextColor3 = color
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.Text = text
	label.Parent = parent
	return label
end

function StormWarning.start()
	local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")
	local camera = workspace.CurrentCamera

	local gui = Instance.new("ScreenGui")
	gui.Name = "StormWarning"
	gui.ResetOnSpawn = false
	gui.Parent = playerGui
	gui = Layout.root(gui)

	local panel = Instance.new("Frame")
	panel.AnchorPoint = Vector2.new(1, 1)
	panel.Position = UDim2.new(1, -16, 1, -16)
	panel.Size = UDim2.fromOffset(340, 104)
	panel.BackgroundColor3 = Color3.fromRGB(15, 20, 28)
	panel.BackgroundTransparency = 0.2
	panel.BorderSizePixel = 0
	panel.Parent = gui

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 8)
	corner.Parent = panel

	makeLabel(panel, "WEATHER WATCH", 8, 13, Color3.fromRGB(0, 220, 255))
	local statusLabel = makeLabel(panel, "Clear skies", 28, 20, CALM)
	local detailLabel = makeLabel(panel, "No storm activity", 56, 14, Color3.fromRGB(180, 190, 200))

	local barBack = Instance.new("Frame")
	barBack.Position = UDim2.fromOffset(12, 84)
	barBack.Size = UDim2.new(1, -24, 0, 8)
	barBack.BackgroundColor3 = Color3.fromRGB(40, 48, 60)
	barBack.BorderSizePixel = 0
	barBack.Parent = panel

	local barFill = Instance.new("Frame")
	barFill.Size = UDim2.fromScale(0, 1)
	barFill.BackgroundColor3 = CALM
	barFill.BorderSizePixel = 0
	barFill.Parent = barBack

	RunService.RenderStepped:Connect(function()
		local storm = StormInfo.get()
		local position = camera.CFrame.Position
		local exposure = StormInfo.intensityAt(position, storm)
		barFill.Size = UDim2.fromScale(math.clamp(exposure, 0, 1), 1)

		if storm.phase == "calm" then
			statusLabel.Text = "Clear skies"
			statusLabel.TextColor3 = CALM
			detailLabel.Text = "No storm activity"
			barFill.BackgroundColor3 = CALM
			return
		end

		local info = StormInfo.TYPES[storm.kind] or StormInfo.TYPES.supercell
		local zones = StormInfo.zones(position, storm)
		local edge = StormInfo.edgeDistance(position, storm)

		local toStorm = Vector3.new(storm.center.X - position.X, 0, storm.center.Z - position.Z)
		local closing = 0
		if toStorm.Magnitude > 1 then
			closing = storm.direction:Dot(-toStorm.Unit)
		end
		local trend = if closing > 0.2 then "approaching" else "moving away"

		-- How many other storms are out there
		local others = 0
		for _, other in storm.list do
			if other.intensity > 0.02 and other.id ~= storm.id then
				others += 1
			end
		end
		local more = if others > 0 then string.format("  (+%d more)", others) else ""

		local status, color

		if edge > FAR_STORM then
			status, color = "CLEAR SKIES HERE", CALM
		elseif not info.severe then
			-- Showers: wet, but harmless
			if zones.rain > 0.3 then
				status, color = "HEAVY RAIN", RAIN
			elseif edge <= 0 then
				status, color = "RAIN SHOWERS", RAIN
			else
				status, color = "RAIN AHEAD", RAIN
			end
		elseif zones.updraft > 0.1 then
			status, color = "UPDRAFT - VIOLENT WIND", DANGER
		elseif zones.hail > 0.2 then
			status, color = "HAIL CORE", DANGER
		elseif zones.rain > 0.25 then
			status, color = "HEAVY RAIN CORE", DANGER
		elseif zones.gust > 0.25 then
			status, color = "GUST FRONT", DANGER
		elseif exposure > 0.25 then
			status, color = "IN THE STORM", DANGER
		elseif edge <= 0 then
			status, color = "STORM EDGE", DANGER
		elseif storm.phase == "forming" then
			status, color = "STORM FORMING", WATCH
		elseif storm.phase == "fading" then
			status, color = "STORM WEAKENING", WATCH
		else
			status, color = "STORM ACTIVE", WATCH
		end

		statusLabel.Text = status
		statusLabel.TextColor3 = color
		barFill.BackgroundColor3 = color

		if edge > 0 then
			detailLabel.Text = string.format("%s - %d studs %s - %s%s", info.name, math.floor(edge), compass(position, storm.center), trend, more)
		elseif info.severe then
			detailLabel.Text = "Drive out of the storm" .. more
		else
			detailLabel.Text = info.name .. " overhead" .. more
		end

		-- A tornado overrides every other alert
		local tornado = StormInfo.tornado()
		if tornado.strength > 0.1 then
			local distance = Vector2.new(position.X - tornado.position.X, position.Z - tornado.position.Z).Magnitude
			statusLabel.Text = if tornado.phase == "forming" then "FUNNEL FORMING" elseif tornado.phase == "roping" then "TORNADO ROPING OUT" else "TORNADO"
			statusLabel.TextColor3 = DANGER
			barFill.BackgroundColor3 = DANGER
			detailLabel.Text = string.format(
				"%d studs %s - %s",
				math.floor(distance),
				compass(position, tornado.position),
				if distance < 150 then "GET AWAY NOW" else "stay clear"
			)
		end
	end)
end

return StormWarning