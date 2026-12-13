local GlobalWind = require(script.Parent.GlobalWind)

local Fronts = {}

-- Boundaries are worked out from the shared clock, so the server and every player agree without sending anything.
-- Each one sweeps across the map once: period is the time between starts, life is how long one lasts, and span is how far
-- from the middle of the map it starts and ends.
local KINDS = {
	cold = { name = "COLD FRONT", period = 1400, life = 1800, span = 2700, seed = 11.3 },
	dry = { name = "DRYLINE", period = 1900, life = 2600, span = 1900, seed = 27.9 },
}
Fronts.KINDS = KINDS

local function smooth(t: number): number
	t = math.clamp(t, 0, 1)
	return t * t * (3 - 2 * t)
end

-- One boundary at time t (nil if number k isn't alive then).
-- normal is the direction it travels, and tangent runs along the line. A point's distance ahead of the boundary
-- is x * normal.X + z * normal.Z - d (negative means it has already passed).
local function build(kind: string, k: number, t: number)
	local def = KINDS[kind]
	local age = t - k * def.period
	if age < 0 or age > def.life then
		return nil
	end

	local steer = GlobalWind.steeringBearing(k * def.period + def.life / 2)
	local jitter = math.noise(k * 0.731 + 0.2, def.seed, 1.9) * 100
	-- A cold front travels roughly with the steering flow, and a dryline pushes in from the side
	local bearing = if kind == "cold" then steer + jitter else steer - 85 + jitter * 0.5
	local rad = math.rad(bearing)
	local normal = Vector3.new(math.sin(rad), 0, -math.cos(rad))

	return {
		id = kind .. k,
		kind = kind,
		k = k,
		name = def.name,
		normal = normal,
		tangent = Vector3.new(-normal.Z, 0, normal.X),
		bearing = bearing % 360,
		speed = 2 * def.span / def.life,
		d = -def.span + 2 * def.span * age / def.life,
		fade = smooth(age / 150) * smooth((def.life - age) / 250),
		strength = math.clamp(0.75 + 0.5 * math.noise(k * 0.37 + 5.1, def.seed, 4.4), 0.5, 1),
	}
end

local cached, cachedAt = nil, -1

-- Every boundary that exists right now (the list is reused for a fraction of a second when you don't ask for a particular time)
function Fronts.list(t: number?)
	local now = os.clock()
	if not t and cached and now - cachedAt < 0.2 then
		return cached
	end

	local at = t or GlobalWind.now()
	local out = {}
	for kind, def in KINDS do
		local k0 = math.floor(at / def.period)
		for k = k0 - 1, k0 do
			local front = build(kind, k, at)
			if front then
				table.insert(out, front)
			end
		end
	end

	if not t then
		cached, cachedAt = out, now
	end
	return out
end

function Fronts.find(kind: string, k: number, t: number?)
	return build(kind, k, t or GlobalWind.now())
end

function Fronts.signed(front, x: number, z: number): number
	return x * front.normal.X + z * front.normal.Z - front.d
end

-- What the boundaries do to the air over a spot:
-- temp (C), moist and instab (added to the 0-1 scales), capCut (0-0.9: how much of the warm lid is removed),
-- turn (degrees the low-level wind is turned clockwise) and boost (a multiplier on the low-level wind)
function Fronts.effects(x: number, z: number, t: number?)
	local out = { temp = 0, moist = 0, instab = 0, capCut = 0, turn = 0, boost = 1 }

	for _, f in Fronts.list(t) do
		local s = Fronts.signed(f, x, z)
		local w = f.fade * f.strength

		if f.kind == "cold" then
			local behind = smooth(-s / 300) -- 1 well behind the front
			local ahead = if s > 0 then smooth(1 - s / 700) else 0 -- the warm air just ahead of it
			local conv = math.exp(-((s - 60) / 160) ^ 2) -- lift along the leading edge
			out.temp += w * (-8 * behind + 2.5 * ahead)
			out.moist += w * (-0.35 * behind + 0.15 * ahead)
			out.instab += w * (-0.4 * behind + 0.2 * ahead + 0.15 * conv)
			out.capCut = math.max(out.capCut, 0.8 * conv * w)
			out.turn += w * 55 * behind
			out.boost *= (1 + 0.35 * w * behind) * (1 + 0.45 * w * conv) -- a surge as the front goes through
		else
			-- Ahead of a dryline is the moist side
			local dry = smooth(-s / 220)
			local wet = if s > 0 then smooth(s / 500) else 0
			local conv = math.exp(-((s - 40) / 130) ^ 2)
			out.temp += w * 3 * dry
			out.moist += w * (-0.55 * dry + 0.2 * wet)
			out.instab += w * (0.3 * conv + 0.12 * wet)
			out.capCut = math.max(out.capCut, 0.75 * conv * w)
			out.turn -= w * 35 * dry
			out.boost *= 1 + 0.1 * w * dry
		end
	end

	out.capCut = math.clamp(out.capCut, 0, 0.9)
	return out
end

-- Surface pressure change in hPa: a trough ahead of a cold front, a ridge behind it, and a dip along a dryline
function Fronts.pressureOffset(x: number, z: number, t: number?): number
	local out = 0
	for _, f in Fronts.list(t) do
		local s = Fronts.signed(f, x, z)
		local w = f.fade * f.strength
		if f.kind == "cold" then
			local trough = math.exp(-((s - 250) / 320) ^ 2)
			local ridge = smooth(-s / 350) * (1 - smooth((-s - 700) / 1200))
			out += w * (-3.5 * trough + 4.5 * ridge)
		else
			out += w * -2.5 * math.exp(-((s - 40) / 220) ^ 2)
		end
	end
	return out
end

-- 0 to 1: how close a spot is to a boundary's leading edge
function Fronts.proximity(x: number, z: number, t: number?): number
	local best = 0
	for _, f in Fronts.list(t) do
		local s = Fronts.signed(f, x, z)
		best = math.max(best, f.fade * f.strength * math.exp(-((s - 40) / 220) ^ 2))
	end
	return best
end

local GlobalWind = require(script.Parent.GlobalWind)

-- The wind near the ground at a spot: the global flow, turned and strengthened by any front
function Fronts.surfaceWind(x: number, z: number, t: number?): Vector3
	local east, north = GlobalWind.profile(10, t)
	local fx = Fronts.effects(x, z, t)
	local turn = math.rad(fx.turn)
	local e = (east * math.cos(turn) + north * math.sin(turn)) * fx.boost
	local n = (-east * math.sin(turn) + north * math.cos(turn)) * fx.boost
	return Vector3.new(e, 0, -n)
end

return Fronts