local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local EFScale = require(script.Parent.EFScale)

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

-- How far a spot is from the middle of the footprint, where 1 is the edge.
-- power 2 makes an oval, and higher powers make a rounded rectangle.
local function footprint(r: number, f: number, radius: number, stretch: number, power: number): number
	local u = math.abs(r) / (radius * stretch)
	local v = math.abs(f) / radius
	return (u ^ power + v ^ power) ^ (1 / power)
end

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
		updraft = {},
		hail = {},
		rain = {},
		towers = {},
		shelf = {},
		anvil = {},
		wall = { r = 0, f = 0, cloud = false },
	}
end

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

-- A random spot inside an oval footprint, in the storm's own frame
local function scatter(rng: Random, R: number, S: number, power: number, reach: number): (number, number)
	for _ = 1, 20 do
		local r = rng:NextNumber(-1, 1) * R * S * reach
		local f = rng:NextNumber(-1, 1) * R * reach
		if footprint(r, f, R, S, power) <= reach then
			return r, f
		end
	end
	return 0, 0
end

-- Layouts: every position is in studs from the storm's center ("r" to its right, "f" along its path)

local function buildSupercell(rng: Random, R: number, S: number)
	local layout = newLayout()
	local mirror = 1 -- every supercell is a right-mover, so every one rotates counterclockwise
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

	local rainSpacing = R * 0.75
	local rainCount = math.max(math.floor(1.8 * L / rainSpacing), 3)
	for i = 0, rainCount do
		local r = (-0.9 + 1.8 * i / rainCount) * L
		table.insert(layout.rain, comp(r, front(r) - 0.5 * R, R * rng:NextNumber(0.42, 0.55), rng:NextNumber() < 0.65))
	end

	for _ = 1, rng:NextInteger(2, 4) do
		local r = rng:NextNumber(-0.7, 0.7) * L
		table.insert(layout.hail, comp(r, front(r) - 0.5 * R, R * rng:NextNumber(0.24, 0.32)))
	end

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

	local shelfCount = math.clamp(math.floor(1.9 * L / (R * 0.75)), 8, 22)
	for i = 0, shelfCount - 1 do
		local r = (-0.95 + 1.9 * i / (shelfCount - 1)) * L
		local slope = (front(r + 2) - front(r - 2)) / 4
		table.insert(layout.shelf, { r = r, f = front(r) + 0.02 * R, yaw = math.atan2(slope, 1), len = R * 0.9 })
	end

	local anvilCount = math.clamp(math.floor(1.8 * L / (R * 0.9)), 6, 14)
	for i = 0, anvilCount - 1 do
		local r = (-0.9 + 1.8 * i / (anvilCount - 1)) * L
		table.insert(layout.anvil, { r = r, f = front(r) + R * rng:NextNumber(0.1, 0.5), w = R * rng:NextNumber(0.7, 1.0) })
	end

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
			r, f = rng:NextNumber(-0.1, 0.1) * R * S, rng:NextNumber(-0.1, 0.1) * R
			rad = R * rng:NextNumber(0.22, 0.28)
			main = { r = r, f = f }
		else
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

-- A broad blanket of rain: steady rain everywhere, with heavy rain cells scattered through it
local function buildShower(rng: Random, R: number, S: number, thunder: boolean)
	local layout = newLayout()

	local cells = math.min(rng:NextInteger(2, 4) + math.floor(R * S / 300), 9)
	for _ = 1, cells do
		local r, f = scatter(rng, R, S, 2.2, 0.7)
		table.insert(layout.rain, comp(r, f, R * rng:NextNumber(0.13, 0.24), true))
	end

	-- Thundery showers get low, lumpy towers over the heaviest rain (no anvil, and never any lightning)
	if thunder then
		for _, core in layout.rain do
			if rng:NextNumber() < 0.7 then
				table.insert(layout.towers, {
					r = core.r,
					f = core.f,
					rad = core.rad * 0.7,
					levels = rng:NextInteger(2, 3),
					height = rng:NextNumber(55, 100),
					lean = 0,
					dome = false,
				})
			end
		end
	end
	return layout
end

-- The kinds of storm. Tweak these numbers to change how often each appears and how it behaves.
-- group: "severe" storms and "shower" blankets spawn on separate timers (see Storm.luau)
-- severity: how strongly the storm counts for fog, darkness, pressure and sound (showers count about half)
-- edge: how soft the footprint's edge is (1 = fades from the middle, lower = a flatter blanket)
StormInfo.TYPES = {
	supercell = {
		name = "Supercell",
		group = "severe",
		weight = 35,
		severe = true,
		severity = 1,
		lightning = true,
		thunder = true,
		wind = 1,
		power = 2,
		size = { 220, 340 },
		stretch = { 1.0, 1.25 },
		speed = 5,
		timing = { 60, 420, 90 },
		tornado = 0.6,
		strikes = 1.0,
		gust = 1.0,
		ring = 0.85,
		gustWidth = 0.14,
		edge = 1,
		rainDbz = 55,
		shield = 32,
		build = buildSupercell,
	},
	squall = {
		name = "Squall line",
		group = "severe",
		weight = 30,
		severe = true,
		severity = 1,
		lightning = true,
		thunder = true,
		wind = 1,
		power = 3.5,
		size = { 140, 180 },
		stretch = { 3.0, 4.5 },
		speed = 7,
		timing = { 45, 420, 90 },
		tornado = 0.08,
		strikes = 0.9,
		gust = 1.8,
		ring = 0.85,
		gustWidth = 0.18,
		edge = 1,
		rainDbz = 55,
		shield = 32,
		build = buildSquall,
	},
	multicell = {
		name = "Multicell cluster",
		group = "severe",
		weight = 20,
		severe = true,
		severity = 1,
		lightning = true,
		thunder = true,
		wind = 1,
		power = 2.4,
		size = { 260, 380 },
		stretch = { 1.0, 1.3 },
		speed = 4,
		timing = { 70, 400, 90 },
		tornado = 0.05,
		strikes = 0.8,
		gust = 1.0,
		ring = 0.85,
		gustWidth = 0.14,
		edge = 1,
		rainDbz = 55,
		shield = 32,
		build = buildMulticell,
	},
	pulse = {
		name = "Pulse storm",
		group = "severe",
		weight = 15,
		severe = true,
		severity = 1,
		lightning = true,
		thunder = true,
		wind = 1,
		power = 2,
		size = { 150, 220 },
		stretch = { 1.0, 1.0 },
		speed = 5,
		timing = { 35, 150, 50 },
		tornado = 0,
		strikes = 0.45,
		gust = 1.3,
		ring = 0.85,
		gustWidth = 0.14,
		edge = 1,
		rainDbz = 55,
		shield = 32,
		build = buildPulse,
	},
	shower = {
		name = "Rain showers",
		group = "shower",
		weight = 60,
		severe = false,
		severity = 0.5,
		lightning = false,
		thunder = false,
		wind = 0.12,
		power = 2.2,
		size = { 250, 750 },
		stretch = { 1.5, 2.5 },
		maxLength = 1500, -- longest a shower can be from its center to its end, in studs
		speed = 3,
		timing = { 90, 420, 120 },
		tornado = 0,
		strikes = 1,
		gust = 0,
		ring = 0.85,
		gustWidth = 0.14,
		edge = 0.5,
		rainDbz = 47,
		shield = 27,
		build = function(rng: Random, R: number, S: number)
			return buildShower(rng, R, S, false)
		end,
	},
	thundershower = {
		name = "Thundery showers",
		group = "shower",
		weight = 40,
		severe = false,
		severity = 0.55,
		lightning = false,
		thunder = true,
		wind = 0.2,
		power = 2.2,
		size = { 250, 750 },
		stretch = { 1.5, 2.5 },
		maxLength = 1500, -- longest a shower can be from its center to its end, in studs
		speed = 3,
		timing = { 90, 360, 120 },
		tornado = 0,
		strikes = 1,
		gust = 0,
		ring = 0.85,
		gustWidth = 0.14,
		edge = 0.5,
		rainDbz = 50,
		shield = 30,
		build = function(rng: Random, R: number, S: number)
			return buildShower(rng, R, S, true)
		end,
	},
}

local TYPES = StormInfo.TYPES
local ZONE_KINDS = { "updraft", "hail", "rain" }

-- What the sky looks like when there are no storms at all
local CALM = {
	id = 0,
	phase = "calm",
	kind = "supercell",
	seed = 1,
	center = Vector3.zero,
	direction = Vector3.new(0, 0, -1),
	radius = 240,
	stretch = 1,
	intensity = 0,
	rotation = 0,
	rotPos = Vector3.zero,
	tornadoStrength = 0,
}

-- The storms in the world, as the server published them (decoded once per change)
local cache = { text = nil, list = {}, byId = {} }

function StormInfo.list()
	local text = ReplicatedStorage:GetAttribute("Storms") or ""
	if text ~= cache.text then
		cache.text = text
		cache.list, cache.byId = {}, {}

		if text ~= "" then
			local ok, decoded = pcall(function()
				return HttpService:JSONDecode(text)
			end)
			if ok and type(decoded) == "table" then
				for _, d in decoded do
					if TYPES[d.k] then
						local storm = {
							id = d.id,
							kind = d.k,
							seed = d.sd,
							phase = d.p,
							center = Vector3.new(d.x, 0, d.z),
							direction = Vector3.new(d.dx, 0, d.dz),
							radius = d.r,
							stretch = d.s,
							intensity = d.i,
							rotation = d.ro or 0,
							rotPos = Vector3.new(d.rx or 0, 0, d.rz or 0),
							tornadoStrength = d.ts or 0,
							ef = d.ef,
						}
						table.insert(cache.list, storm)
						cache.byId[storm.id] = storm
					end
				end
			end
		end
	end
	return cache.list
end

function StormInfo.find(id: number)
	StormInfo.list()
	return cache.byId[id]
end

-- A single storm, whether you hand over one storm or the combined view
local function one(storm)
	if storm.all then
		return storm.primary
	end
	return storm
end

-- A copy of a storm with a bigger (or smaller) footprint, for things that react before it arrives
local function widened(storm, factor: number)
	if factor == 1 then
		return storm
	end
	local copy = table.clone(storm)
	copy.radius = storm.radius * factor
	return copy
end

function StormInfo.widen(storm, factor: number)
	local copy = table.clone(storm)
	copy.radius = storm.radius * factor
	if storm.all then
		copy.factor = storm.factor * factor
	end
	return copy
end

-- Raw strength of one storm at a spot (0 to 1)
local function intensityOf(position: Vector3, storm): number
	if storm.intensity <= 0 then
		return 0
	end
	local info = TYPES[storm.kind] or TYPES.supercell
	local forward, right = axes(storm)
	local offset = Vector3.new(position.X - storm.center.X, 0, position.Z - storm.center.Z)
	local d = footprint(offset:Dot(right), offset:Dot(forward), storm.radius, storm.stretch or 1, info.power)
	return smooth((1 - d) / (info.edge or 1)) * storm.intensity
end

-- Rough distance in studs to the edge of a storm (negative when you're inside it)
function StormInfo.edgeDistance(position: Vector3, storm): number
	storm = one(storm)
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

-- The storm that matters most to whoever's looking: severe storms win unless a shower is far closer
local function pickPrimary(list, position: Vector3?)
	local best, bestScore = nil, math.huge
	for _, s in list do
		if s.intensity > 0.02 then
			local severe = TYPES[s.kind].severe
			local score
			if position then
				score = StormInfo.edgeDistance(position, s) - (if severe then 1000 else 0)
			else
				score = -s.intensity * (if severe then 2 else 1)
			end
			if score < bestScore then
				best, bestScore = s, score
			end
		end
	end
	return best
end

local frame = { time = -1, text = nil, agg = nil }

-- The combined view of every storm. Its single-storm fields (center, direction, kind, ...) describe the most
-- relevant storm, and the position functions below look at all of them.
function StormInfo.get()
	local list = StormInfo.list()
	local now = os.clock()
	if frame.agg and frame.text == cache.text and now - frame.time < 0.02 then
		return frame.agg
	end

	local position = nil
	if RunService:IsClient() then
		local camera = workspace.CurrentCamera
		if camera then
			position = camera.CFrame.Position
		end
	end

	local primary = pickPrimary(list, position)
	local p = primary or CALM
	frame.agg = {
		all = true,
		list = list,
		primary = p,
		factor = 1,
		active = primary ~= nil,
		id = p.id,
		phase = p.phase,
		kind = p.kind,
		seed = p.seed,
		center = p.center,
		direction = p.direction,
		radius = p.radius,
		stretch = p.stretch,
		intensity = p.intensity,
		rotation = p.rotation,
		rotPos = p.rotPos,
		tornadoStrength = p.tornadoStrength,
	}
	frame.time, frame.text = now, cache.text
	return frame.agg
end

-- How hard the weather hits a spot: 0 = clear, 1 = dead center of a full-strength severe storm.
-- With no storm given this combines all of them, and showers count at their own (lower) severity.
function StormInfo.intensityAt(position: Vector3, storm)
	storm = storm or StormInfo.get()
	if not storm.all then
		return intensityOf(position, storm)
	end

	local best = 0
	for _, s in storm.list do
		if s.intensity > 0 then
			local value = intensityOf(position, widened(s, storm.factor)) * (TYPES[s.kind].severity or 1)
			if value > best then
				best = value
			end
		end
	end
	return best
end

-- The same, but only for severe storms and at full strength (used for damage and wind)
function StormInfo.severeAt(position: Vector3, factor: number?): number
	local best = 0
	for _, s in StormInfo.list() do
		if s.intensity > 0 and TYPES[s.kind].severe then
			best = math.max(best, intensityOf(position, widened(s, factor or 1)))
		end
	end
	return best
end

-- How strongly thunder-making storms are around a spot. quietOnly counts only those with no lightning (thundery showers).
function StormInfo.thunderAt(position: Vector3, factor: number?, quietOnly: boolean?): number
	local best = 0
	for _, s in StormInfo.list() do
		local info = TYPES[s.kind]
		if s.intensity > 0 and info.thunder and not (quietOnly and info.lightning) then
			best = math.max(best, intensityOf(position, widened(s, factor or 1)))
		end
	end
	return best
end

-- The layout is worked out from the storm's seed, so the server and every player agree on it
local layouts = {}
local layoutCount = 0

function StormInfo.layout(storm)
	storm = one(storm)
	local kind = if TYPES[storm.kind] then storm.kind else "supercell"
	local key = string.format("%s:%d:%.1f:%.2f", kind, storm.seed or 1, storm.radius, storm.stretch or 1)

	local layout = layouts[key]
	if not layout then
		layout = TYPES[kind].build(Random.new(storm.seed or 1), storm.radius, storm.stretch or 1)
		layouts[key] = layout
		layoutCount += 1
		if layoutCount > 24 then
			layouts = { [key] = layout }
			layoutCount = 1
		end
	end
	return layout
end

-- World position of a spot given in a storm's own frame
function StormInfo.toWorld(storm, r: number, f: number): Vector3
	storm = one(storm)
	local forward, right = axes(storm)
	return storm.center + right * r + forward * f
end

-- A random spot inside a storm, in its own frame (reach 1 is the very edge)
function StormInfo.randomPoint(storm, rng: Random, reach: number?): (number, number)
	storm = one(storm)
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
	storm = one(storm)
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
	storm = one(storm)
	local first = StormInfo.layout(storm)[name][1]
	if not first then
		return storm.center
	end
	return StormInfo.toWorld(storm, first.r, first.f)
end

-- Where a tornado drops from
function StormInfo.wallCenter(storm): Vector3
	storm = one(storm)
	local wall = StormInfo.layout(storm).wall
	return StormInfo.toWorld(storm, wall.r, wall.f)
end

-- The wall cloud lowers as the storm's rotation builds: a little as the mesocyclone forms, then all the way as a tornado nears.
-- 0 = not lowered, 1 = fully lowered. Only storms with a wall cloud (supercells) lower one.
StormInfo.WALL_HEIGHT = 210 -- height of the wall cloud's base when it isn't lowered
StormInfo.WALL_DROP = 70 -- how far it comes down at full strength

function StormInfo.wallDrop(storm): number
	storm = one(storm)
	if not StormInfo.layout(storm).wall.cloud then
		return 0
	end

	local meso = 0.3 * smooth(((storm.intensity or 0) - 0.5) / 0.4)
	return math.clamp(math.max(meso, storm.rotation or 0, storm.tornadoStrength or 0), 0, 1)
end

-- How far the wall cloud has come down right now, in studs. Stronger tornadoes lower it further.
function StormInfo.wallDropHeight(storm): number
	storm = one(storm)
	local power = EFScale.get(storm.ef or 1).power -- a storm with no tornado lowers like an EF1
	return StormInfo.WALL_DROP * (0.75 + 0.25 * power) * StormInfo.wallDrop(storm)
end

-- Height of the base of the wall cloud, where a funnel hangs from
function StormInfo.wallHeight(storm): number
	return StormInfo.WALL_HEIGHT - StormInfo.wallDropHeight(storm)
end

-- Every part of one storm at a spot (rain, hail, updraft, gust and overall)
local function zonesOf(position: Vector3, storm)
	local result = { rain = 0, hail = 0, updraft = 0, gust = 0, overall = 0 }
	if storm.intensity <= 0 then
		return result
	end

	local info = TYPES[storm.kind] or TYPES.supercell
	local stretch = storm.stretch or 1
	local forward, right = axes(storm)
	local offset = Vector3.new(position.X - storm.center.X, 0, position.Z - storm.center.Z)
	local r, f = offset:Dot(right), offset:Dot(forward)
	local d = footprint(r, f, storm.radius, stretch, info.power)
	if d > 1.15 then
		return result
	end

	result.overall = smooth((1 - d) / (info.edge or 1)) * storm.intensity

	local layout = StormInfo.layout(storm)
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

	-- Gust front: a band along the leading edge of the footprint (showers don't have one)
	if (info.gust or 0) > 0 and d > 0.01 then
		local band = smooth(1 - math.abs(d - info.ring) / info.gustWidth)
		local u = r / (storm.radius * stretch)
		local v = f / storm.radius
		local norm = math.sqrt(u * u + v * v)
		local ahead = if norm > 0.001 then math.clamp((v / norm + 0.25) / 0.75, 0, 1) else 0
		result.gust = band * ahead * storm.intensity
	end

	return result
end

-- How strongly each part of the weather affects a spot (0 to 1 each). With no storm given, the strongest of
-- each kind across all storms. "overall" counts showers at their own severity; rain cores count in full.
function StormInfo.zones(position: Vector3, storm)
	storm = storm or StormInfo.get()
	if not storm.all then
		return zonesOf(position, storm)
	end

	local result = { rain = 0, hail = 0, updraft = 0, gust = 0, overall = 0 }
	for _, s in storm.list do
		if s.intensity > 0 then
			local z = zonesOf(position, s)
			result.rain = math.max(result.rain, z.rain)
			result.hail = math.max(result.hail, z.hail)
			result.updraft = math.max(result.updraft, z.updraft)
			result.gust = math.max(result.gust, z.gust)
			result.overall = math.max(result.overall, intensityOf(position, widened(s, storm.factor)) * (TYPES[s.kind].severity or 1))
		end
	end
	return result
end

-- The wind field the Doppler radar sees. Speeds are in mph, and the vector is (x = east, z = south).
local WIND_BACKGROUND = 30 -- the steady wind inside a storm, blowing the way it travels
local GUST_MPH = 40 -- how hard a gust front surges (squall lines multiply this)
local MESO_MPH = 55 -- peak rotation speed of a supercell's mesocyclone
local MESO_CORE = 0.5 -- where that rotation peaks, as a fraction of the updraft's radius
local RADAR_MIN_CORE = 16 -- a tornado's vortex shows at least this wide on radar, however slim it is on the ground

-- A rotating wind field around a point. It peaks at core studs from the middle, and fades beyond reach * core.
-- It turns clockwise seen from above, the same way the funnel does.
local function vortex(offset: Vector3, core: number, peak: number, reach: number): Vector3
	local d = offset.Magnitude
	if d < 0.5 or d > core * reach then
		return Vector3.zero
	end
	local profile = if d <= core then d / core else (core / d) ^ 0.9
	local fade = smooth((1 - d / (core * reach)) * 4)
	return Vector3.new(offset.Z, 0, -offset.X) / d * peak * profile * fade
end

-- The wind one storm puts at a spot. srm leaves out the storm's own steering wind (storm-relative view).
local function windOf(position: Vector3, s, srm: any): Vector3
	if s.intensity <= 0.02 then
		return Vector3.zero
	end

	local info = TYPES[s.kind] or TYPES.supercell
	local forward = axes(s)
	local wind = Vector3.zero

	local overall = if srm == "rot" then 0 else intensityOf(position, s)
	if overall > 0 then
		if not srm then
			wind += forward * WIND_BACKGROUND * (info.wind or 1) * overall
		end
		if (info.gust or 0) > 0 then
			wind += forward * GUST_MPH * info.gust * zonesOf(position, s).gust
		end
	end

	-- A supercell's mesocyclone: broad rotation around its updraft
	if info.severe then
		for _, c in StormInfo.layout(s).updraft do
			local center = StormInfo.toWorld(s, c.r, c.f)
			local offset = Vector3.new(position.X - center.X, 0, position.Z - center.Z)
			local scale = 0.8 + 0.2 * EFScale.get(s.ef or 1).power -- a stronger tornado means a stronger mesocyclone
			wind += vortex(offset, c.rad * MESO_CORE, MESO_MPH * scale * s.intensity * (0.7 + 0.3 * (s.rotation or 0)), 4)
		end
	end

	-- The tornado, or the rotation that comes before one (and the weaker rotation of a false alarm)
	local strength = s.tornadoStrength or 0
	local rotation = s.rotation or 0
	if math.max(strength, rotation) > 0.05 and s.rotPos then
		local ef = EFScale.get(s.ef or 0)
		local peak = 50 * rotation
		if strength > 0.05 then
			peak = math.max(peak, (ef.lo + ef.hi) / 2 * strength ^ 0.8)
		end
		local core = math.max(ef.radius * 1.3, RADAR_MIN_CORE)
		wind += vortex(Vector3.new(position.X - s.rotPos.X, 0, position.Z - s.rotPos.Z), core, peak, 8)
	end

	return wind
end

-- The wind at a spot, in mph. With no storm given, every storm on the map adds its own.
function StormInfo.windAt(position: Vector3, storm, srm: boolean?): Vector3
	storm = storm or StormInfo.get()
	if not storm.all then
		return windOf(position, storm, srm)
	end

	local total = Vector3.zero
	for _, s in storm.list do
		total += windOf(position, s, srm)
	end
	return total
end

-- Only the rotating part of the wind (a mesocyclone's and a tornado's). The detection scan looks at this,
-- because real mesocyclone detection filters out straight-line wind too.
function StormInfo.rotationWindAt(position: Vector3, s): Vector3
	return windOf(position, s, "rot")
end

-- The tornado being shown right now (the one on the ground, or the strongest rotation)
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
		stormId = ReplicatedStorage:GetAttribute("TornadoStormId") or 0,
		ef = ReplicatedStorage:GetAttribute("TornadoEF") or 0,
	}
end

local function reflectivityOf(position: Vector3, storm): number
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

	local zones = zonesOf(position, storm)

	-- Ragged texture that drifts slowly, measured from the storm's center so it travels with it
	local texture = math.noise(offset.X / 18, offset.Z / 18, os.clock() * 0.04)

	-- Broad area of steady rain, strongest in the middle
	local shield = smooth((1 - d / 0.95) / (info.edge or 1)) * storm.intensity
	local dbz = shield * (info.shield or 32) + shield * texture * 10

	-- Heavy rain and hail cores
	if zones.rain > 0.02 then
		local peak = info.rainDbz or 55
		dbz = math.max(dbz, 22 + zones.rain * (peak - 22) + texture * 5 * zones.rain)
	end
	if zones.hail > 0.02 then
		dbz = math.max(dbz, 25 + zones.hail * 47 + texture * 6 * zones.hail)
	end

	-- Weak echo hole: the updraft lifts rain so fast that little falls out of it
	dbz -= zones.updraft * 30

	-- Rotation: a hook echo that builds before a tornado (false alarms only get a weak one), and debris once it's down
	local hook = math.max(storm.tornadoStrength or 0, storm.rotation or 0)
	if hook > 0.05 and storm.rotPos then
		local off = Vector3.new(position.X - storm.rotPos.X, 0, position.Z - storm.rotPos.Z)

		-- The hook wraps counterclockwise around the tornado. It leaves the rain core ahead and to the left,
		-- curls round behind the tornado, and ends to its right, so the tornado sits inside the curl.
		local hookR = math.max(storm.radius * 0.11, 26)
		local cr = off:Dot(right)
		local cf = off:Dot(forward) - hookR * 0.18 -- the curl is centered a little ahead of the tornado
		local theta = math.deg(math.atan2(cf, cr)) -- counterclockwise from the storm's right side
		local along = ((theta - 150) % 360) / 235 -- 0 where the hook joins the core, 1 at its tip

		if along <= 1 then
			local dist = math.sqrt(cr * cr + cf * cf)
			local radiusHere = hookR * (1.3 - 0.45 * along) -- spirals inward toward the tip
			local band = smooth(1 - math.abs(dist - radiusHere) / (hookR * 0.3))
			if band > 0.02 then
				local tipFade = smooth((1 - along) * 4)
				dbz = math.max(dbz, (34 + 24 * (1 - 0.55 * along)) * band * hook * tipFade)
			end
		end

		-- Debris signature: only a real tornado on the ground lofts enough debris to show up
		if (storm.tornadoStrength or 0) > 0.05 then
			local debris = off.Magnitude / (TORNADO_UNIT * EFScale.get(storm.ef or 0).radius / 9)
			if debris < 0.09 then
				dbz = math.max(dbz, 40 + 36 * smooth(1 - debris / 0.09) * storm.tornadoStrength)
			end
		end
	end

	-- Fine line along the gust front
	if zones.gust > 0.03 then
		dbz = math.max(dbz, 12 + zones.gust * 16 * info.gust)
	end

	return math.max(dbz, 0)
end

-- Radar reflectivity in dBZ at a spot (the strongest echo from any storm)
function StormInfo.reflectivity(position: Vector3, storm): number
	storm = storm or StormInfo.get()
	if not storm.all then
		return reflectivityOf(position, storm)
	end

	local best = 0
	for _, s in storm.list do
		best = math.max(best, reflectivityOf(position, s))
	end
	return best
end

return StormInfo