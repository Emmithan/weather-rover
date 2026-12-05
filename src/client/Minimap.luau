local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local StormInfo = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("StormInfo"))
local MapData = require(script.Parent.MapData)

local Minimap = {}

local MAP_PIXELS = 180 -- size of the map on screen
local NEAR_RADIUS = 150 -- studs from the center to the edge at normal zoom
local FAR_RADIUS = 280 -- the same, when zoomed out with M

local CYAN = Color3.fromRGB(0, 220, 255)
local DARK = Color3.fromRGB(15, 20, 28)
local OUTLINE = Color3.fromRGB(10, 14, 20)
local GRAY = Color3.fromRGB(110, 118, 128)
local STORM = Color3.fromRGB(255, 110, 70)

-- Terrain colors from low ground to high peaks
local STOPS = {
	{ 0.00, Color3.fromRGB(176, 160, 110) },
	{ 0.22, Color3.fromRGB(96, 138, 74) },
	{ 0.60, Color3.fromRGB(70, 104, 62) },
	{ 0.78, Color3.fromRGB(120, 118, 114) },
	{ 1.00, Color3.fromRGB(215, 218, 222) },
}

-- Makes an instance, sets its properties, and parents it
local function new(class: string, props, parent: Instance?)
	local instance = Instance.new(class)
	for key, value in props do
		instance[key] = value
	end
	instance.Parent = parent
	return instance
end

local function terrainColor(t: number): Color3
	for i = 2, #STOPS do
		if t <= STOPS[i][1] then
			local a, b = STOPS[i - 1], STOPS[i]
			return a[2]:Lerp(b[2], (t - a[1]) / (b[1] - a[1]))
		end
	end
	return STOPS[#STOPS][2]
end

function Minimap.start()
	local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")
	local gui = new("ScreenGui", { Name = "Minimap", ResetOnSpawn = false }, playerGui)

	-- Sits above the barometer panel, bottom right
	local frame = new("Frame", {
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -16, 1, -256),
		Size = UDim2.fromOffset(MAP_PIXELS + 8, MAP_PIXELS + 8),
		BackgroundColor3 = DARK,
		BackgroundTransparency = 0.2,
		BorderSizePixel = 0,
	}, gui)
	new("UIStroke", { Color = CYAN, Transparency = 0.5, Thickness = 2 }, frame)

	local clip = new("Frame", {
		Position = UDim2.fromOffset(4, 4),
		Size = UDim2.fromOffset(MAP_PIXELS, MAP_PIXELS),
		BackgroundColor3 = Color3.fromRGB(24, 30, 38),
		BorderSizePixel = 0,
		ClipsDescendants = true,
	}, frame)

	-- The whole map: terrain, beacons and storm. It slides and scales under the clip window.
	local content = new("Frame", {
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.fromOffset(MAP_PIXELS, MAP_PIXELS),
	}, clip)

	local stormCircle = new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundColor3 = STORM,
		BackgroundTransparency = 0.8,
		BorderSizePixel = 0,
		Visible = false,
		ZIndex = 2,
	}, content)
	new("UICorner", { CornerRadius = UDim.new(1, 0) }, stormCircle)
	new("UIStroke", { Color = STORM, Thickness = 2, Transparency = 0.2 }, stormCircle)

	-- Your rover: a needle that rotates around the center of the map
	local needle = new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(28, 28),
		BackgroundTransparency = 1,
		ZIndex = 5,
	}, clip)
	local bar = new("Frame", {
		Position = UDim2.fromOffset(12, 0),
		Size = UDim2.fromOffset(4, 14),
		BackgroundColor3 = CYAN,
		BorderSizePixel = 0,
		ZIndex = 5,
	}, needle)
	new("UIStroke", { Color = OUTLINE, Thickness = 1 }, bar)
	local dot = new("Frame", {
		Position = UDim2.fromOffset(9, 9),
		Size = UDim2.fromOffset(10, 10),
		BackgroundColor3 = Color3.new(1, 1, 1),
		BorderSizePixel = 0,
		ZIndex = 6,
	}, needle)
	new("UICorner", { CornerRadius = UDim.new(1, 0) }, dot)
	new("UIStroke", { Color = OUTLINE, Thickness = 1 }, dot)

	-- Points toward the storm when it's off the map
	local pointer = new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Size = UDim2.fromOffset(18, 18),
		BackgroundColor3 = STORM,
		BorderSizePixel = 0,
		Visible = false,
		ZIndex = 6,
	}, clip)
	new("UICorner", { CornerRadius = UDim.new(1, 0) }, pointer)
	new("UIStroke", { Color = OUTLINE, Thickness = 1 }, pointer)
	new("TextLabel", {
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Font = Enum.Font.GothamBold,
		TextSize = 14,
		TextColor3 = OUTLINE,
		Text = "!",
		ZIndex = 7,
	}, pointer)

	new("TextLabel", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 2),
		Size = UDim2.fromOffset(20, 14),
		Font = Enum.Font.GothamBold,
		TextSize = 13,
		TextColor3 = Color3.fromRGB(255, 120, 110),
		TextStrokeTransparency = 0.3,
		Text = "N",
		ZIndex = 8,
	}, clip)

	new("TextLabel", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 4, 1, -2),
		Size = UDim2.fromOffset(80, 12),
		Font = Enum.Font.GothamMedium,
		TextSize = 10,
		TextColor3 = Color3.new(1, 1, 1),
		TextStrokeTransparency = 0.3,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = "[M] ZOOM",
		ZIndex = 8,
	}, clip)

	local markers = {}
	local builtSites = false
	local zoomedOut = false
	local viewRadius = NEAR_RADIUS
	local appliedRadius = -1

	-- Paints the terrain a few rows at a time so the game doesn't hitch
	local function buildTerrain()
		local n = MapData.detail
		local heights = MapData.heights
		if n < 2 or #heights ~= n * n then
			warn("[Minimap] Map data is missing or the wrong size")
			return
		end

		for row = 1, n do
			for col = 1, n do
				local height = heights[(row - 1) * n + col]
				local northWest = heights[(math.max(row - 1, 1) - 1) * n + math.max(col - 1, 1)]
				-- Slopes facing the north-west light are brighter, the others darker
				local shade = math.clamp(1 + (height - northWest) * 5, 0.75, 1.25)
				local base = terrainColor(height)

				new("Frame", {
					Position = UDim2.fromScale((col - 1) / n, (row - 1) / n),
					Size = UDim2.fromScale(1 / n + 0.006, 1 / n + 0.006),
					BackgroundColor3 = Color3.new(
						math.min(base.R * shade, 1),
						math.min(base.G * shade, 1),
						math.min(base.B * shade, 1)
					),
					BorderSizePixel = 0,
					ZIndex = 1,
				}, content)
			end
			if row % 4 == 0 then
				task.wait()
			end
		end
	end

	task.spawn(function()
		if not MapData.ready then
			MapData.loaded.Event:Wait()
		end
		buildTerrain()
	end)

	local function buildSites()
		builtSites = true
		local size = MapData.size
		for _, site in MapData.sites do
			local diamond = new("Frame", {
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale((site.x + size / 2) / size, (site.z + size / 2) / size),
				Size = UDim2.fromOffset(9, 9),
				Rotation = 45,
				BackgroundColor3 = CYAN,
				BorderSizePixel = 0,
				ZIndex = 3,
			}, content)
			new("UIStroke", { Color = OUTLINE, Thickness = 1 }, diamond)
			markers[site.id] = { frame = diamond, done = false }
		end
	end

	UserInputService.InputBegan:Connect(function(input, processed)
		if not processed and input.KeyCode == Enum.KeyCode.M then
			zoomedOut = not zoomedOut
		end
	end)

	RunService.RenderStepped:Connect(function(dt)
		if not MapData.ready then
			return
		end
		if not builtSites and MapData.sitesReady then
			buildSites()
		end

		local size = MapData.size
		local half = size / 2
		local position = MapData.playerPosition()

		-- Zoom smoothly between the two views
		local targetRadius = if zoomedOut then FAR_RADIUS else NEAR_RADIUS
		viewRadius += (targetRadius - viewRadius) * math.min(dt * 8, 1)
		local px = MAP_PIXELS / (2 * viewRadius) -- screen pixels per stud

		if math.abs(viewRadius - appliedRadius) > 0.01 then
			appliedRadius = viewRadius
			content.Size = UDim2.fromOffset(size * px, size * px)
		end

		-- Slide the map so you stay in the center
		content.Position = UDim2.fromOffset(
			MAP_PIXELS / 2 - (position.X + half) * px,
			MAP_PIXELS / 2 - (position.Z + half) * px
		)

		needle.Rotation = MapData.roverHeading()

		-- Gray out sites you've surveyed
		for id, marker in markers do
			if MapData.collected[id] and not marker.done then
				marker.done = true
				marker.frame.BackgroundColor3 = GRAY
				marker.frame.Size = UDim2.fromOffset(7, 7)
			end
		end

		-- The storm
		local storm = StormInfo.get()
		local active = storm.phase ~= "calm" and storm.intensity > 0.01

		stormCircle.Visible = active
		if active then
			local diameter = storm.radius * 2 / size
			stormCircle.Size = UDim2.fromScale(diameter, diameter)
			stormCircle.Position = UDim2.fromScale((storm.center.X + half) / size, (storm.center.Z + half) / size)
			stormCircle.BackgroundTransparency = 0.88 - 0.28 * storm.intensity
		end

		-- Off the map? Pin a pointer to the edge, aimed at the storm
		local dx = (storm.center.X - position.X) * px
		local dz = (storm.center.Z - position.Z) * px
		local edge = MAP_PIXELS / 2
		local largest = math.max(math.abs(dx), math.abs(dz))
		if active and largest > edge then
			local scale = (edge - 12) / largest
			pointer.Position = UDim2.fromOffset(edge + dx * scale, edge + dz * scale)
			pointer.Visible = true
		else
			pointer.Visible = false
		end
	end)
end

return Minimap