local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local StormInfo = require(Shared:WaitForChild("StormInfo"))
local WorldGen = require(Shared:WaitForChild("WorldGen"))
local Detection = require(Shared:WaitForChild("Detection"))
local Upgrades = require(Shared:WaitForChild("Upgrades"))
local MapData = require(script.Parent.MapData)
local Layout = require(script.Parent.Layout)
local Layers = require(script.Parent.MapLayers)
local Layers = require(script.Parent.MapLayers)

local Minimap = {}

local MAP_PIXELS = 180 -- size of the map on screen
local BIG_PIXELS = 640
local GRID = 40 -- terrain cells per side that are kept up to date around you
local VIEW_CELLS = 36 -- cells across the visible map (the spare ones hide the scrolling at the edge)
local LEVELS = { 8, 22, 56, 114 } -- studs per cell at each zoom level (press M); the last shows the whole map

local RADAR_BASE = 28 -- radar grid with no upgrades: cells per side (the Radar Array adds more)
local SWEEP_BUDGET = 0.0025 -- seconds per frame the radar spends painting
local RADAR_RATE = 8 -- radar refreshes per second
local COUPLET_MIN = 30 -- the couplet readout shows once the inbound-to-outbound jump reaches this many mph
local COUPLET_STRONG = 110 -- ...and turns red at this one

local CYAN = Color3.fromRGB(0, 220, 255)
local DARK = Color3.fromRGB(15, 20, 28)
local OUTLINE = Color3.fromRGB(10, 14, 20)
local GRAY = Color3.fromRGB(110, 118, 128)
local STORM = Color3.fromRGB(255, 110, 70)
local VOID = Color3.fromRGB(18, 22, 28)

-- The three radar views (press V)
local MODES = { "REFLECTIVITY", "VELOCITY", "STORM-REL VEL" }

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

-- Doppler colors by velocity (mph). Negative = moving toward the radar (greens), positive = moving away (reds).
local VELOCITY_STOPS = {
	{ -130, Color3.fromRGB(130, 255, 235) },
	{ -90, Color3.fromRGB(0, 255, 110) },
	{ -50, Color3.fromRGB(0, 205, 60) },
	{ -20, Color3.fromRGB(0, 140, 50) },
	{ -5, Color3.fromRGB(70, 110, 80) },
	{ 0, Color3.fromRGB(120, 120, 120) },
	{ 5, Color3.fromRGB(130, 85, 85) },
	{ 20, Color3.fromRGB(170, 40, 40) },
	{ 50, Color3.fromRGB(235, 45, 30) },
	{ 90, Color3.fromRGB(255, 130, 130) },
	{ 130, Color3.fromRGB(255, 225, 245) },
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

-- The Doppler color for a velocity, blended smoothly between the stops
local function velocityColor(velocity: number): Color3
	local first = VELOCITY_STOPS[1]
	local last = VELOCITY_STOPS[#VELOCITY_STOPS]
	if velocity <= first[1] then
		return first[2]
	elseif velocity >= last[1] then
		return last[2]
	end

	for i = 2, #VELOCITY_STOPS do
		local b = VELOCITY_STOPS[i]
		if velocity <= b[1] then
			local a = VELOCITY_STOPS[i - 1]
			return a[2]:Lerp(b[2], (velocity - a[1]) / (b[1] - a[1]))
		end
	end
	return last[2]
end

function Minimap.start()
	local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")
	local size = WorldGen.SIZE
	local half = size / 2
	local halfGrid = GRID / 2
	local mapPixels = MAP_PIXELS

	local gui = new("ScreenGui", { Name = "Minimap", ResetOnSpawn = false }, playerGui)
	gui = Layout.root(gui)

	-- Sits above the barometer panel, bottom right
	local frame = new("Frame", {
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -16, 1, -256),
		Size = UDim2.fromOffset(mapPixels + 8, mapPixels + 8),
		BackgroundColor3 = DARK,
		BackgroundTransparency = 0.2,
		BorderSizePixel = 0,
	}, gui)
	new("UIStroke", { Color = CYAN, Transparency = 0.5, Thickness = 2 }, frame)

	local clip = new("Frame", {
		Position = UDim2.fromOffset(4, 4),
		Size = UDim2.fromOffset(mapPixels, mapPixels),
		BackgroundColor3 = VOID,
		BorderSizePixel = 0,
		ClipsDescendants = true,
	}, frame)

	-- Zoom state
	local level = 1
	local wantedLevel = 1
	local cell = LEVELS[1]
	local px = mapPixels / (VIEW_CELLS * cell) -- screen pixels per stud

	-- Radar view state
	local mode = 1
	local radarTimer = 0

	-- The whole map, sized for the current zoom. It slides under the clip window.
	local content = new("Frame", {
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.fromOffset(size * px, size * px),
	}, clip)
	Minimap.content = content

	-- Radar: a grid of colored cells that follows the storm. The Radar Array upgrade makes the grid finer.
	local cells = {}
	local radarCells = RADAR_BASE

	local function buildRadarCells(count: number)
		for _, old in cells do
			old.frame:Destroy()
		end
		table.clear(cells)
		radarCells = count

		for row = 1, count do
			for col = 1, count do
				local radarCell = new("Frame", {
					AnchorPoint = Vector2.new(0.5, 0.5),
					BorderSizePixel = 0,
					Visible = false,
					ZIndex = 3,
				}, content)
				table.insert(cells, {
					frame = radarCell,
					row = row,
					col = col,
					u = (col - 0.5) / count * 2 - 1, -- -1 to 1 across the radar
					v = (row - 0.5) / count * 2 - 1,
					vr = nil, -- the velocity toward or away from you, in velocity views
				})
			end
		end
	end
	buildRadarCells(radarCells)

	-- Marks the tornado on the radar: a pulsing ring over the debris signature (reflectivity view)
	local debrisRing = new("Frame", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Size = UDim2.fromOffset(16, 16),
		BackgroundTransparency = 1,
		Visible = false,
		ZIndex = 4,
	}, content)
	new("UICorner", { CornerRadius = UDim.new(1, 0) }, debrisRing)
	new("UIStroke", { Color = Color3.new(1, 1, 1), Thickness = 2 }, debrisRing)

	-- Detection markers: a circle around a mesocyclone, and a triangle on a tornadic vortex signature
	local MESO_COLORS = { Color3.fromRGB(255, 220, 60), Color3.fromRGB(255, 150, 40), Color3.fromRGB(255, 60, 60) }
	local TVS_COLOR = Color3.fromRGB(255, 60, 255)
	local detectMarkers = {} -- storm id -> its markers

	-- A triangle, made from half of a turned square (a frame can't be a triangle by itself)
	local function makeTriangle(parent: Instance, width: number, lift: number, color: Color3, zindex: number)
		local box = new("Frame", {
			AnchorPoint = Vector2.new(0.5, 1),
			Position = UDim2.new(0.5, 0, 1, -lift),
			Size = UDim2.fromOffset(width, width / 2),
			BackgroundTransparency = 1,
			ClipsDescendants = true,
			ZIndex = zindex,
		}, parent)
		new("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 1),
			Size = UDim2.fromOffset(width / math.sqrt(2), width / math.sqrt(2)),
			Rotation = 45,
			BackgroundColor3 = color,
			BorderSizePixel = 0,
			ZIndex = zindex,
		}, box)
	end

	local function makeDetectMarkers()
		local circle = new("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Size = UDim2.fromOffset(24, 24),
			BackgroundTransparency = 1,
			Visible = false,
			ZIndex = 6,
		}, content)
		new("UICorner", { CornerRadius = UDim.new(1, 0) }, circle)
		local stroke = new("UIStroke", { Color = MESO_COLORS[1], Thickness = 2 }, circle)

		local holder = new("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5),
			Size = UDim2.fromOffset(22, 11),
			BackgroundTransparency = 1,
			Visible = false,
			ZIndex = 7,
		}, content)
		makeTriangle(holder, 22, 0, OUTLINE, 7)
		makeTriangle(holder, 14, 2, TVS_COLOR, 8)

		return { mesoFrame = circle, mesoStroke = stroke, mesoPos = nil, tvsFrame = holder, tvsPos = nil }
	end

	-- What the strongest detections say (bottom left, above the couplet readout)
	local detectLabel = new("TextLabel", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 4, 1, -28),
		Size = UDim2.fromOffset(172, 12),
		Font = Enum.Font.GothamBold,
		TextSize = 10,
		TextColor3 = Color3.new(1, 1, 1),
		TextStrokeTransparency = 0.3,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = "",
		ZIndex = 8,
	}, clip)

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

	-- Your rover: a needle that rotates around the center of the map (it's also where the Doppler radar sits)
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

	-- Which radar view is showing
	local modeLabel = new("TextLabel", {
		BackgroundTransparency = 1,
		Position = UDim2.fromOffset(4, 2),
		Size = UDim2.fromOffset(120, 12),
		Font = Enum.Font.GothamBold,
		TextSize = 10,
		TextColor3 = CYAN,
		TextStrokeTransparency = 0.3,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = MODES[1] .. " [V]",
		ZIndex = 8,
	}, clip)

	-- The strongest inbound-to-outbound jump on the radar (a sign of rotation)
	local shearLabel = new("TextLabel", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 4, 1, -15),
		Size = UDim2.fromOffset(120, 12),
		Font = Enum.Font.GothamBold,
		TextSize = 10,
		TextColor3 = Color3.fromRGB(255, 190, 60),
		TextStrokeTransparency = 0.3,
		TextXAlignment = Enum.TextXAlignment.Left,
		Text = "",
		ZIndex = 8,
	}, clip)

	-- dBZ legend, shown with the reflectivity view while a storm is on the radar
	local refLegend = new("Frame", {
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
	}, refLegend)
	for index, step in RAMP do
		local y = 14 + (#RAMP - index) * 7
		new("Frame", {
			Position = UDim2.fromOffset(24, y),
			Size = UDim2.fromOffset(10, 7),
			BackgroundColor3 = step[2],
			BorderSizePixel = 0,
			ZIndex = 8,
		}, refLegend)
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
			}, refLegend)
		end
	end

	-- Velocity legend, shown with the Doppler views: red moves away from you, green moves toward you
	local VEL_SWATCHES = 11
	local velLegend = new("Frame", {
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -4, 1, -4),
		Size = UDim2.fromOffset(40, VEL_SWATCHES * 7 + 14),
		BackgroundTransparency = 1,
		Visible = false,
		ZIndex = 8,
	}, clip)
	new("TextLabel", {
		BackgroundTransparency = 1,
		Size = UDim2.fromOffset(40, 12),
		Font = Enum.Font.GothamBold,
		TextSize = 10,
		TextColor3 = Color3.new(1, 1, 1),
		TextStrokeTransparency = 0.3,
		Text = "mph",
		ZIndex = 8,
	}, velLegend)
	for k = 1, VEL_SWATCHES do
		local value = 120 - (k - 1) * 24 -- 120 at the top (moving away) down to -120 (moving toward you)
		local y = 14 + (k - 1) * 7
		new("Frame", {
			Position = UDim2.fromOffset(30, y),
			Size = UDim2.fromOffset(10, 7),
			BackgroundColor3 = velocityColor(value),
			BorderSizePixel = 0,
			ZIndex = 8,
		}, velLegend)

		local text = if k == 1 then "OUT" elseif k == (VEL_SWATCHES + 1) / 2 then "0" elseif k == VEL_SWATCHES then "IN" else nil
		if text then
			new("TextLabel", {
				BackgroundTransparency = 1,
				Position = UDim2.fromOffset(0, y - 2),
				Size = UDim2.fromOffset(28, 10),
				Font = Enum.Font.Gotham,
				TextSize = 9,
				TextColor3 = Color3.new(1, 1, 1),
				TextStrokeTransparency = 0.3,
				TextXAlignment = Enum.TextXAlignment.Right,
				Text = text,
				ZIndex = 8,
			}, velLegend)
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
		px = mapPixels / (VIEW_CELLS * cell)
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

	-- The radar paints the area the map shows a few cells per frame (a "sweep"),
	-- so even the finest grid never causes a hitch.
	local radarShown = false
	local sweep = nil

	local function hideRadar()
		sweep = nil
		if radarShown then
			radarShown = false
			for _, radarCell in cells do
				radarCell.frame.Visible = false
				radarCell.vr = nil
			end
		end
		shearLabel.Text = ""
	end

	local function beginSweep(storm, active: boolean, position: Vector3)
		local velocityMode = mode ~= 1
		refLegend.Visible = active and not velocityMode
		velLegend.Visible = active and velocityMode

		if not active then
			hideRadar()
			return
		end

		radarShown = true
		local reach = VIEW_CELLS * cell / 2 * 1.1
		sweep = {
			storm = storm,
			x = position.X,
			z = position.Z,
			reach = reach,
			cellSize = reach * 2 / radarCells / size * 1.08, -- a little overlap hides gaps
			velocity = velocityMode,
			srm = mode == 3,
			index = 0,
		}
	end

	-- Rotation shows up as inbound and outbound winds side by side: find the strongest such pair
	local function readCouplet()
		local best = 0
		for index, radarCell in cells do
			local a = radarCell.vr
			if a then
				if radarCell.col < radarCells then
					local b = cells[index + 1].vr
					if b and a * b < 0 then
						best = math.max(best, math.abs(a - b))
					end
				end
				if radarCell.row < radarCells then
					local b = cells[index + radarCells].vr
					if b and a * b < 0 then
						best = math.max(best, math.abs(a - b))
					end
				end
			end
		end

		if best >= COUPLET_MIN then
			shearLabel.Text = string.format("COUPLET %d mph", math.floor(best + 0.5))
			shearLabel.TextColor3 = if best >= COUPLET_STRONG then Color3.fromRGB(255, 90, 80) else Color3.fromRGB(255, 190, 60)
		else
			shearLabel.Text = ""
		end
	end

	local function stepSweep(budget: number)
		local s = sweep
		if not s then
			return
		end

		local total = radarCells * radarCells
		local deadline = os.clock() + budget

		while s.index < total and os.clock() < deadline do
			s.index += 1
			local radarCell = cells[s.index]
			local x = s.x + radarCell.u * s.reach
			local z = s.z + radarCell.v * s.reach
			local point = Vector3.new(x, 0, z)
			local color, transparency = nil, 0.1
			radarCell.vr = nil

			if s.velocity then
				-- Doppler only sees the part of the wind moving toward or away from the radar (your rover)
				if StormInfo.intensityAt(point, s.storm) > 0.04 then
					local away = Vector3.new(x - s.x, 0, z - s.z)
					if away.Magnitude > 4 then
						local vr = StormInfo.windAt(point, s.storm, s.srm):Dot(away.Unit)
						radarCell.vr = vr
						color = velocityColor(vr)
					end
				end
			else
				local dbz = StormInfo.reflectivity(point, s.storm)
				color = radarColor(dbz)
				transparency = if dbz < 20 then 0.45 elseif dbz < 35 then 0.25 else 0.08
			end

			if color then
				radarCell.frame.Visible = true
				radarCell.frame.Position = UDim2.fromScale((x + half) / size, (z + half) / size)
				radarCell.frame.Size = UDim2.fromScale(s.cellSize, s.cellSize)
				radarCell.frame.BackgroundColor3 = color
				radarCell.frame.BackgroundTransparency = transparency
			else
				radarCell.frame.Visible = false
			end
		end

		if s.index >= total then
			sweep = nil
			if s.velocity then
				readCouplet()
			else
				shearLabel.Text = ""
			end
		end
	end

	local expanded, savedLevel = false, 1
	local function setExpanded(on: boolean)
		if on == expanded then
			return
		end
		expanded = on
		mapPixels = if on then BIG_PIXELS else MAP_PIXELS

		local screen = gui.Parent
		if screen and screen:IsA("ScreenGui") then
			screen.DisplayOrder = if on then 20 else 0
		end
		frame.AnchorPoint = if on then Vector2.new(0.5, 0.5) else Vector2.new(1, 1)
		frame.Position = if on then UDim2.fromScale(0.5, 0.5) else UDim2.new(1, -16, 1, -256)
		frame.Size = UDim2.fromOffset(mapPixels + 8, mapPixels + 8)
		clip.Size = UDim2.fromOffset(mapPixels, mapPixels)
		px = mapPixels / (VIEW_CELLS * cell)
		content.Size = UDim2.fromOffset(size * px, size * px)

		if on then
			savedLevel = wantedLevel
			wantedLevel = #LEVELS
		else
			wantedLevel = savedLevel
		end
	end

	UserInputService.InputBegan:Connect(function(input, processed)
		if processed then
			return
		end

		if input.KeyCode == Enum.KeyCode.M then
			wantedLevel = wantedLevel % #LEVELS + 1
		elseif input.KeyCode == Enum.KeyCode.V then
			mode = mode % #MODES + 1
			modeLabel.Text = MODES[mode] .. " [V]"
			radarTimer = 1 -- redraw the radar right away
			hideRadar()
		elseif input.KeyCode == Enum.KeyCode.N then
			setExpanded(not expanded)
		end
	end)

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
			mapPixels / 2 - (position.X + half) * px,
			mapPixels / 2 - (position.Z + half) * px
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
			marker.frame.Visible = Layers.get("sites")
			if MapData.collected[id] and not marker.done then
				marker.done = true
				marker.frame.BackgroundColor3 = GRAY
				marker.frame.Size = UDim2.fromOffset(7, 7)
			end
		end

		-- The storm on radar
		local storm = StormInfo.get()
		local active = storm.phase ~= "calm" and storm.intensity > 0.02

		-- A radar upgrade changes how fine the grid is
		local radarLevel = Players.LocalPlayer:GetAttribute("RadarLevel") or 0
		local wantedCells = Upgrades.radarCells(radarLevel)
		if wantedCells ~= radarCells then
			hideRadar()
			buildRadarCells(wantedCells)
			radarTimer = 1
		end

		local radarOn = Layers.get("radar")
		if not radarOn and (radarShown or refLegend.Visible or velLegend.Visible) then
			hideRadar()
			refLegend.Visible, velLegend.Visible = false, false
		end

		radarTimer += dt
		if radarOn and not sweep and radarTimer >= 1 / RADAR_RATE then
			radarTimer = 0
			beginSweep(storm, active, position)
		end
		stepSweep(SWEEP_BUDGET)

		-- Tornado ring (it's part of the reflectivity picture)
		local tornado = StormInfo.tornado()
		debrisRing.Visible = radarOn and mode == 1 and tornado.strength > 0.3
		if debrisRing.Visible then
			debrisRing.Position = UDim2.fromScale((tornado.position.X + half) / size, (tornado.position.Z + half) / size)
			local pulse = 18 + math.sin(os.clock() * 6) * 3
			debrisRing.Size = UDim2.fromOffset(pulse, pulse)
		end

		-- Mesocyclone circles and tornadic vortex signature triangles
		local detectOn = Layers.get("detect")
		if detectOn then Detection.update(dt) end

		local radarRange = Upgrades.radarRange(Players.LocalPlayer:GetAttribute("RadarLevel") or 0)
		local outOfRange = false
		local bestMeso, bestTvs = nil, nil
		for id, record in Detection.byStorm do
			local set = detectMarkers[id]
			if not set then
				set = makeDetectMarkers()
				detectMarkers[id] = set
			end

			local meso = if detectOn then record.meso else nil
			if meso and Vector2.new(meso.x - position.X, meso.z - position.Z).Magnitude > radarRange then
				meso, outOfRange = nil, true
			end
			set.mesoFrame.Visible = meso ~= nil
			if meso then
				local target = Vector2.new(meso.x, meso.z)
				set.mesoPos = if set.mesoPos then set.mesoPos:Lerp(target, math.min(dt * 4, 1)) else target
				set.mesoFrame.Position = UDim2.fromScale((set.mesoPos.X + half) / size, (set.mesoPos.Y + half) / size)
				local d = math.clamp(meso.diameter * px, 18, 46)
				set.mesoFrame.Size = UDim2.fromOffset(d, d)
				set.mesoStroke.Color = MESO_COLORS[meso.rank]
				if not bestMeso or meso.vrot > bestMeso.vrot then
					bestMeso = meso
				end
			else
				set.mesoPos = nil
			end

			local tvs = if detectOn then record.tvs else nil
			if tvs and Vector2.new(tvs.x - position.X, tvs.z - position.Z).Magnitude > radarRange then
				tvs, outOfRange = nil, true
			end
			set.tvsFrame.Visible = tvs ~= nil
			if tvs then
				local target = Vector2.new(tvs.x, tvs.z)
				set.tvsPos = if set.tvsPos then set.tvsPos:Lerp(target, math.min(dt * 4, 1)) else target
				set.tvsFrame.Position = UDim2.fromScale((set.tvsPos.X + half) / size, (set.tvsPos.Y + half) / size)
				if not bestTvs or tvs.vrot > bestTvs.vrot then
					bestTvs = tvs
				end
			else
				set.tvsPos = nil
			end
		end

		-- Markers for storms that are gone
		for id, set in detectMarkers do
			if not Detection.byStorm[id] then
				set.mesoFrame:Destroy()
				set.tvsFrame:Destroy()
				detectMarkers[id] = nil
			end
		end

		local parts = {}
		if bestTvs then
			table.insert(parts, string.format("TVS %d", math.floor(bestTvs.vrot + 0.5)))
		end
		if bestMeso then
			table.insert(parts, string.format("MESO %d %s", math.floor(bestMeso.vrot + 0.5), Detection.RANK_SHORT[bestMeso.rank]))
		end
		detectLabel.Text = if #parts == 0 and outOfRange then "ROTATION OUT OF RANGE" else table.concat(parts, "  ")
		detectLabel.TextColor3 = if bestTvs then TVS_COLOR elseif bestMeso then MESO_COLORS[bestMeso.rank] else Color3.new(1, 1, 1)

		-- Other players
		for _, other in Players:GetPlayers() do
			if other ~= Players.LocalPlayer then
				local marker = markerFor(other)
				local root = other.Character and other.Character:FindFirstChild("HumanoidRootPart")
				marker.dot.Visible = root ~= nil and Layers.get("players")
				if root then
					marker.dot.Position = UDim2.fromScale((root.Position.X + half) / size, (root.Position.Z + half) / size)
					marker.name.Visible = level <= 2
				end
			end
		end

		-- Off the map? Pin a pointer to the edge, aimed at the storm
		local dx = (storm.center.X - position.X) * px
		local dz = (storm.center.Z - position.Z) * px
		local edge = mapPixels / 2
		local largest = math.max(math.abs(dx), math.abs(dz))
		if active and largest > edge and Layers.get("pointer") then
			local scale = (edge - 12) / largest
			pointer.Position = UDim2.fromOffset(edge + dx * scale, edge + dz * scale)
			pointer.Visible = true
		else
			pointer.Visible = false
		end
	end)
end

return Minimap