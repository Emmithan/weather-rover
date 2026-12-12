local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Climate = require(script.Parent.Climate)

local GlobalWind = {}

local TAU = math.pi * 2
local SEED = 5.17

-- A storm moves at its normal speed when the steering wind is this strong (m/s)
GlobalWind.REFERENCE_SPEED = 17

local COMPASS = { "N", "NE", "E", "SE", "S", "SW", "W", "NW" }

local function wrap(degrees: number): number
	return (degrees + 180) % 360 - 180
end

local function smooth(t: number): number
	t = math.clamp(t, 0, 1)
	return t * t * (3 - 2 * t)
end

-- The time the wind is worked out for. Everyone computes the same wind from the shared clock, so nothing is sent over
-- the network. For testing, set ReplicatedStorage's WindOffset attribute (seconds) to jump forward in the cycle.
function GlobalWind.now(): number
	return Climate.time() + (ReplicatedStorage:GetAttribute("WindOffset") or 0)
end

-- The direction the low-level wind blows toward, in degrees clockwise from north (it swings both ways over time)
function GlobalWind.bearing(t: number?): number
	t = t or GlobalWind.now()
	local b = 55
		+ 55 * math.sin(t * TAU / 2400 + 0.7)
		+ 22 * math.sin(t * TAU / 760 + 2.1)
		+ 16 * math.noise(t * 0.0013, SEED, 3.3)
	return b % 360
end

-- How many degrees the wind turns clockwise between the ground and 6 km (more turning means more helicity)
function GlobalWind.veer(t: number?): number
	t = t or GlobalWind.now()
	return 45 + 40 * (0.5 + 0.5 * math.sin(t * TAU / 1900 + 0.4))
end

-- The average wind speed through the lowest 6 km, in m/s
function GlobalWind.speed(t: number?): number
	t = t or GlobalWind.now()
	local s = 17
		+ 6 * math.sin(t * TAU / 1500 + 1.3)
		+ 3 * math.sin(t * TAU / 540 + 0.2)
		+ 4 * math.noise(t * 0.0011, SEED, 8.8)
	return math.clamp(s, 9, 29)
end

-- Storms speed up and slow down with the wind (1 = normal)
function GlobalWind.factor(t: number?): number
	return GlobalWind.speed(t) / GlobalWind.REFERENCE_SPEED
end

-- The direction the 0-6 km average wind blows toward: this is what steers storms
function GlobalWind.steeringBearing(t: number?): number
	t = t or GlobalWind.now()
	return (GlobalWind.bearing(t) + 0.19 * GlobalWind.veer(t)) % 360
end

-- The steering wind as a unit vector in world space (x is east, z is south)
function GlobalWind.direction(t: number?): Vector3
	local b = math.rad(GlobalWind.steeringBearing(t))
	return Vector3.new(math.sin(b), 0, -math.cos(b))
end

-- The wind at a height above the ground (meters), as (east, north) components in m/s.
-- It gets stronger with height, turns clockwise with height, has a jet near 1 km on most nights, and another at 10 km.
function GlobalWind.profile(h: number, t: number?, clock: number?): (number, number)
	t = t or GlobalWind.now()
	clock = clock or Lighting.ClockTime
	local sun = math.clamp(math.sin((clock - 6) / 12 * math.pi), 0, 1)

	local S = GlobalWind.speed(t)
	local shape = (0.25 + 0.95 * (1 - math.exp(-h / 2600))) / 0.829
	local speed = S * shape

	local jet = math.clamp(0.5 + math.noise(t * 0.0015 + 0.37, SEED + 2.2) * 1.4, 0, 1)
	speed += (1 - sun) * (0.3 + 0.7 * jet) * 11 * math.exp(-((h - 900) / 420) ^ 2) * (S / 17)
	speed += 0.35 * S * math.exp(-((h - 10500) / 1700) ^ 2)

	local turn = GlobalWind.veer(t) * (math.clamp(h / 6000, 0, 1.25) ^ 0.85 - 0.35)
	local bearing = math.rad(GlobalWind.bearing(t) + turn)
	return speed * math.sin(bearing), speed * math.cos(bearing)
end

-- A summary for readouts: the steering direction, its compass point, its speed in mph, and how fast it's turning
function GlobalWind.describe(t: number?)
	t = t or GlobalWind.now()
	local b = GlobalWind.steeringBearing(t)
	return {
		bearing = b,
		name = COMPASS[math.floor(b / 45 + 0.5) % 8 + 1],
		mph = GlobalWind.speed(t) * 2.23694,
		shift = wrap(GlobalWind.steeringBearing(t + 120) - b) / 2, -- degrees per minute (positive turns clockwise)
	}
end

return GlobalWind