local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local StormInfo = require(ReplicatedStorage.Shared.StormInfo)
local WorldGen = require(ReplicatedStorage.Shared.WorldGen)
local Hull = require(script.Parent.Hull)
local EFScale = require(ReplicatedStorage.Shared.EFScale)

local Vegetation = {}

-- Streaming: plants are built in chunks around each player and removed when you leave
local SEED = 21 -- change for a different layout
local CHUNK = 128 -- studs per chunk side
local CELL_COUNT = 14 -- candidate spots per chunk side (more = denser possible)
local LOAD_RADIUS = 288 -- chunks this close to a player are built
local UNLOAD_RADIUS = 380 -- ...and removed when farther than this
local DENSITY = 1 -- multiplies every plant's density (lower it if performance suffers)
local BUILD_BUDGET = 0.004 -- seconds of building per frame
local MANAGE_EVERY = 0.5
local EDGE_MARGIN = 150 -- keep plants away from the mountain wall at the map edge
local START_CLEAR = 60 -- keep the rover parking area open (centered on 0, -10)
local SITE_CLEAR = 16 -- keep ground around survey beacons open
local SIREN_CLEAR = 10 -- ...and around siren towers

-- Tornado
local RIP_RADIUS = { tree = 40, bush = 60, shrub = 78 } -- how far from the funnel each class gets torn out
local RIP_MIN_STRENGTH = 0.75 -- the funnel has to be on the ground
local RELEASE_BELOW = 0.25 -- debris is let go once the tornado is this weak
local MAX_AIRBORNE = 70 -- cap on plants in the air at once
local RIP_PER_TICK = 3 -- how many get torn out at a time
local TICK = 0.15 -- seconds between rip checks
local ORBIT_SPEED = 42 -- how fast debris circles the funnel
local CLIMB_SPEED = 30 -- how fast it rises
local CEILING = 90 -- height where debris stops climbing
local MAX_AGE = 28 -- longest a plant stays caught up
local FALL_TIME = 8 -- seconds a released plant lies around before disappearing
local REGROW_TIME = 150 -- seconds until a torn-out plant grows back

-- Impacts on rovers
local HIT_RADIUS = { tree = 9, bush = 7, shrub = 5.5 }
local HIT_DAMAGE = { tree = 22, bush = 9, shrub = 4 }
local HIT_MIN_SPEED = 20
local HIT_REF_SPEED = 50
local HIT_BOUNCE = 25

local M = Enum.Material
local BARK = Color3.fromRGB(92, 66, 44)
local DEAD_WOOD = Color3.fromRGB(116, 100, 82)
local SNOW = Color3.fromRGB(240, 244, 248)

local function set(...: Enum.Material)
	local result = {}
	for _, material in { ... } do
		result[material] = true
	end
	return result
end

-- Which ground each kind of plant can grow on
local SOIL = set(M.Grass, M.LeafyGrass, M.Ground, M.Mud)
local MOUNTAIN_SOIL = set(M.Ground, M.Slate)
local ALPINE_SOIL = set(M.Ground, M.Slate, M.Rock)
local SAND = set(M.Sand)
local DRY_SOIL = set(M.Sand, M.Ground, M.Sandstone)
local BADLAND_SOIL = set(M.Ground, M.Sandstone, M.Limestone)
local WET_SOIL = set(M.Mud, M.Ground)
local WILLOW_SOIL = set(M.Mud, M.Ground, M.LeafyGrass)

local function shade(rng: Random, r: number, g: number, b: number, spread: number): Color3
	local d = rng:NextNumber(-spread, spread)
	return Color3.fromRGB(math.clamp(r + d, 0, 255), math.clamp(g + d * 1.2, 0, 255), math.clamp(b + d * 0.6, 0, 255))
end

-- Adds one part to a plant. shape: "sphere" (an ellipsoid), "cylinder" (stands upright), "beam" (lies along X) or nil (a block)
local function addPart(
	model: Model,
	base: CFrame,
	offset: CFrame,
	size: Vector3,
	color: Color3,
	material: Enum.Material,
	shape: string?,
	solid: boolean?
): Part
	local part = Instance.new("Part")
	part.Anchored = true
	part.CanCollide = solid == true
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Material = material
	part.Color = color
	part.Size = size

	if shape == "cylinder" then
		part.Shape = Enum.PartType.Cylinder
		part.CFrame = base * offset * CFrame.Angles(0, 0, math.pi / 2)
	elseif shape == "beam" then
		part.Shape = Enum.PartType.Cylinder
		part.CFrame = base * offset
	else
		part.CFrame = base * offset
		if shape == "sphere" then
			local mesh = Instance.new("SpecialMesh")
			mesh.MeshType = Enum.MeshType.Sphere
			mesh.Parent = part
		end
	end

	part.Parent = model
	return part
end

-- The first part added to a plant is its trunk (or main body)

local function conifer(rng: Random, model: Model, base: CFrame, snowy: boolean)
	local height = rng:NextNumber(10, 17)
	local width = height * rng:NextNumber(0.08, 0.11)
	addPart(model, base, CFrame.new(0, height / 2 - 0.8, 0), Vector3.new(height, width, width), BARK, M.Wood, "cylinder", true)

	for layer = 0, 2 do
		local w = rng:NextNumber(7.5, 10) * (1 - layer * 0.28)
		addPart(
			model,
			base,
			CFrame.new(0, height * (0.42 + layer * 0.2), 0),
			Vector3.new(w, height * 0.36, w),
			shade(rng, 30, 86, 48, 10),
			M.Grass,
			"sphere"
		)
	end

	if snowy then
		for layer = 1, 2 do
			local w = rng:NextNumber(5, 7) * (1 - layer * 0.3)
			addPart(
				model,
				base,
				CFrame.new(0, height * (0.52 + layer * 0.2) + 0.9, 0),
				Vector3.new(w, height * 0.12, w),
				SNOW,
				M.Snow,
				"sphere"
			)
		end
	end
end

local function oak(rng: Random, model: Model, base: CFrame)
	local height = rng:NextNumber(9, 14)
	local width = height * rng:NextNumber(0.09, 0.12)
	addPart(model, base, CFrame.new(0, height / 2 - 0.8, 0), Vector3.new(height, width, width), BARK, M.Wood, "cylinder", true)

	local w = rng:NextNumber(9, 12)
	addPart(model, base, CFrame.new(0, height + 1.5, 0), Vector3.new(w, w * 0.8, w), shade(rng, 62, 120, 48, 12), M.Grass, "sphere")
	for _ = 1, 2 do
		local angle = rng:NextNumber(0, math.pi * 2)
		local s = w * rng:NextNumber(0.6, 0.75)
		addPart(
			model,
			base,
			CFrame.new(math.cos(angle) * w * 0.35, height + rng:NextNumber(-0.5, 1.2), math.sin(angle) * w * 0.35),
			Vector3.new(s, s * 0.8, s),
			shade(rng, 62, 120, 48, 12),
			M.Grass,
			"sphere"
		)
	end
end

local function willow(rng: Random, model: Model, base: CFrame)
	local height = rng:NextNumber(7, 10)
	addPart(model, base, CFrame.new(0, height / 2 - 0.8, 0), Vector3.new(height, 0.95, 0.95), BARK, M.Wood, "cylinder", true)

	local w = rng:NextNumber(13, 16)
	addPart(model, base, CFrame.new(0, height + 1, 0), Vector3.new(w, 5, w), shade(rng, 78, 126, 70, 10), M.Grass, "sphere")
	for i = 1, 3 do
		local angle = (i / 3 + rng:NextNumber(-0.1, 0.1)) * math.pi * 2
		addPart(
			model,
			base,
			CFrame.new(math.cos(angle) * w * 0.34, height - 1.5, math.sin(angle) * w * 0.34),
			Vector3.new(3.2, 6.5, 3.2),
			shade(rng, 92, 140, 80, 10),
			M.Grass,
			"sphere"
		)
	end
end

local function deadTree(rng: Random, model: Model, base: CFrame)
	local height = rng:NextNumber(7, 11)
	addPart(model, base, CFrame.new(0, height / 2 - 0.8, 0), Vector3.new(height, 0.8, 0.8), DEAD_WOOD, M.Wood, "cylinder", true)
	for side = -1, 1, 2 do
		addPart(
			model,
			base,
			CFrame.new(side * 0.8, height * rng:NextNumber(0.62, 0.8), 0) * CFrame.Angles(0, 0, -side * 0.9),
			Vector3.new(0.45, rng:NextNumber(2.4, 3.6), 0.45),
			DEAD_WOOD,
			M.Wood
		)
	end
end

local function cactus(rng: Random, model: Model, base: CFrame)
	local height = rng:NextNumber(6, 10)
	local green = shade(rng, 66, 120, 70, 8)
	addPart(model, base, CFrame.new(0, height / 2 - 0.5, 0), Vector3.new(height, 1.6, 1.6), green, M.Grass, "cylinder", true)

	for _ = 1, rng:NextInteger(1, 2) do
		local side = if rng:NextNumber() < 0.5 then -1 else 1
		local armHeight = height * rng:NextNumber(0.35, 0.6)
		addPart(model, base, CFrame.new(side * 1.8, armHeight, 0), Vector3.new(2.4, 1.1, 1.1), green, M.Grass, "beam")
		addPart(model, base, CFrame.new(side * 2.8, armHeight + 1.6, 0), Vector3.new(3.2, 1.1, 1.1), green, M.Grass, "cylinder")
	end
end

local function barrel(rng: Random, model: Model, base: CFrame)
	local w = rng:NextNumber(2.2, 3.2)
	addPart(model, base, CFrame.new(0, w * 0.4, 0), Vector3.new(w, w * 0.9, w), shade(rng, 70, 118, 66, 8), M.Grass, "sphere")
	if rng:NextNumber() < 0.3 then
		addPart(model, base, CFrame.new(0, w * 0.85, 0), Vector3.new(0.9, 0.5, 0.9), Color3.fromRGB(230, 110, 150), M.SmoothPlastic, "sphere")
	end
end

local function bush(rng: Random, model: Model, base: CFrame)
	for i = 1, 3 do
		local s = rng:NextNumber(2.8, 4.4)
		local angle = rng:NextNumber(0, math.pi * 2)
		local spread = if i == 1 then 0 else s * 0.5
		addPart(
			model,
			base,
			CFrame.new(math.cos(angle) * spread, s * 0.35, math.sin(angle) * spread),
			Vector3.new(s, s * 0.8, s),
			shade(rng, 48, 108, 46, 14),
			M.Grass,
			"sphere"
		)
	end
end

local function juniper(rng: Random, model: Model, base: CFrame)
	for i = 1, 2 do
		local s = rng:NextNumber(3, 4.6)
		addPart(
			model,
			base,
			CFrame.new(rng:NextNumber(-0.8, 0.8) * (i - 1), s * 0.38, rng:NextNumber(-0.8, 0.8) * (i - 1)),
			Vector3.new(s, s * 0.85, s),
			shade(rng, 70, 92, 60, 10),
			M.Grass,
			"sphere"
		)
	end
end

local function shrub(rng: Random, model: Model, base: CFrame)
	local dry = rng:NextNumber() < 0.3
	local color = if dry then shade(rng, 128, 114, 64, 12) else shade(rng, 86, 118, 58, 12)
	for _ = 1, 2 do
		local s = rng:NextNumber(1.6, 2.8)
		addPart(
			model,
			base,
			CFrame.new(rng:NextNumber(-0.6, 0.6), s * 0.3, rng:NextNumber(-0.6, 0.6)),
			Vector3.new(s, s * 0.6, s),
			color,
			M.Grass,
			"sphere"
		)
	end
end

local function deadBush(rng: Random, model: Model, base: CFrame)
	for _ = 1, 2 do
		local s = rng:NextNumber(1.8, 3)
		addPart(
			model,
			base,
			CFrame.new(rng:NextNumber(-0.7, 0.7), s * 0.28, rng:NextNumber(-0.7, 0.7)),
			Vector3.new(s, s * 0.5, s),
			shade(rng, 142, 118, 78, 12),
			M.Grass,
			"sphere"
		)
	end
end

local function fern(rng: Random, model: Model, base: CFrame)
	for _ = 1, 2 do
		local s = rng:NextNumber(2, 3.2)
		addPart(
			model,
			base,
			CFrame.new(rng:NextNumber(-0.6, 0.6), s * 0.22, rng:NextNumber(-0.6, 0.6)),
			Vector3.new(s * 1.3, s * 0.45, s * 1.3),
			shade(rng, 60, 130, 64, 10),
			M.Grass,
			"sphere"
		)
	end
end

local function alpine(rng: Random, model: Model, base: CFrame)
	for i = 1, 2 do
		local s = rng:NextNumber(1.8, 3)
		addPart(
			model,
			base,
			CFrame.new(rng:NextNumber(-0.6, 0.6) * (i - 1), s * 0.3, rng:NextNumber(-0.6, 0.6) * (i - 1)),
			Vector3.new(s, s * 0.6, s),
			shade(rng, 96, 112, 92, 10),
			M.Grass,
			"sphere"
		)
	end
end

local function reeds(rng: Random, model: Model, base: CFrame)
	local green = shade(rng, 96, 128, 62, 10)
	for i = 1, 5 do
		local height = rng:NextNumber(3.5, 6)
		local px, pz = rng:NextNumber(-1.2, 1.2), rng:NextNumber(-1.2, 1.2)
		local lean = CFrame.Angles(rng:NextNumber(-0.14, 0.14), 0, rng:NextNumber(-0.14, 0.14))
		addPart(model, base, CFrame.new(px, height / 2 - 0.3, pz) * lean, Vector3.new(height, 0.2, 0.2), green, M.Grass, "cylinder")
		if i <= 2 then
			addPart(model, base, CFrame.new(px, height - 0.7, pz) * lean, Vector3.new(0.9, 0.34, 0.34), Color3.fromRGB(96, 66, 40), M.SmoothPlastic, "cylinder")
		end
	end
end

-- What each kind of plant is, and how the tornado and rover treat it
local KINDS = {
	pine = {
		class = "tree",
		build = function(rng, model, base)
			conifer(rng, model, base, false)
		end,
	},
	snowpine = {
		class = "tree",
		build = function(rng, model, base)
			conifer(rng, model, base, true)
		end,
	},
	oak = { class = "tree", build = oak },
	willow = { class = "tree", build = willow },
	deadtree = { class = "tree", build = deadTree },
	cactus = { class = "bush", build = cactus },
	bush = { class = "bush", build = bush },
	juniper = { class = "bush", build = juniper },
	shrub = { class = "shrub", build = shrub },
	deadbush = { class = "shrub", build = deadBush },
	barrel = { class = "shrub", build = barrel },
	fern = { class = "shrub", build = fern },
	alpine = { class = "shrub", build = alpine },
	reeds = { class = "shrub", build = reeds },
}

-- Plants that sway in the wind: the client reads their "Base" attribute to know where the ground is
local SWAYS = { pine = true, snowpine = true, oak = true, willow = true, bush = true, juniper = true, reeds = true }

-- What grows in each biome. p is the chance per candidate spot, clump makes it grow in patches (0 = evenly spread),
-- channel gives each plant its own pattern of patches, minUp is how level the ground must be (1 = flat),
-- and maxHeight keeps it below a certain height.
local BIOME_PLANTS = {
	[WorldGen.PLAINS] = {
		{ kind = "oak", p = 0.018, clump = 1.2, channel = 1, minUp = 0.9, ground = SOIL },
		{ kind = "bush", p = 0.05, clump = 0.6, channel = 2, minUp = 0.85, ground = SOIL },
		{ kind = "shrub", p = 0.12, clump = 0.4, channel = 3, minUp = 0.75, ground = SOIL },
	},
	[WorldGen.FOREST] = {
		{ kind = "pine", p = 0.17, clump = 0.7, channel = 4, minUp = 0.8, ground = SOIL },
		{ kind = "oak", p = 0.17, clump = 0.7, channel = 5, minUp = 0.8, ground = SOIL },
		{ kind = "bush", p = 0.10, clump = 0.5, channel = 2, minUp = 0.8, ground = SOIL },
		{ kind = "fern", p = 0.16, clump = 0.5, channel = 6, minUp = 0.75, ground = SOIL },
	},
	[WorldGen.HILLS] = {
		{ kind = "oak", p = 0.012, clump = 1.1, channel = 7, minUp = 0.85, ground = SOIL },
		{ kind = "pine", p = 0.012, clump = 1.1, channel = 8, minUp = 0.85, ground = SOIL },
		{ kind = "bush", p = 0.06, clump = 0.6, channel = 2, minUp = 0.8, ground = SOIL },
		{ kind = "shrub", p = 0.16, clump = 0.4, channel = 3, minUp = 0.7, ground = SOIL },
	},
	[WorldGen.MOUNTAINS] = {
		{ kind = "snowpine", p = 0.09, clump = 1.0, channel = 9, minUp = 0.8, ground = MOUNTAIN_SOIL, maxHeight = 105 },
		{ kind = "alpine", p = 0.09, clump = 0.6, channel = 10, minUp = 0.75, ground = ALPINE_SOIL, maxHeight = 120 },
	},
	[WorldGen.DESERT] = {
		{ kind = "cactus", p = 0.008, clump = 1.0, channel = 11, minUp = 0.9, ground = SAND },
		{ kind = "barrel", p = 0.012, clump = 0.8, channel = 12, minUp = 0.9, ground = SAND },
		{ kind = "deadbush", p = 0.05, clump = 0.5, channel = 13, minUp = 0.85, ground = DRY_SOIL },
	},
	[WorldGen.BADLANDS] = {
		{ kind = "juniper", p = 0.012, clump = 1.0, channel = 14, minUp = 0.9, ground = BADLAND_SOIL },
		{ kind = "deadtree", p = 0.006, clump = 1.0, channel = 15, minUp = 0.9, ground = BADLAND_SOIL },
		{ kind = "deadbush", p = 0.035, clump = 0.5, channel = 13, minUp = 0.85, ground = BADLAND_SOIL },
	},
	[WorldGen.MARSH] = {
		{ kind = "reeds", p = 0.16, clump = 0.6, channel = 16, minUp = 0.9, ground = WET_SOIL },
		{ kind = "willow", p = 0.02, clump = 1.0, channel = 17, minUp = 0.9, ground = WILLOW_SOIL },
		{ kind = "shrub", p = 0.08, clump = 0.5, channel = 3, minUp = 0.85, ground = WILLOW_SOIL },
		{ kind = "bush", p = 0.03, clump = 0.5, channel = 2, minUp = 0.85, ground = WILLOW_SOIL },
	},
}

local folder: Folder
local airFolder: Folder
local rayParams: RaycastParams
local chunks = {} -- key -> chunk
local loading = {} -- chunks still being built, nearest first
local ripped = {} -- plant id -> time it grows back
local avoid = {} -- places to keep clear: { x, z, r }
local avoidReady = false
local avoidTries = 0

local function chunkKey(cx: number, cz: number): number
	return (cx + 500) * 1000 + (cz + 500)
end

-- Builds (or rebuilds) one plant from its saved record
local function buildPlant(plant)
	local chunk = plant.chunk
	if chunk.dead or not chunk.folder.Parent then
		return
	end

	local model = Instance.new("Model")
	model.Name = plant.kind
	KINDS[plant.kind].build(Random.new(plant.seed), model, plant.base)

	local primary = model:FindFirstChildWhichIsA("BasePart")
	if not primary then
		model:Destroy()
		return
	end
	model.PrimaryPart = primary
	if SWAYS[plant.kind] then
		model:SetAttribute("Base", plant.base.Position)
	end
	model.Parent = chunk.folder

	plant.model = model
	plant.state = "rooted"
end

-- A torn-out plant grows back after a while (as long as its chunk is still loaded)
local function regrowLater(plant, delay: number)
	plant.state = "gone"
	plant.model = nil
	ripped[plant.id] = os.clock() + delay

	task.delay(delay, function()
		if plant.state == "gone" and not plant.chunk.dead and plant.chunk.folder.Parent then
			ripped[plant.id] = nil
			buildPlant(plant)
		end
	end)
end

-- Works out which plants should grow in a chunk. The same chunk always gives the same list.
local function generate(chunk)
	local x0, z0 = chunk.cx * CHUNK, chunk.cz * CHUNK
	local step = CHUNK / CELL_COUNT
	local limit = WorldGen.SIZE / 2 - EDGE_MARGIN
	local rng = Random.new((chunk.cx + 4096) * 7919 + (chunk.cz + 4096) * 104729 + SEED * 15485863)

	-- Only the keep-clear spots that touch this chunk matter
	local near = {}
	for _, spot in avoid do
		if spot.x > x0 - spot.r and spot.x < x0 + CHUNK + spot.r and spot.z > z0 - spot.r and spot.z < z0 + CHUNK + spot.r then
			table.insert(near, spot)
		end
	end

	local list = {}
	local index = 0

	for gx = 0, CELL_COUNT - 1 do
		for gz = 0, CELL_COUNT - 1 do
			index += 1

			-- Always draw the same random numbers, so skipping a spot never shifts the others
			local x = x0 + (gx + rng:NextNumber(0.2, 0.8)) * step
			local z = z0 + (gz + rng:NextNumber(0.2, 0.8)) * step
			local roll = rng:NextNumber()
			local seed = rng:NextInteger(1, 1000000)
			local yaw = rng:NextNumber(0, math.pi * 2)

			local blocked = math.abs(x) > limit or math.abs(z) > limit
			if not blocked and x * x + (z + 10) * (z + 10) < START_CLEAR * START_CLEAR then
				blocked = true
			end
			if not blocked then
				for _, spot in near do
					local dx, dz = x - spot.x, z - spot.z
					if dx * dx + dz * dz < spot.r * spot.r then
						blocked = true
						break
					end
				end
			end

			if not blocked then
				local height, biome = WorldGen.sample(x, z)
				local entries = BIOME_PLANTS[biome]

				if entries then
					local total = 0
					for _, entry in entries do
						local patch = math.clamp(0.5 + math.noise(x / 110 + 0.31, z / 110 + 0.77, SEED + entry.channel * 7.3) * 1.5, 0, 1)
						total += entry.p * DENSITY * math.min((patch * 2) ^ entry.clump, 3)

						if roll < total then
							if not (entry.maxHeight and height > entry.maxHeight) then
								table.insert(list, { x = x, z = z, yaw = yaw, seed = seed, index = index, entry = entry })
							end
							break
						end
					end
				end
			end
		end
	end

	return list
end

-- Places one planned plant on the actual terrain surface, if the ground suits it
local function place(chunk, c)
	local entry = c.entry
	local hit = workspace:Raycast(Vector3.new(c.x, 500, c.z), Vector3.new(0, -700, 0), rayParams)
	if not hit or hit.Normal.Y < entry.minUp or not entry.ground[hit.Material] then
		return
	end
	if entry.maxHeight and hit.Position.Y > entry.maxHeight then
		return
	end

	-- Sink the base a little on slopes, so a trunk never floats on the downhill side
	local sink = (1 - hit.Normal.Y) * 4
	local plant = {
		id = chunk.key .. ":" .. c.index,
		kind = entry.kind,
		class = KINDS[entry.kind].class,
		seed = c.seed,
		base = CFrame.new(hit.Position - Vector3.new(0, sink, 0)) * CFrame.Angles(0, c.yaw, 0),
		state = "rooted",
		model = nil,
		chunk = chunk,
	}
	table.insert(chunk.plants, plant)

	-- A plant that was torn out earlier stays gone until its time is up, even after its chunk was unloaded
	local gone = ripped[plant.id]
	if gone and os.clock() < gone then
		regrowLater(plant, gone - os.clock())
	else
		ripped[plant.id] = nil
		buildPlant(plant)
	end
end

-- Does the building work, nearest chunks first, within the time budget
local function work(deadline: number)
	while os.clock() < deadline do
		local chunk = loading[1]
		if not chunk then
			return
		end

		if chunk.dead then
			table.remove(loading, 1)
		elseif not chunk.queue then
			chunk.queue = generate(chunk)
			chunk.cursor = 1
		else
			local c = chunk.queue[chunk.cursor]
			if not c then
				chunk.loaded = true
				table.remove(loading, 1)
			else
				chunk.cursor += 1
				place(chunk, c)
			end
		end
	end
end

local function unload(chunk)
	chunk.dead = true
	chunks[chunk.key] = nil
	chunk.folder:Destroy()
	table.clear(chunk.plants)
end

-- Gathers the places that must stay clear (survey beacons and siren towers)
local function findAvoid(): boolean
	local sites = workspace:FindFirstChild("Sites")
	local sirens = workspace:FindFirstChild("Sirens")
	avoidTries += 1
	if not (sites and sirens) and avoidTries < 20 then
		return false
	end

	if sites then
		for _, beacon in sites:GetChildren() do
			if beacon:IsA("BasePart") then
				table.insert(avoid, { x = beacon.Position.X, z = beacon.Position.Z, r = SITE_CLEAR })
			end
		end
	end
	if sirens then
		for _, model in sirens:GetChildren() do
			if model:IsA("Model") then
				local position = model:GetPivot().Position
				table.insert(avoid, { x = position.X, z = position.Z, r = SIREN_CLEAR })
			end
		end
	end
	return true
end

-- Decides which chunks should exist, based on where the players are
local function manage()
	if not avoidReady then
		avoidReady = findAvoid()
		if not avoidReady then
			return
		end
	end

	local points = {}
	for _, player in Players:GetPlayers() do
		local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
		if root then
			table.insert(points, Vector2.new(root.Position.X, root.Position.Z))
		end
	end

	local wanted = {}
	local half = CHUNK / 2
	for _, point in points do
		local first = math.floor((point.X - LOAD_RADIUS - CHUNK) / CHUNK)
		local last = math.floor((point.X + LOAD_RADIUS + CHUNK) / CHUNK)
		local firstZ = math.floor((point.Y - LOAD_RADIUS - CHUNK) / CHUNK)
		local lastZ = math.floor((point.Y + LOAD_RADIUS + CHUNK) / CHUNK)

		for cx = first, last do
			for cz = firstZ, lastZ do
				local center = Vector2.new((cx + 0.5) * CHUNK, (cz + 0.5) * CHUNK)
				local distance = (center - point).Magnitude
				if distance < LOAD_RADIUS + half then
					local key = chunkKey(cx, cz)
					local known = wanted[key]
					if not known or distance < known.distance then
						wanted[key] = { cx = cx, cz = cz, distance = distance }
					end
				end
			end
		end
	end

	-- New chunks, nearest first
	local fresh = {}
	for key, info in wanted do
		if not chunks[key] then
			local chunkFolder = Instance.new("Folder")
			chunkFolder.Name = "Chunk_" .. info.cx .. "_" .. info.cz
			chunkFolder.Parent = folder

			local chunk = {
				key = key,
				cx = info.cx,
				cz = info.cz,
				folder = chunkFolder,
				plants = {},
				queue = nil,
				cursor = 1,
				loaded = false,
				dead = false,
				distance = info.distance,
			}
			chunks[key] = chunk
			table.insert(fresh, chunk)
		end
	end
	table.sort(fresh, function(a, b)
		return a.distance < b.distance
	end)
	for _, chunk in fresh do
		table.insert(loading, chunk)
	end

	-- Chunks nobody is near any more
	for _, chunk in chunks do
		local center = Vector2.new((chunk.cx + 0.5) * CHUNK, (chunk.cz + 0.5) * CHUNK)
		local keep = false
		for _, point in points do
			if (center - point).Magnitude < UNLOAD_RADIUS then
				keep = true
				break
			end
		end
		if not keep then
			unload(chunk)
		end
	end
end

function Vegetation.create()
	if folder then
		return
	end

	folder = Instance.new("Folder")
	folder.Name = "Vegetation"
	folder.Parent = workspace

	airFolder = Instance.new("Folder")
	airFolder.Name = "VegetationAirborne"
	airFolder.Parent = workspace

	-- Only the terrain counts as ground when placing a plant
	rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Include
	rayParams.FilterDescendantsInstances = { workspace.Terrain }
end

-- A quick summary, for checking things from the Command Bar (Server context):
--   print(require(game.ServerScriptService.Server.Vegetation).stats())
function Vegetation.stats(): string
	local chunkCount, plantCount, pending = 0, 0, #loading
	for _, chunk in chunks do
		chunkCount += 1
		plantCount += #chunk.plants
	end
	local parts = 0
	if folder then
		for _, descendant in folder:GetDescendants() do
			if descendant:IsA("BasePart") then
				parts += 1
			end
		end
	end
	return string.format("[Vegetation] %d chunks (%d still building), %d plants, %d parts", chunkCount, pending, plantCount, parts)
end

-- Streams plants in around the players, and lets tornadoes tear them out. Run once.
function Vegetation.start()
	Vegetation.create()

	local rng = Random.new()
	local airborne = {}
	local timer = 0
	local manageTimer = MANAGE_EVERY

	-- Pulls a plant out of the ground
	local function rip(plant, power: number?)
		local model = plant.model
		if not model or not model.PrimaryPart then
			return
		end

		plant.state = "airborne"
		local primary = model.PrimaryPart

		-- Move it out of its chunk, so unloading the chunk can't delete it mid-flight
		model.Parent = airFolder

		-- Weld it into one piece while it's still anchored, then let it go
		for _, part in model:GetChildren() do
			if part:IsA("BasePart") and part ~= primary then
				local weld = Instance.new("WeldConstraint")
				weld.Part0 = primary
				weld.Part1 = part
				weld.Parent = part
			end
		end
		for _, part in model:GetChildren() do
			if part:IsA("BasePart") then
				part.Anchored = false
				part.CanCollide = false
			end
		end

		-- The server steers the debris itself, so it behaves the same for everyone
		pcall(function()
			primary:SetNetworkOwner(nil)
		end)
		primary.AssemblyLinearVelocity = Vector3.new(rng:NextNumber(-8, 8), 18, rng:NextNumber(-8, 8))

		table.insert(airborne, {
			plant = plant,
			model = model,
			primary = primary,
			age = 0,
			extra = rng:NextNumber(2, 14),
			climb = rng:NextNumber(0.6, 1.2),
			groundY = plant.base.Position.Y,
			power = power or 1,
			spin = Vector3.new(rng:NextNumber(-4, 4), rng:NextNumber(-4, 4), rng:NextNumber(-4, 4)),
		})
	end

	-- Stops steering a plant: it falls, lies around for a while, and then disappears
	local function letGo(item)
		item.primary.CanCollide = true
		Debris:AddItem(item.model, FALL_TIME)
		regrowLater(item.plant, REGROW_TIME * (0.6 + item.power))
	end

	RunService.Heartbeat:Connect(function(dt)
		-- Stream plants in and out
		manageTimer += dt
		if manageTimer >= MANAGE_EVERY then
			manageTimer = 0
			local ok, err = pcall(manage)
			if not ok then
				warn("[Vegetation] " .. tostring(err))
			end
		end

		local ok, err = pcall(work, os.clock() + BUILD_BUDGET)
		if not ok then
			warn("[Vegetation] " .. tostring(err))
		end

		local tornado = StormInfo.tornado()
		local center = tornado.position
		local ef = EFScale.get(tornado.ef)
		local grow = math.clamp(ef.radius / 9, 0.5, 2.7) -- bigger tornadoes spiral debris out wider
		local reachScale = ef.pull / 105 -- ...and tear plants out from further away

		-- Tear out plants near the funnel, closest first (only the chunks near it are checked)
		timer += dt
		if tornado.strength >= RIP_MIN_STRENGTH and timer >= TICK then
			timer = 0

			if #airborne < MAX_AIRBORNE then
				local widest = RIP_RADIUS.shrub * reachScale * tornado.strength
				local candidates = {}

				for _, chunk in chunks do
					local cx, cz = (chunk.cx + 0.5) * CHUNK, (chunk.cz + 0.5) * CHUNK
					if Vector2.new(cx - center.X, cz - center.Z).Magnitude < widest + CHUNK * 0.71 then
						for _, plant in chunk.plants do
							if plant.state == "rooted" and plant.model then
								local position = plant.base.Position
								local distance = Vector2.new(position.X - center.X, position.Z - center.Z).Magnitude
								local reach = RIP_RADIUS[plant.class] * reachScale * tornado.strength
								if distance < reach then
									table.insert(candidates, { plant = plant, score = distance / reach })
								end
							end
						end
					end
				end

				table.sort(candidates, function(a, b)
					return a.score < b.score
				end)

				for i = 1, math.min(#candidates, RIP_PER_TICK, MAX_AIRBORNE - #airborne) do
					rip(candidates[i].plant, ef.power)
				end
			end
		end

		-- Spin everything that's been torn out up the funnel
		for index = #airborne, 1, -1 do
			local item = airborne[index]
			local primary = item.primary

			if not primary.Parent then
				table.remove(airborne, index)
				regrowLater(item.plant, REGROW_TIME)
			else
				item.age += dt

				if tornado.strength < RELEASE_BELOW or item.age > MAX_AGE then
					table.remove(airborne, index)
					letGo(item)
				else
					local position = primary.Position
					local offset = Vector3.new(position.X - center.X, 0, position.Z - center.Z)
					local distance = math.max(offset.Magnitude, 1)
					local radial = offset / distance
					local tangent = Vector3.new(radial.Z, 0, -radial.X)

					-- The funnel widens with height, so debris spirals outward as it climbs
					local height = position.Y - item.groundY
					local orbit = (6 + height * 0.3 + item.extra) * grow
					local radialSpeed = math.clamp((orbit - distance) * 1.5, -45, 45)
					local up = if height < ef.ceiling then CLIMB_SPEED * (ef.climb / 24) * item.climb else math.clamp((ef.ceiling - height) * 0.8, -20, 0)

					local wanted = tangent * ORBIT_SPEED * (0.75 + 0.25 * ef.power) + radial * radialSpeed + Vector3.yAxis * up
					primary.AssemblyLinearVelocity = primary.AssemblyLinearVelocity:Lerp(wanted, math.min(dt * 3, 1))
						+ Vector3.new(0, workspace.Gravity * dt, 0)
					primary.AssemblyAngularVelocity = item.spin

					-- Smash into a rover? The plant breaks away and the rover takes the damage
					local class = item.plant.class
					for rover in Hull.rovers do
						local chassis = rover.PrimaryPart
						if chassis and (chassis.Position - primary.Position).Magnitude < HIT_RADIUS[class] then
							local relative = primary.AssemblyLinearVelocity - chassis.AssemblyLinearVelocity
							local speed = relative.Magnitude
							if speed >= HIT_MIN_SPEED then
								Hull.Impact:Fire(rover, HIT_DAMAGE[class] * math.clamp(speed / HIT_REF_SPEED, 0.6, 2))

								-- Knock the plant away from the rover, then let it fall
								local away = (primary.Position - chassis.Position) * Vector3.new(1, 0, 1)
								local direction = if away.Magnitude > 0.1 then away.Unit else Vector3.xAxis
								primary.AssemblyLinearVelocity = direction * HIT_BOUNCE + Vector3.new(0, 14, 0)

								table.remove(airborne, index)
								letGo(item)
								break
							end
						end
					end
				end
			end
		end
	end)
end

return Vegetation