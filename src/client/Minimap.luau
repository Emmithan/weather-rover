local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local StormInfo = require(Shared:WaitForChild("StormInfo"))
local WorldGen = require(Shared:WaitForChild("WorldGen"))
local MapData = require(script.Parent.MapData)

local Minimap = {}

local MAP_PIXELS = 180 -- size of the map on screen
local GRID = 40 -- terrain cells per side that are kept up to date around you
local VIEW_CELLS = 36 -- cells across the visible map (the spare ones hide the scrolling at the edge)
local LEVELS = { 8, 22, 56, 114 } -- studs per cell at each zoom level (press M); the last shows the whole map

local RADAR_CELLS = 28 -- radar resolution: cells per side (lower is cheaper)
local RADAR_RATE = 8 -- radar refreshes per second

local CYAN = Color3.fromRGB(0, 220, 255)
local DARK = Color3.fromRGB(15, 20, 28)
local OUTLINE = Color3.fromRGB(10, 14, 20)
local GRAY = Color3.fromRGB(110, 118, 128)
local STORM = Color3.fromRGB(255, 110, 70)
local VOID = Color3.fromRGB(18, 22, 28)

-- Radar colors by reflectivity (dBZ). Each color starts at its number, like a real radar display.
local RAMP = {
	{ 10, Color3.fromRGB(70, 190, 235) },
	{ 20, Color3.fromRGB(40, 225, 60) },
	{ 30, Color3.fromRGB(0, 150, 0) },
	{ 35, Color3.fromRGB(250, 240, 0) },
	{ 42, Color3.fromRGB(240, 170, 0) },
	{ 50, Color3.fromRGB(250, 40, 20) },
	{ 58, Color3.fromRGB(170, 0, 0) },
	{ 65, Color3.fromRGB(240, 0, 240) },
	{ 72, Color3.fromRGB(255, 255, 255) },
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

-- The radar color for a reflectivity, or nil when there's nothing to show
local function radarColor(dbz: number): Color3?
	local color = nil
	for _, step in RAMP do
		if dbz >= step[1] then
			color = step[2]
		else
			break
		end
	end
	return color
end

function Minimap.start()
	local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")
	local size = WorldGen.SIZE
	local half = size / 2
	local halfGrid = GRID / 2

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
		BackgroundColor3 = VOID,
		BorderSizePixel = 0,
		ClipsDescendants = true,
	}, frame)

	-- Zoom state
	local level = 1
	local wantedLevel = 1
	local cell = LEVELS[1]
	local px = MAP_PIXELS / (VIEW_CELLS * cell) -- screen pixels per stud

	-- The whole map, sized for the current zoom. It slides under the clip window.
	local content = new("Frame", {
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.fromOffset(size * px, size * px),
	}, clip)
	Minimap.content = content

	-- Radar: a grid of colored cells that follows the storm
	local cells = {}
	for row = 1, RADAR_CELLS do
		for col = 1, RADAR_CELLS do
			local radarCell = new("Frame", {
				AnchorPoint = Vector2.new(0.5, 0.5),
				BorderSizePixel = 0,
				Visible = false,
				ZIndex = 3,
			}, content)
			table.insert(cells, {
				frame = radarCell,
				u = (col - 0.5) / RADAR_CELLS * 2 - 1, -- -1 to 1 across the radar
				v = (row - 0.5) / RADAR_CELLS * 2 - 1,
			})
		end
	end

	-- Marks the tornado on the radar: a pulsing ring over the debris signature
	local debrisRing = new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Size = UDim2.fromOffset(16, 16),
		BackgroundTransparency = 1,
		Visible = false,
		ZIndex = 4,
	}, content)
	new("UICorner", { CornerRadius = UDim.new(1, 0) }, debrisRing)
	new("UIStroke", { Color = Color3.new(1, 1, 1), Thickness = 2 }, debrisRing)

	-- Other players: a dot for each one, with their name when the map is zoomed in close
	local PLAYER_COLORS = {
		Color3.fromRGB(90, 220, 120),
		Color3.fromRGB(255, 190, 60),
		Color3.fromRGB(190, 120, 255),
		Color3.fromRGB(255, 120, 180),
		Color3.fromRGB(120, 190, 255),
		Color3.fromRGB(255, 140, 80),
	}
	local playerMarkers = {}

	local function markerFor(player: Player)
		local marker = playerMarkers[player]
		if marker then
			return marker
		end

		local dot = new("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Size = UDim2.fromOffset(9, 9),
			BackgroundColor3 = PLAYER_COLORS[player.UserId % #PLAYER_COLORS + 1],
			BorderSizePixel = 0,
			Visible = false,
			ZIndex = 4,
		}, content)
		new("UICorner", { CornerRadius = UDim.new(1, 0) }, dot)
		new("UIStroke", { Color = OUTLINE, Thickness = 1 }, dot)

		local name = new("TextLabel", {
			BackgroundTransparency = 1,
			AnchorPoint = Vector2.new(0.5, 1),
			Position = UDim2.new(0.5, 0, 0, -2),
			Size = UDim2.fromOffset(90, 12),
			Font = Enum.Font.GothamBold,
			TextSize = 10,
			TextColor3 = Color3.new(1, 1, 1),
			TextStrokeTransparency = 0.3,
			Text = player.DisplayName,
			ZIndex = 4,
		}, dot)

		marker = { dot = dot, name = name }
		playerMarkers[player] = marker
		return marker
	end

	Players.PlayerRemoving:Connect(function(player)
		local marker = playerMarkers[player]
		if marker then
			marker.dot:Destroy()
			playerMarkers[player] = nil
		end
	end)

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

	local zoomLabel = new("TextLabel", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 4, 1, -2),
		Size = UDim2.fromOffset(110, 12),
		Font = Enum.Font.GothamMedium,
		TextSize = 10,
		TextColor3 = Color3.new(1, 1, 1),
		TextStrokeTransparency = 0.3,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = "[M] ZOOM",
		ZIndex = 8,
	}, clip)

	-- dBZ legend, shown while a storm is on the radar
	local legend = new("Frame", {
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -4, 1, -4),
		Size = UDim2.fromOffset(34, #RAMP * 7 + 14),
		BackgroundTransparency = 1,
		Visible = false,
		ZIndex = 8,
	}, clip)
	new("TextLabel", {
		BackgroundTransparency = 1,
		Size = UDim2.fromOffset(34, 12),
		Font = Enum.Font.GothamBold,
		TextSize = 10,
		TextColor3 = Color3.new(1, 1, 1),
		TextStrokeTransparency = 0.3,
		Text = "dBZ",
		ZIndex = 8,
	}, legend)
	for index, step in RAMP do
		local y = 14 + (#RAMP - index) * 7
		new("Frame", {
			Position = UDim2.fromOffset(24, y),
			Size = UDim2.fromOffset(10, 7),
			BackgroundColor3 = step[2],
			BorderSizePixel = 0,
			ZIndex = 8,
		}, legend)
		if index == 1 or index == 4 or index == 6 or index == 8 then
			new("TextLabel", {
				BackgroundTransparency = 1,
				Position = UDim2.fromOffset(0, y - 2),
				Size = UDim2.fromOffset(22, 10),
				Font = Enum.Font.Gotham,
				TextSize = 9,
				TextColor3 = Color3.new(1, 1, 1),
				TextStrokeTransparency = 0.3,
				TextXAlignment = Enum.TextXAlignment.Right,
				Text = tostring(step[1]),
				ZIndex = 8,
			}, legend)
		end
	end

	-- Terrain: a ring of GRID x GRID frames that always covers the area around you.
	-- Moving only re-colors the frames on the edge you're heading toward.
	local slots = {}
	local built = false
	local windowI: number? = nil
	local windowJ: number? = nil
	local caches = {}
	for index = 1, #LEVELS do
		caches[index] = {}
	end

	local function colorFor(i: number, j: number): Color3
		local cache = caches[level]
		local key = (i + 3000) * 6000 + (j + 3000)
		local cached = cache[key]
		if cached then
			return cached
		end

		local x, z = (i + 0.5) * cell, (j + 0.5) * cell
		local color
		if math.abs(x) >= half or math.abs(z) >= half then
			color = VOID
		else
			local height, biome = WorldGen.sample(x, z)
			local base = WorldGen.mapColor(height, biome)
			-- Slopes facing the north-west light are brighter, the others darker
			local shade = math.clamp(1 + (height - WorldGen.heightAt(x - cell, z - cell)) / cell * 1.4, 0.72, 1.3)
			color = Color3.new(math.min(base.R * shade, 1), math.min(base.G * shade, 1), math.min(base.B * shade, 1))
		end

		cache[key] = color
		return color
	end

	local function assign(slot, i: number, j: number)
		slot.i, slot.j = i, j
		slot.frame.Position = UDim2.fromScale((i * cell + half) / size, (j * cell + half) / size)
		slot.frame.BackgroundColor3 = colorFor(i, j)
	end

	local function updateWindow(centerI: number, centerJ: number)
		windowI, windowJ = centerI, centerJ
		local minI, minJ = centerI - halfGrid, centerJ - halfGrid
		for _, slot in slots do
			local i = minI + (slot.a - minI) % GRID
			local j = minJ + (slot.b - minJ) % GRID
			if slot.i ~= i or slot.j ~= j then
				assign(slot, i, j)
			end
		end
	end

	local function setLevel(newLevel: number)
		level = newLevel
		cell = LEVELS[level]
		px = MAP_PIXELS / (VIEW_CELLS * cell)
		content.Size = UDim2.fromOffset(size * px, size * px)
		zoomLabel.Text = string.format("[M] %d STUDS WIDE", VIEW_CELLS * cell)

		local scale = cell / size * 1.05 -- a little overlap hides seams between cells
		for _, slot in slots do
			slot.frame.Size = UDim2.fromScale(scale, scale)
			slot.i, slot.j = nil, nil -- forces every cell to be re-placed
		end
		windowI, windowJ = nil, nil
	end

	task.spawn(function()
		for row = 0, GRID - 1 do
			for col = 0, GRID - 1 do
				local cellFrame = new("Frame", { BorderSizePixel = 0, BackgroundColor3 = VOID, ZIndex = 1 }, content)
				table.insert(slots, { frame = cellFrame, a = col, b = row })
			end
			if row % 5 == 4 then
				task.wait()
			end
		end
		setLevel(level)
		built = true
	end)

	-- Beacons
	local markers = {}
	local builtSites = false
	local function buildSites()
		builtSites = true
		for _, site in MapData.sites do
			local diamond = new("Frame", {
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale((site.x + half) / size, (site.z + half) / size),
				Size = UDim2.fromOffset(9, 9),
				Rotation = 45,
				BackgroundColor3 = CYAN,
				BorderSizePixel = 0,
				ZIndex = 4,
			}, content)
			new("UIStroke", { Color = OUTLINE, Thickness = 1 }, diamond)
			markers[site.id] = { frame = diamond, done = false }
		end
	end

	-- Samples the storm's reflectivity across the area the map shows, and colors the radar cells
	local radarShown = false

	local function hideRadar()
		if radarShown then
			radarShown = false
			for _, radarCell in cells do
				radarCell.frame.Visible = false
			end
		end
	end

	local function updateRadar(storm, active: boolean, position: Vector3)
		legend.Visible = active
		if not active then
			hideRadar()
			return
		end

		-- The radar covers what the map is showing, so it gets sharper as you zoom in
		local reach = VIEW_CELLS * cell / 2 * 1.1
		local footprint = storm.radius * math.max(storm.stretch, 1) * 1.2
		local gap = Vector2.new(storm.center.X - position.X, storm.center.Z - position.Z).Magnitude
		if gap > footprint + reach * 1.5 then
			hideRadar()
			return
		end

		radarShown = true
		local cellSize = reach * 2 / RADAR_CELLS / size * 1.08 -- a little overlap hides gaps

		for _, radarCell in cells do
			local x = position.X + radarCell.u * reach
			local z = position.Z + radarCell.v * reach
			local dbz = StormInfo.reflectivity(Vector3.new(x, 0, z), storm)
			local color = radarColor(dbz)

			if color then
				radarCell.frame.Visible = true
				radarCell.frame.Position = UDim2.fromScale((x + half) / size, (z + half) / size)
				radarCell.frame.Size = UDim2.fromScale(cellSize, cellSize)
				radarCell.frame.BackgroundColor3 = color
				radarCell.frame.BackgroundTransparency = if dbz < 20 then 0.45 elseif dbz < 35 then 0.25 else 0.08
			else
				radarCell.frame.Visible = false
			end
		end
	end

	UserInputService.InputBegan:Connect(function(input, processed)
		if not processed and input.KeyCode == Enum.KeyCode.M then
			wantedLevel = wantedLevel % #LEVELS + 1
		end
	end)

	local radarTimer = 0

	RunService.RenderStepped:Connect(function(dt)
		if not builtSites and MapData.sitesReady then
			buildSites()
		end
		if built and wantedLevel ~= level then
			setLevel(wantedLevel)
		end

		local position = MapData.playerPosition()

		-- Slide the map so you stay in the center
		content.Position = UDim2.fromOffset(
			MAP_PIXELS / 2 - (position.X + half) * px,
			MAP_PIXELS / 2 - (position.Z + half) * px
		)

		if built then
			local centerI = math.floor(position.X / cell)
			local centerJ = math.floor(position.Z / cell)
			if centerI ~= windowI or centerJ ~= windowJ then
				updateWindow(centerI, centerJ)
			end
		end

		needle.Rotation = MapData.roverHeading()

		-- Gray out sites you've surveyed
		for id, marker in markers do
			if MapData.collected[id] and not marker.done then
				marker.done = true
				marker.frame.BackgroundColor3 = GRAY
				marker.frame.Size = UDim2.fromOffset(7, 7)
			end
		end

		-- The storm on radar
		local storm = StormInfo.get()
		local active = storm.phase ~= "calm" and storm.intensity > 0.02

		radarTimer += dt
		if radarTimer >= 1 / RADAR_RATE then
			radarTimer = 0
			updateRadar(storm, active, position)
		end

		-- Tornado ring
		local tornado = StormInfo.tornado()
		debrisRing.Visible = tornado.strength > 0.3
		if debrisRing.Visible then
			debrisRing.Position = UDim2.fromScale((tornado.position.X + half) / size, (tornado.position.Z + half) / size)
			local pulse = 18 + math.sin(os.clock() * 6) * 3
			debrisRing.Size = UDim2.fromOffset(pulse, pulse)
		end

		-- Other players
		for _, other in Players:GetPlayers() do
			if other ~= Players.LocalPlayer then
				local marker = markerFor(other)
				local root = other.Character and other.Character:FindFirstChild("HumanoidRootPart")
				marker.dot.Visible = root ~= nil
				if root then
					marker.dot.Position = UDim2.fromScale((root.Position.X + half) / size, (root.Position.Z + half) / size)
					marker.name.Visible = level <= 2
				end
			end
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