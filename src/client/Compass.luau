local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local StormInfo = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("StormInfo"))
local MapData = require(script.Parent.MapData)
local Layout = require(script.Parent.Layout)

local Compass = {}

local WIDTH = 460 -- width of the tape on screen
local HEIGHT = 48
local FOV = 180 -- degrees visible at once
local FADE = 35 -- degrees at each edge where marks fade out
local PX_PER_DEG = WIDTH / FOV

local CYAN = Color3.fromRGB(0, 220, 255)
local DARK = Color3.fromRGB(15, 20, 28)
local OUTLINE = Color3.fromRGB(10, 14, 20)
local MUTED = Color3.fromRGB(170, 180, 192)
local STORM = Color3.fromRGB(255, 110, 70)
local NORTH = Color3.fromRGB(255, 120, 110)

local NAMES = { [0] = "N", [45] = "NE", [90] = "E", [135] = "SE", [180] = "S", [225] = "SW", [270] = "W", [315] = "NW" }

-- Makes an instance, sets its properties, and parents it
local function new(class: string, props, parent: Instance?)
	local instance = Instance.new(class)
	for key, value in props do
		instance[key] = value
	end
	instance.Parent = parent
	return instance
end

function Compass.start()
	local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")
	local gui = new("ScreenGui", { Name = "Compass", ResetOnSpawn = false }, playerGui)
	gui = Layout.root(gui)

	local holder = new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 10),
		Size = UDim2.fromOffset(WIDTH, HEIGHT),
		BackgroundTransparency = 1,
	}, gui)

	local strip = new("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = DARK,
		BackgroundTransparency = 0.3,
		BorderSizePixel = 0,
		ClipsDescendants = true,
	}, holder)
	new("UICorner", { CornerRadius = UDim.new(0, 6) }, strip)
	new("UIStroke", { Color = CYAN, Transparency = 0.6, Thickness = 1 }, strip)

	-- Marker at the top center showing where you're looking
	new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0, 0),
		Size = UDim2.fromOffset(9, 9),
		Rotation = 45,
		BackgroundColor3 = CYAN,
		BorderSizePixel = 0,
		ZIndex = 5,
	}, holder)

	-- Ticks and labels every 15 degrees
	local marks = {}
	for bearing = 0, 345, 15 do
		local name = NAMES[bearing]
		local number = if not name and bearing % 30 == 0 then tostring(bearing) else nil

		local tick = new("Frame", {
			AnchorPoint = Vector2.new(0.5, 0),
			Size = UDim2.fromOffset(if name then 2 else 1, if name then 9 else 5),
			BackgroundColor3 = if bearing == 0 then NORTH else MUTED,
			BorderSizePixel = 0,
		}, strip)
		table.insert(marks, { object = tick, bearing = bearing, y = 19, text = false })

		if name or number then
			local cardinal = name ~= nil and #name == 1
			local label = new("TextLabel", {
				AnchorPoint = Vector2.new(0.5, 0),
				Size = UDim2.fromOffset(40, 16),
				BackgroundTransparency = 1,
				Font = if cardinal then Enum.Font.GothamBold elseif name then Enum.Font.GothamMedium else Enum.Font.Gotham,
				TextSize = if cardinal then 16 elseif name then 12 else 11,
				TextColor3 = if bearing == 0 then NORTH elseif cardinal then Color3.new(1, 1, 1) else MUTED,
				Text = name or number,
			}, strip)
			table.insert(marks, { object = label, bearing = bearing, y = 2, text = true })
		end
	end

	-- Marker for the storm
	local stormMarker = new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Size = UDim2.fromOffset(16, 16),
		BackgroundColor3 = STORM,
		BorderSizePixel = 0,
		Visible = false,
		ZIndex = 3,
	}, strip)
	new("UICorner", { CornerRadius = UDim.new(1, 0) }, stormMarker)
	new("UIStroke", { Color = OUTLINE, Thickness = 1 }, stormMarker)
	new("TextLabel", {
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Font = Enum.Font.GothamBold,
		TextSize = 13,
		TextColor3 = OUTLINE,
		Text = "!",
		ZIndex = 4,
	}, stormMarker)

	-- Marker for the nearest unsurveyed site
	local siteMarker = new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Size = UDim2.fromOffset(11, 11),
		Rotation = 45,
		BackgroundColor3 = CYAN,
		BorderSizePixel = 0,
		Visible = false,
		ZIndex = 3,
	}, strip)
	new("UIStroke", { Color = OUTLINE, Thickness = 1 }, siteMarker)

	-- Readout under the tape: storm on the left, heading in the middle, site on the right
	local function readout(alignment: Enum.TextXAlignment, color: Color3): TextLabel
		return new("TextLabel", {
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(0, HEIGHT + 3),
			Size = UDim2.new(1, 0, 0, 16),
			Font = Enum.Font.GothamBold,
			TextSize = 13,
			TextColor3 = color,
			TextStrokeTransparency = 0.5,
			TextXAlignment = alignment,
			Text = "",
		}, holder)
	end
	local stormText = readout(Enum.TextXAlignment.Left, STORM)
	local headingText = readout(Enum.TextXAlignment.Center, Color3.new(1, 1, 1))
	local siteText = readout(Enum.TextXAlignment.Right, CYAN)

	-- Places a marker on the tape. Off-screen targets stick to the edge, dimmed.
	local function place(marker: GuiObject, bearing: number, heading: number)
		local diff = MapData.wrap(bearing - heading)
		local limit = FOV / 2 - 10
		local pinned = math.abs(diff) > limit
		diff = math.clamp(diff, -limit, limit)
		marker.Position = UDim2.fromOffset(WIDTH / 2 + diff * PX_PER_DEG, 36)
		marker.BackgroundTransparency = if pinned then 0.55 else 0
	end

	RunService.RenderStepped:Connect(function()
		local heading = MapData.cameraHeading()
		local position = MapData.playerPosition()

		-- Slide the ticks and labels
		for _, mark in marks do
			local diff = MapData.wrap(mark.bearing - heading)
			local fade = math.clamp((math.abs(diff) - (FOV / 2 - FADE)) / FADE, 0, 1)
			mark.object.Visible = fade < 1
			mark.object.Position = UDim2.fromOffset(WIDTH / 2 + diff * PX_PER_DEG, mark.y)
			if mark.text then
				mark.object.TextTransparency = fade
			else
				mark.object.BackgroundTransparency = 0.15 + 0.85 * fade
			end
		end

		headingText.Text = string.format("%03d°", math.floor(heading + 0.5) % 360)

		-- Storm
		local storm = StormInfo.get()
		local active = storm.phase ~= "calm" and storm.intensity > 0.01 and StormInfo.TYPES[storm.kind].severe
		stormMarker.Visible = active
		if active then
			place(stormMarker, MapData.bearing(position, storm.center), heading)
			local edgeDistance = StormInfo.edgeDistance(position, storm)
			stormText.Text = if edgeDistance <= 0 then "IN STORM" else string.format("STORM %d", math.floor(edgeDistance))
		else
			stormText.Text = ""
		end

		-- Nearest site you haven't surveyed yet
		local nearest, nearestDistance = nil, math.huge
		for _, site in MapData.sites do
			if not MapData.collected[site.id] then
				local distance = MapData.flatDistance(position, Vector3.new(site.x, 0, site.z))
				if distance < nearestDistance then
					nearest, nearestDistance = site, distance
				end
			end
		end

		if nearest then
			siteMarker.Visible = true
			place(siteMarker, MapData.bearing(position, Vector3.new(nearest.x, 0, nearest.z)), heading)
			siteText.Text = string.format("SITE %d", math.floor(nearestDistance))
		else
			siteMarker.Visible = false
			siteText.Text = if MapData.sitesReady and #MapData.sites > 0 then "ALL SITES SURVEYED" else ""
		end
	end)
end

return Compass