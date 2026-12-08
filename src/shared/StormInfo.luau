local ReplicatedStorage = game:GetService("ReplicatedStorage")

local StormInfo = {}

local TORNADO_UNIT = 120 -- the tornado's radar signature is drawn at this scale, whatever the storm's size

local function smooth(t: number): number
	t = math.clamp(t, 0, 1)
	return t * t * (3 - 2 * t)
end

-- The storm's own axes: forward is the way it travels, right is to its right
local function axes(storm)
	local direction = storm.direction or Vector3.zero
	local forward = Vector3.new(direction.X, 0, direction.Z)
	if forward.Magnitude > 0.001 then
		forward = forward.Unit
	else
		forward = Vector3.new(0, 0, -1)
	end
	return forward, forward:Cross(Vector3.yAxis)
end

-- How far a spot is from the middle of the footprint, where 1 is the edge. r is across the storm, f is along its path.
-- power 2 makes an oval, and higher powers make a rounded rectangle (squall lines).
local function footprint(r: number, f: number, radius: number, stretch: number, power: number): number
	local u = math.abs(r) / (radius * stretch)
	local v = math.abs(f) / radius
	return (u ^ power + v ^ power) ^ (1 / power)
end

-- How far forward the gust front sits at a given position along the line
local function ringF(R: number, L: number, power: number, r: number, ring: number): number
	local u = math.min(math.abs(r) / (L * ring), 1)
	return R * ring * (1 - u ^ power) ^ (1 / power)
end

local function comp(r: number, f: number, rad: number, heavy: boolean?)
	return { r = r, f = f, rad = rad, heavy = heavy }
end

local function newLayout()
	return {
		mirror = 1,
		updraft = {}, -- violent rotating wind (supercells only)
		hail = {},
		rain = {},
		towers = {}, -- the tall parts of the cloud
		shelf = {}, -- the low shelf cloud along the gust front
		anvil = {}, -- the pale flat top
		wall = { r = 0, f = 0, cloud = false }, -- where a tornado drops from
	}
end

-- A fan of anvil puffs spreading forward from a tower
local function addAnvil(layout, rng: Random, R: number, fromR: number, fromF: number, count: number)
	for _ = 1, count do
		local t = rng:NextNumber()
		table.insert(layout.anvil, {
			r = fromR * (1 - t) + rng:NextNumber(-1, 1) * R * (0.25 + 0.5 * t),
			f = fromF + (R - fromF) * t,
			w = R * rng:NextNumber(0.5, 0.85),
		})
	end
end

-- Layouts: every position is in studs from the storm's center ("r" to its right, "f" along its path)

local function buildSupercell(rng: Random, R: number, S: number)
	local layout = newLayout()
	local mirror = if rng:NextNumber() < 0.25 then -1 else 1 -- some supercells are mirror images
	layout.mirror = mirror

	local function j(value: number): number
		return value * (1 + rng:NextNumber(-0.12, 0.12))
	end

	local updraft = comp(mirror * j(0.28) * R, j(-0.30) * R, j(0.20) * R)
	table.insert(layout.updraft, updraft)
	table.insert(layout.hail, comp(mirror * j(0.14) * R, j(-0.08) * R, j(0.24) * R))
	table.insert(layout.rain, comp(-mirror * j(0.18) * R, j(0.20) * R, j(0.38) * R, true))

	table.insert(layout.towers, {
		r = updraft.r,
		f = updraft.f,
		rad = updraft.rad,
		levels = 5,
		height = 100 + R * 0.1,
		lean = 0.12 * R,
		dome = true,
	})
	layout.wall = { r = updraft.r, f = updraft.f + 0.12 * R, cloud = true }

	for step = -4, 4 do
		local a = math.rad(step * 17.5)
		table.insert(layout.shelf, {
			r = math.sin(a) * R * 0.85 * S,
			f = math.cos(a) * R * 0.85,
			yaw = -a,
			len = R * 0.48,
		})
	end

	addAnvil(layout, rng, R, updraft.r, updraft.f, 14)
	return layout
end

local function buildSquall(rng: Random, R: number, S: number)
	local layout = newLayout()
	local L = R * S
	local power, ring = 3.5, 0.85

	local function front(r: number): number
		return ringF(R, L, power, r, ring)
	end

	-- Heavy rain: a band along the whole line, just behind the gust front
	local rainSpacing = R * 0.75
	local rainCount = math.max(math.floor(1.8 * L / rainSpacing), 3)
	for i = 0, rainCount do
		local r = (-0.9 + 1.8 * i / rainCount) * L
		table.insert(layout.rain, comp(r, front(r) - 0.5 * R, R * rng:NextNumber(0.42, 0.55), rng:NextNumber() < 0.65))
	end

	-- A few hail cores embedded in the line
	for _ = 1, rng:NextInteger(2, 4) do
		local r = rng:NextNumber(-0.7, 0.7) * L
		table.insert(layout.hail, comp(r, front(r) - 0.5 * R, R * rng:NextNumber(0.24, 0.32)))
	end

	-- A row of towering cumulus along the front
	local towerCount = math.clamp(math.floor(1.8 * L / (R * 1.9)), 4, 9)
	for i = 0, towerCount - 1 do
		local r = (-0.85 + 1.7 * i / (towerCount - 1)) * L
		table.insert(layout.towers, {
			r = r,
			f = front(r) - 0.2 * R,
			rad = R * rng:NextNumber(0.32, 0.42),
			levels = 2,
			height = rng:NextNumber(60, 120),
			lean = 0.1 * R,
			dome = false,
		})
	end

	-- Shelf cloud: a long low roll along the leading edge, each piece turned to follow the line
	local shelfCount = math.clamp(math.floor(1.9 * L / (R * 0.75)), 8, 22)
	for i = 0, shelfCount - 1 do
		local r = (-0.95 + 1.9 * i / (shelfCount - 1)) * L
		local slope = (front(r + 2) - front(r - 2)) / 4
		table.insert(layout.shelf, { r = r, f = front(r) + 0.02 * R, yaw = math.atan2(slope, 1), len = R * 0.9 })
	end

	-- Anvil: a pale strip pushed out ahead of the line
	local anvilCount = math.clamp(math.floor(1.8 * L / (R * 0.9)), 6, 14)
	for i = 0, anvilCount - 1 do
		local r = (-0.9 + 1.8 * i / (anvilCount - 1)) * L
		table.insert(layout.anvil, { r = r, f = front(r) + R * rng:NextNumber(0.1, 0.5), w = R * rng:NextNumber(0.7, 1.0) })
	end

	-- A tornado, if one ever forms, spins up somewhere along the line (there's no wall cloud)
	local wallR = rng:NextNumber(-0.4, 0.4) * L
	layout.wall = { r = wallR, f = front(wallR) - 0.2 * R, cloud = false }
	return layout
end

local function buildMulticell(rng: Random, R: number, S: number)
	local layout = newLayout()
	local count = rng:NextInteger(3, 5)
	local offsetAngle = rng:NextNumber(0, math.pi * 2)
	local main = { r = 0, f = 0 }

	for i = 1, count do
		local r, f, rad
		if i == 1 then
			-- The strongest cell sits near the middle
			r, f = rng:NextNumber(-0.1, 0.1) * R * S, rng:NextNumber(-0.1, 0.1) * R
			rad = R * rng:NextNumber(0.22, 0.28)
			main = { r = r, f = f }
		else
			-- The others ring around it
			local angle = offsetAngle + (i - 1) / (count - 1) * math.pi * 2 + rng:NextNumber(-0.4, 0.4)
			local distance = R * rng:NextNumber(0.4, 0.62)
			r, f = math.sin(angle) * distance * S, math.cos(angle) * distance
			rad = R * rng:NextNumber(0.15, 0.22)
		end

		table.insert(layout.rain, comp(r, f, rad * 1.3, true))
		if rng:NextNumber() < 0.6 then
			table.insert(
				layout.hail,
				comp(r + rng:NextNumber(-0.2, 0.2) * rad, f + rng:NextNumber(-0.2, 0.2) * rad, rad * 0.55)
			)
		end

		-- Cells are at different stages of life, so their towers differ in height
		local levels = rng:NextInteger(3, 5)
		table.insert(layout.towers, {
			r = r,
			f = f,
			rad = rad,
			levels = levels,
			height = levels * 26,
			lean = 0.04 * R,
			dome = levels == 5,
		})
	end

	layout.wall = { r = main.r, f = main.f + 0.1 * R, cloud = false }
	addAnvil(layout, rng, R, main.r, main.f, 12)
	return layout
end

local function buildPulse(rng: Random, R: number, S: number)
	local layout = newLayout()
	table.insert(layout.hail, comp(0, 0.04 * R, R * 0.34))
	table.insert(layout.rain, comp(0, 0.1 * R, R * 0.5, true))
	table.insert(layout.towers, { r = 0, f = 0, rad = R * 0.3, levels = 5, height = 150, lean = 0.05 * R, dome = true })
	layout.wall = { r = 0, f = 0.05 * R, cloud = false }
	addAnvil(layout, rng, R, 0, 0, 12)
	return layout
end

-- The kinds of storm. Tweak these numbers to change how often each appears and how it behaves.
StormInfo.TYPES = {
	supercell = {
		name = "Supercell",
		weight = 35, -- how often it's picked, relative to the others
		power = 2, -- footprint shape (2 = oval, higher = more rectangular)
		size = { 220, 340 }, -- radius range, in studs
		stretch = { 1.0, 1.25 }, -- how much longer than deep it is
		speed = 9, -- studs per second
		timing = { 40, 120, 45 }, -- seconds forming, at full strength, and fading
		tornado = 0.6, -- chance of a tornado
		strikes = 1.0, -- time between lightning strikes (lower = more lightning)
		gust = 1.0, -- strength of the gust front's wind surge
		ring = 0.85, -- where the gust front sits (fraction of the footprint)
		gustWidth = 0.14,
		build = buildSupercell,
	},
	squall = {
		name = "Squall line",
		weight = 30,
		power = 3.5,
		size = { 140, 180 },
		stretch = { 3.0, 4.5 },
		speed = 10,
		timing = { 30, 130, 50 },
		tornado = 0.08,
		strikes = 0.9,
		gust = 1.8,
		ring = 0.85,
		gustWidth = 0.18,
		build = buildSquall,
	},
	multicell = {
		name = "Multicell cluster",
		weight = 20,
		power = 2.4,
		size = { 260, 380 },
		stretch = { 1.0, 1.3 },
		speed = 7,
		timing = { 45, 130, 50 },
		tornado = 0.05,
		strikes = 0.8,
		gust = 1.0,
		ring = 0.85,
		gustWidth = 0.14,
		build = buildMulticell,
	},
	pulse = {
		name = "Pulse storm",
		weight = 15,
		power = 2,
		size = { 150, 220 },
		stretch = { 1.0, 1.0 },
		speed = 8,
		timing = { 25, 45, 30 },
		tornado = 0,
		strikes = 0.45,
		gust = 1.3,
		ring = 0.85,
		gustWidth = 0.14,
		build = buildPulse,
	},
}

local TYPES = StormInfo.TYPES
local ZONE_KINDS = { "updraft", "hail", "rain" }

-- Reads the current storm from values the server publishes
function StormInfo.get()
	return {
		phase = ReplicatedStorage:GetAttribute("StormPhase") or "calm",
		kind = ReplicatedStorage:GetAttribute("StormKind") or "supercell",
		seed = ReplicatedStorage:GetAttribute("StormSeed") or 1,
		center = Vector3.new(
			ReplicatedStorage:GetAttribute("StormX") or 0,
			0,
			ReplicatedStorage:GetAttribute("StormZ") or 0
		),
		direction = Vector3.new(
			ReplicatedStorage:GetAttribute("StormDirX") or 0,
			0,
			ReplicatedStorage:GetAttribute("StormDirZ") or 1
		),
		radius = ReplicatedStorage:GetAttribute("StormRadius") or 240,
		stretch = ReplicatedStorage:GetAttribute("StormStretch") or 1,
		intensity = ReplicatedStorage:GetAttribute("StormIntensity") or 0,
	}
end

-- A copy of the storm with a bigger (or smaller) footprint, for things that react before the storm arrives
function StormInfo.widen(storm, factor: number)
	local copy = table.clone(storm)
	copy.radius = storm.radius * factor
	return copy
end

-- The layout is worked out from the storm's seed, so the server and every player agree on it
local cache = { kind = nil, seed = nil, radius = nil, stretch = nil, layout = nil }

function StormInfo.layout(storm)
	local kind = if TYPES[storm.kind] then storm.kind else "supercell"
	local seed = storm.seed or 1
	local stretch = storm.stretch or 1

	if cache.layout and cache.kind == kind and cache.seed == seed and cache.radius == storm.radius and cache.stretch == stretch then
		return cache.layout
	end

	local layout = TYPES[kind].build(Random.new(seed), storm.radius, stretch)
	cache.kind, cache.seed, cache.radius, cache.stretch, cache.layout = kind, seed, storm.radius, stretch, layout
	return layout
end

-- World position of a spot given in the storm's own frame
function StormInfo.toWorld(storm, r: number, f: number): Vector3
	local forward, right = axes(storm)
	return storm.center + right * r + forward * f
end

-- How hard the storm hits a given spot: 0 = clear, 1 = dead center at full strength
function StormInfo.intensityAt(position: Vector3, storm)
	storm = storm or StormInfo.get()
	if storm.intensity <= 0 then
		return 0
	end

	local info = TYPES[storm.kind] or TYPES.supercell
	local forward, right = axes(storm)
	local offset = Vector3.new(position.X - storm.center.X, 0, position.Z - storm.center.Z)
	local d = footprint(offset:Dot(right), offset:Dot(forward), storm.radius, storm.stretch or 1, info.power)
	return smooth(1 - d) * storm.intensity
end

-- Rough distance in studs to the edge of the storm (negative when you're inside it)
function StormInfo.edgeDistance(position: Vector3, storm): number
	local info = TYPES[storm.kind] or TYPES.supercell
	local forward, right = axes(storm)
	local offset = Vector3.new(position.X - storm.center.X, 0, position.Z - storm.center.Z)
	local stretch = storm.stretch or 1
	local p = info.power

	local u = math.abs(offset:Dot(right)) / (storm.radius * stretch)
	local v = math.abs(offset:Dot(forward)) / storm.radius
	local d = (u ^ p + v ^ p) ^ (1 / p)
	if d < 0.0001 then
		return -storm.radius
	end

	local gradU = u ^ (p - 1) / (storm.radius * stretch)
	local gradV = v ^ (p - 1) / storm.radius
	local gradient = math.sqrt(gradU * gradU + gradV * gradV) * d ^ (1 - p)
	return (d - 1) / math.max(gradient, 0.000001)
end

-- A random spot inside the storm, in its own frame (reach 1 is the very edge)
function StormInfo.randomPoint(storm, rng: Random, reach: number?): (number, number)
	reach = reach or 0.85
	local info = TYPES[storm.kind] or TYPES.supercell
	local stretch = storm.stretch or 1
	local L = storm.radius * stretch

	for _ = 1, 12 do
		local r = rng:NextNumber(-1, 1) * L * reach
		local f = rng:NextNumber(-1, 1) * storm.radius * reach
		if footprint(r, f, storm.radius, stretch, info.power) <= reach then
			return r, f
		end
	end
	return 0, 0
end

-- Where lightning likes to strike: the middle of the updrafts, hail cores and heavy rain cores
function StormInfo.hotSpots(storm)
	local layout = StormInfo.layout(storm)
	local spots = {}
	for _, kind in ZONE_KINDS do
		for _, c in layout[kind] do
			if kind ~= "rain" or c.heavy then
				table.insert(spots, { position = StormInfo.toWorld(storm, c.r, c.f), rad = c.rad })
			end
		end
	end
	return spots
end

-- World position of the first zone of a kind ("rain", "hail" or "updraft")
function StormInfo.zoneCenter(name: string, storm): Vector3
	local list = StormInfo.layout(storm)[name]
	local first = list and list[1]
	if not first then
		return storm.center
	end
	return StormInfo.toWorld(storm, first.r, first.f)
end

-- How strongly each part of the storm affects a spot (0 to 1 each).
-- Returns rain, hail, updraft, gust (the leading-edge surge) and overall.
function StormInfo.zones(position: Vector3, storm)
	storm = storm or StormInfo.get()

	local result = {
		rain = 0,
		hail = 0,
		updraft = 0,
		gust = 0,
		overall = StormInfo.intensityAt(position, storm),
	}
	if storm.intensity <= 0 then
		return result
	end

	local info = TYPES[storm.kind] or TYPES.supercell
	local stretch = storm.stretch or 1
	local forward, right = axes(storm)
	local offset = Vector3.new(position.X - storm.center.X, 0, position.Z - storm.center.Z)
	local r = offset:Dot(right)
	local f = offset:Dot(forward)
	local layout = StormInfo.layout(storm)

	-- The strongest core of each kind wins at any one spot
	for _, kind in ZONE_KINDS do
		local best = 0
		for _, c in layout[kind] do
			local dr, df = r - c.r, f - c.f
			local distance = math.sqrt(dr * dr + df * df)
			if distance < c.rad then
				best = math.max(best, smooth(1 - distance / c.rad))
			end
		end
		result[kind] = best * storm.intensity
	end

	-- Gust front: a band along the leading edge of the footprint
	local d = footprint(r, f, storm.radius, stretch, info.power)
	if d > 0.01 then
		local band = smooth(1 - math.abs(d - info.ring) / info.gustWidth)
		local u = r / (storm.radius * stretch)
		local v = f / storm.radius
		local norm = math.sqrt(u * u + v * v)
		local ahead = if norm > 0.001 then math.clamp((v / norm + 0.25) / 0.75, 0, 1) else 0
		result.gust = band * ahead * storm.intensity
	end

	return result
end

-- Where a tornado drops from
function StormInfo.wallCenter(storm): Vector3
	local wall = StormInfo.layout(storm).wall
	return StormInfo.toWorld(storm, wall.r, wall.f)
end

-- The tornado, if there is one ("none", "forming", "mature" or "roping")
function StormInfo.tornado()
	return {
		phase = ReplicatedStorage:GetAttribute("TornadoPhase") or "none",
		position = Vector3.new(
			ReplicatedStorage:GetAttribute("TornadoX") or 0,
			0,
			ReplicatedStorage:GetAttribute("TornadoZ") or 0
		),
		strength = ReplicatedStorage:GetAttribute("TornadoStrength") or 0,
		rotation = ReplicatedStorage:GetAttribute("TornadoRotation") or 0,
	}
end

-- Radar reflectivity in dBZ at a spot, like a real weather radar would show (0 = nothing)
function StormInfo.reflectivity(position: Vector3, storm): number
	storm = storm or StormInfo.get()
	if storm.intensity <= 0.02 then
		return 0
	end

	local info = TYPES[storm.kind] or TYPES.supercell
	local forward, right = axes(storm)
	local offset = Vector3.new(position.X - storm.center.X, 0, position.Z - storm.center.Z)
	local d = footprint(offset:Dot(right), offset:Dot(forward), storm.radius, storm.stretch or 1, info.power)
	if d > 1.15 then
		return 0
	end

	local zones = StormInfo.zones(position, storm)

	-- Ragged texture that drifts slowly, measured from the storm's center so it travels with it
	local texture = math.noise(offset.X / 18, offset.Z / 18, os.clock() * 0.04)

	-- Broad area of steady rain, strongest in the middle
	local shield = smooth(1 - d / 0.95) * storm.intensity
	local dbz = shield * 32 + shield * texture * 10

	-- Heavy rain and hail cores
	if zones.rain > 0.02 then
		dbz = math.max(dbz, 22 + zones.rain * 33 + texture * 5 * zones.rain)
	end
	if zones.hail > 0.02 then
		dbz = math.max(dbz, 25 + zones.hail * 47 + texture * 6 * zones.hail)
	end

	-- Weak echo hole: the updraft lifts rain so fast that little falls out of it
	dbz -= zones.updraft * 30

	-- Tornado signature
	local tornado = StormInfo.tornado()
	local hook = math.max(tornado.strength, tornado.rotation)
	if hook > 0.05 then
		local rel = Vector3.new(position.X - tornado.position.X, 0, position.Z - tornado.position.Z) / TORNADO_UNIT
		local pr, pf = rel:Dot(right), rel:Dot(forward)

		-- Hook echo: an arc of rain curling around the rotation. It shows up before a tornado forms, and false alarms only get a weak one.
		local hookRadius = 0.22
		local dr, df = pr + hookRadius, pf
		local ring = math.sqrt(dr * dr + df * df)
		local angle = math.atan2(df, dr)
		if angle <= 0 then
			local band = smooth(1 - math.abs(ring - hookRadius) / 0.08)
			if band > 0.02 then
				local along = -angle / math.pi
				dbz = math.max(dbz, (36 + 20 * (1 - 0.4 * along)) * band * hook)
			end
		end

		-- Debris signature: only a real tornado on the ground lofts enough debris to show up
		if tornado.strength > 0.05 then
			local debris = rel.Magnitude
			if debris < 0.09 then
				dbz = math.max(dbz, 40 + 36 * smooth(1 - debris / 0.09) * tornado.strength)
			end
		end
	end

	-- Fine line along the gust front (brighter on squall lines)
	if zones.gust > 0.03 then
		dbz = math.max(dbz, 12 + zones.gust * 16 * info.gust)
	end

	return math.max(dbz, 0)
end

return StormInfo