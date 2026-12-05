local ReplicatedStorage = game:GetService("ReplicatedStorage")

local StormInfo = {}

-- Where each part of the storm sits, as a fraction of the storm radius.
-- "right" and "forward" are measured from the storm's center, relative to the way it's travelling.
StormInfo.ZONES = {
	updraft = { right = 0.28, forward = -0.30, radius = 0.20 },
	hail = { right = 0.14, forward = -0.08, radius = 0.24 },
	rain = { right = -0.18, forward = 0.20, radius = 0.38 },
}

local GUST_RING = 0.85 -- the gust front sits this far out, as a fraction of the radius
local GUST_WIDTH = 0.14 -- how thick the band is

-- Reads the current storm from values the server publishes
function StormInfo.get()
	return {
		phase = ReplicatedStorage:GetAttribute("StormPhase") or "calm",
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
		radius = ReplicatedStorage:GetAttribute("StormRadius") or 120,
		intensity = ReplicatedStorage:GetAttribute("StormIntensity") or 0,
	}
end

local function smooth(t: number): number
	t = math.clamp(t, 0, 1)
	return t * t * (3 - 2 * t)
end

-- How hard the storm hits a given spot: 0 = clear, 1 = dead center at full strength
function StormInfo.intensityAt(position: Vector3, storm)
	storm = storm or StormInfo.get()
	if storm.intensity <= 0 then
		return 0
	end

	local offset = Vector3.new(position.X - storm.center.X, 0, position.Z - storm.center.Z)
	return smooth(1 - offset.Magnitude / storm.radius) * storm.intensity
end

-- The storm's own axes: forward is the way it travels, right is to its right
local function axes(storm)
	local forward = Vector3.new(storm.direction.X, 0, storm.direction.Z)
	if forward.Magnitude > 0.001 then
		forward = forward.Unit
	else
		forward = Vector3.new(0, 0, -1)
	end
	return forward, forward:Cross(Vector3.yAxis)
end

-- World position of the middle of a zone ("rain", "hail" or "updraft")
function StormInfo.zoneCenter(name: string, storm): Vector3
	local zone = StormInfo.ZONES[name]
	local forward, right = axes(storm)
	return storm.center + right * (zone.right * storm.radius) + forward * (zone.forward * storm.radius)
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

	local forward, right = axes(storm)
	local offset = Vector3.new(position.X - storm.center.X, 0, position.Z - storm.center.Z)
	local f = offset:Dot(forward) / storm.radius
	local r = offset:Dot(right) / storm.radius

	for name, zone in StormInfo.ZONES do
		local distance = math.sqrt((r - zone.right) ^ 2 + (f - zone.forward) ^ 2)
		result[name] = smooth(1 - distance / zone.radius) * storm.intensity
	end

	-- Gust front: a band along the front half of the storm's edge
	local d = math.sqrt(r * r + f * f)
	if d > 0.01 then
		local band = smooth(1 - math.abs(d - GUST_RING) / GUST_WIDTH)
		local ahead = math.clamp((f / d + 0.25) / 0.75, 0, 1)
		result.gust = band * ahead * storm.intensity
	end

	return result
end

-- Base of the wall cloud, where a tornado drops from
function StormInfo.wallCenter(storm): Vector3
	local forward = axes(storm)
	return StormInfo.zoneCenter("updraft", storm) + forward * (0.12 * storm.radius)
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
	}
end

-- Radar reflectivity in dBZ at a spot, like a real weather radar would show (0 = nothing)
function StormInfo.reflectivity(position: Vector3, storm): number
	storm = storm or StormInfo.get()
	if storm.intensity <= 0.02 then
		return 0
	end

	local offset = Vector3.new(position.X - storm.center.X, 0, position.Z - storm.center.Z)
	local distance = offset.Magnitude / storm.radius
	if distance > 1.15 then
		return 0
	end

	local zones = StormInfo.zones(position, storm)

	-- Ragged texture that drifts slowly, measured from the storm's center so it travels with it
	local texture = math.noise(offset.X / 18, offset.Z / 18, os.clock() * 0.04)

	-- Broad area of steady rain, strongest in the middle
	local shield = smooth(1 - distance / 0.95) * storm.intensity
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
	if tornado.strength > 0.05 then
		local forward, right = axes(storm)
		local rel = Vector3.new(position.X - tornado.position.X, 0, position.Z - tornado.position.Z) / storm.radius
		local pr, pf = rel:Dot(right), rel:Dot(forward)

		-- Hook echo: an arc of rain curling from the tornado around behind it
		local hookRadius = 0.10
		local dr, df = pr + hookRadius, pf
		local ring = math.sqrt(dr * dr + df * df)
		local angle = math.atan2(df, dr)
		if angle <= 0 then
			local band = smooth(1 - math.abs(ring - hookRadius) / 0.05)
			if band > 0.02 then
				local along = -angle / math.pi
				dbz = math.max(dbz, (36 + 20 * (1 - 0.4 * along)) * band * tornado.strength)
			end
		end

		-- Debris signature: a small, extremely strong echo where the funnel is chewing up the ground
		local debris = rel.Magnitude
		if debris < 0.09 then
			dbz = math.max(dbz, 40 + 36 * smooth(1 - debris / 0.09) * tornado.strength)
		end
	end

	-- Fine line along the gust front
	if zones.gust > 0.03 then
		dbz = math.max(dbz, 12 + zones.gust * 16)
	end

	return math.max(dbz, 0)
end

return StormInfo