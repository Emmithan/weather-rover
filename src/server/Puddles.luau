local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local StormInfo = require(ReplicatedStorage.Shared.StormInfo)
local Climate = require(ReplicatedStorage.Shared.Climate)

local Puddles = {}

-- Where puddles can form
local SEED = 33 -- change for a different layout
local COUNT = 300
local MAP_LIMIT = 1750 -- keep puddles inside the map edge
local SITE_CLEAR = 10 -- keep ground around survey beacons clear
local MIN_SPACING = 18 -- minimum distance between puddles
local MIN_RADIUS = 3.5
local MAX_RADIUS = 8
local FLAT = 0.98 -- how level the ground must be at the center (1 = perfectly level)
local FLAT_TOLERANCE = 0.4 -- how much the ground may rise or fall across the puddle, in studs
local LOW_BIAS = 0.3 -- how strongly puddles favor low-lying ground

-- Filling and drying (all per second)
local FILL_RATE = 0.045 -- fill rate under full rain
local CORE_BONUS = 1.0 -- extra fill in the heavy rain core
local EVAP_NIGHT = 0.004 -- drying rate at night
local EVAP_DAY = 0.012 -- drying rate in full sun
local STORM_EVAP_CUT = 0.85 -- how much storm cloud slows drying (0 to 1)
local TICK = 0.5 -- seconds between updates

-- Ground dampness (shared with the clients, which darken the terrain)
local WET_TIME = 50 -- seconds of full storm to soak the ground
local DRY_NIGHT = 260 -- seconds for soaked ground to dry at night
local DRY_DAY = 120 -- ...and in full sun

local PUDDLE_GROUND = {
	[Enum.Material.Grass] = true,
	[Enum.Material.LeafyGrass] = true,
	[Enum.Material.Sand] = true,
	[Enum.Material.Ground] = true,
	[Enum.Material.Mud] = true,
}

local sites = {}
local folder: Folder? = nil

-- 0 at night, 1 at midday
local function sunlight(): number
	return math.clamp(math.sin((Lighting.ClockTime - 6) / 12 * math.pi), 0, 1)
end

-- Sizes and fades a puddle to match how full it is
local function show(site)
	local level = site.level
	if math.abs(level - site.shown) < 0.015 then
		return
	end
	site.shown = level

	if level < 0.03 then
		site.part.Transparency = 1
		return
	end

	local scale = math.sqrt(level) -- area grows with the water, not the width
	site.part.Size = Vector3.new(0.2, site.radius * 2 * scale * site.stretch, site.radius * 2 * scale)
	site.part.Transparency = 0.5 - 0.3 * level
end

-- Finds puddle spots across the map. Run once, after the terrain and survey sites exist.
function Puddles.create()
	if folder then
		return
	end
	folder = Instance.new("Folder")
	folder.Name = "Puddles"
	folder.Parent = workspace

	local rng = Random.new(SEED)

	-- Only the terrain counts as ground
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { workspace.Terrain }

	local function ground(x: number, z: number): RaycastResult?
		return workspace:Raycast(Vector3.new(x, 200, z), Vector3.new(0, -400, 0), params)
	end

	local avoid = {}
	local beacons = workspace:FindFirstChild("Sites")
	if beacons then
		for _, beacon in beacons:GetChildren() do
			if beacon:IsA("BasePart") then
				table.insert(avoid, Vector2.new(beacon.Position.X, beacon.Position.Z))
			end
		end
	end

	local taken = {}
	local attempts = 0

	while #sites < COUNT and attempts < 6000 do
		attempts += 1
		local x = rng:NextNumber(-MAP_LIMIT, MAP_LIMIT)
		local z = rng:NextNumber(-MAP_LIMIT, MAP_LIMIT)
		local spot = Vector2.new(x, z)

		local blocked = false
		for _, point in avoid do
			if (spot - point).Magnitude < SITE_CLEAR then
				blocked = true
				break
			end
		end
		for _, point in taken do
			if (spot - point).Magnitude < MIN_SPACING then
				blocked = true
				break
			end
		end
		if blocked then
			continue
		end

		-- Level grass or sand only
		local hit = ground(x, z)
		if not hit or hit.Normal.Y < FLAT then
			continue
		end
		if not PUDDLE_GROUND[hit.Material] then
			continue
		end

		-- The ground has to stay fairly level all the way out to the edge of the puddle
		local radius = rng:NextNumber(MIN_RADIUS, MAX_RADIUS)
		local lowest = hit.Position.Y
		local level = true
		for i = 0, 5 do
			local angle = i / 6 * math.pi * 2
			local edge = ground(x + math.cos(angle) * radius, z + math.sin(angle) * radius)
			if not edge or math.abs(edge.Position.Y - hit.Position.Y) > FLAT_TOLERANCE then
				level = false
				break
			end
			lowest = math.min(lowest, edge.Position.Y)
		end
		if not level then
			continue
		end

		-- Low-lying spots are more likely to hold water
		local sum, count = 0, 0
		for i = 0, 7 do
			local angle = i / 8 * math.pi * 2
			local around = ground(x + math.cos(angle) * 24, z + math.sin(angle) * 24)
			if around then
				sum += around.Position.Y
				count += 1
			end
		end
		local lowness = if count > 0 then sum / count - hit.Position.Y else 0
		if rng:NextNumber() > math.clamp(0.3 + lowness * LOW_BIAS, 0.05, 1) then
			continue
		end

		-- Sit just above the lowest edge, so higher ground can poke through the water
		local position = Vector3.new(x, lowest + 0.12, z)
		local yaw = rng:NextNumber(0, math.pi * 2)

		local part = Instance.new("Part")
		part.Name = "Puddle"
		part.Shape = Enum.PartType.Cylinder
		part.Material = Enum.Material.Glass
		part.Color = Color3.fromRGB(78, 96, 116)
		part.Reflectance = 0.3
		part.Anchored = true
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.CastShadow = false
		part.Transparency = 1
		part.Size = Vector3.new(0.2, 0.1, 0.1)
		part.CFrame = CFrame.new(position) * CFrame.Angles(0, yaw, 0) * CFrame.Angles(0, 0, math.pi / 2)
		part.Parent = folder

		table.insert(taken, spot)
		table.insert(sites, {
			part = part,
			position = position,
			radius = radius,
			stretch = rng:NextNumber(0.8, 1.3),
			level = 0,
			shown = -1,
		})

		if #sites % 15 == 0 then
			task.wait()
		end
	end

	print(string.format("[Puddles] %d puddle spots found", #sites))
end

-- Fills and dries the puddles, and keeps the shared ground dampness up to date. Run once.
function Puddles.start()
	task.spawn(function()
		local wetness = 0
		local published = -1
		local last = os.clock()

		while true do
			task.wait(TICK)
			local now = os.clock()
			local dt = now - last
			last = now

			local storm = StormInfo.get()
			local raining = storm.phase ~= "calm" and storm.intensity > 0.02
			local sun = sunlight()
			local evaporation = EVAP_NIGHT + (EVAP_DAY - EVAP_NIGHT) * sun

			for _, site in sites do
				local rain, cloud = 0, 0
				if raining then
					local zones = StormInfo.zones(site.position, storm)
					rain = zones.overall + zones.rain * CORE_BONUS
					cloud = math.min(zones.overall * 1.5, 1)
				end

				-- Snow doesn't fill puddles
				rain *= 1 - Climate.precipSnow(site.position, math.min(rain, 1))

				local drying = evaporation * (1 - STORM_EVAP_CUT * cloud) * Climate.evaporation(site.position.X, site.position.Z)
				site.level = math.clamp(site.level + (rain * FILL_RATE - drying) * dt, 0, 1)
				show(site)
			end

			-- The whole map gets damp while a storm is on it, and dries slowly afterward
			if raining and storm.intensity > 0.15 then
				wetness += storm.intensity * dt / WET_TIME
			else
				wetness -= dt / (DRY_NIGHT + (DRY_DAY - DRY_NIGHT) * sun)
			end
			wetness = math.clamp(wetness, 0, 1)

			if math.abs(wetness - published) > 0.005 then
				published = wetness
				ReplicatedStorage:SetAttribute("GroundWetness", wetness)
			end
		end
	end)
end

return Puddles