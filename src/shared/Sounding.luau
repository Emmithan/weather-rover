local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Climate = require(script.Parent.Climate)
local StormInfo = require(script.Parent.StormInfo)
local Weather = require(script.Parent.Weather)

local Sounding = {}

Sounding.TOP = 620 -- how high a balloon climbs above its station, in studs
Sounding.RISE = 16 -- studs per second
Sounding.STEP = 20 -- one observation every this many studs of height

-- The free atmosphere above the ground
local LAPSE = 0.034 -- degrees C lost per stud of height (gentler than the ground's terrain lapse rate)
local INVERSION_MAX = 5.5 -- warming near the ground on a clear night, in degrees C
local INVERSION_STEP = 0.3 -- warming of at least this much between observations counts as an inversion
local SCALE_HEIGHT = 2400 -- pressure falls to 1/e of its ground value over this many studs
local BASE_WIND = 8 -- mph at the ground, in settled weather
local WIND_PER_STUD = 0.045 -- extra mph per stud of height
local JET_MAX = 18 -- strongest extra wind in a low-level jet, in mph (it comes and goes with the day)
local JET_HEIGHT = 430 -- where a jet sits above the ground
local SEVERE_CLOUD = { 240, 380 } -- absolute heights of a severe storm's cloud layer
local SHOWER_CLOUD = { 190, 235 } -- ...and of a shower's

local TYPES = StormInfo.TYPES
local COMPASS = { "N", "NE", "E", "SE", "S", "SW", "W", "NW" }

local function smooth(t: number): number
	t = math.clamp(t, 0, 1)
	return t * t * (3 - 2 * t)
end

-- A compass point for a heading in degrees (0 = north)
function Sounding.compass(degrees: number): string
	return COMPASS[math.floor((degrees % 360) / 45 + 0.5) % 8 + 1]
end

-- The atmosphere at a point: temperature (C), pressure (hPa), wind (mph, and the direction it blows FROM),
-- humidity (%), and whether the point is inside a storm cloud. groundY is the ground height of the launch site.
function Sounding.sample(position: Vector3, groundY: number, clock: number)
	local h = math.max(position.Y - groundY, 0)
	local x, z = position.X, position.Z
	local sun = math.clamp(math.sin((clock - 6) / 12 * math.pi), 0, 1)

	-- Temperature: cooler with height, with warm air trapped near the ground on clear nights, and cold air in storms
	local severe = StormInfo.severeAt(position)
	local temp = Climate.temperatureAt(x, z, groundY, clock)
		- LAPSE * h
		+ INVERSION_MAX * (1 - sun) * smooth(1 - math.abs(h - 55) / 50)
		- 4 * severe * math.clamp(h / 300, 0, 1)

	-- Humidity: drier with height, until the balloon passes through a storm cloud
	local _, biome = Climate.ground(x, z)
	local info = Climate.INFO[biome]
	local humid = if info then info.humid else 0.2
	local wet = StormInfo.intensityAt(position, StormInfo.widen(StormInfo.get(), 1.4))
	local rh = 28 + 40 * humid + 24 * wet - 0.012 * h

	local cloud = false
	for _, s in StormInfo.list() do
		if s.intensity > 0.25 then
			local layer = if TYPES[s.kind].severe then SEVERE_CLOUD else SHOWER_CLOUD
			if position.Y >= layer[1] and position.Y <= layer[2] and StormInfo.intensityAt(position, s) > 0.2 then
				cloud = true
				break
			end
		end
	end
	if cloud then
		rh = 100
	end

	-- Pressure: lower under and near storms, and thinner with height
	local nearby = StormInfo.intensityAt(position, StormInfo.widen(StormInfo.get(), 3))
	local pressure = Weather.pressure(ReplicatedStorage:GetAttribute("StormBrewing") or 0, nearby) * math.exp(-h / SCALE_HEIGHT)

	-- Wind: stronger with height, an occasional low-level jet, and whatever the storms add (all in mph)
	local jet = JET_MAX * math.clamp(0.35 + math.noise(Climate.time() * 0.004 + 0.37, 7.9) * 1.4, 0, 1)
	local speed = BASE_WIND + WIND_PER_STUD * h + jet * smooth(1 - math.abs(h - JET_HEIGHT) / 110)
	local wind = Climate.WIND * speed + StormInfo.windAt(position)
	local travel = math.deg(math.atan2(wind.X, -wind.Z))

	return {
		h = h,
		t = temp,
		p = pressure,
		w = wind.Magnitude,
		d = (travel + 180) % 360, -- meteorologists name a wind by where it comes from
		rh = math.clamp(rh, 6, 100),
		cloud = cloud,
		storm = severe,
		hail = StormInfo.zones(position).hail,
		vx = wind.X,
		vz = wind.Z,
	}
end

-- Boils a list of observations down to what the balloon found
function Sounding.summarize(samples, top: number, complete: boolean, reason: string?)
	local n = #samples
	local first, last = samples[1], samples[n]
	local out = {
		top = last.h,
		fraction = math.clamp(last.h / top, 0, 1),
		surfaceTemp = first.t,
		topTemp = last.t,
		surfacePres = first.p,
		topPres = last.p,
		maxWind = 0,
		maxWindH = 0,
		maxWindDir = 0,
		inversion = false,
		inversionBase = nil,
		cloudBase = nil,
		cloudTop = nil,
		jet = false,
		shearFlag = false,
		storm = false,
		complete = complete,
		reason = reason,
	}

	local shear = 0
	for i = 1, n do
		local s = samples[i]
		if s.w > out.maxWind then
			out.maxWind, out.maxWindH, out.maxWindDir = s.w, s.h, s.d
		end
		if s.cloud then
			out.cloudBase = out.cloudBase or s.h
			out.cloudTop = s.h
		end
		if s.storm > 0.3 then
			out.storm = true
		end

		if i > 1 then
			local prev = samples[i - 1]
			if s.t - prev.t > INVERSION_STEP then
				out.inversion = true
				out.inversionBase = out.inversionBase or prev.h
			end
			shear = math.max(shear, math.sqrt((s.vx - prev.vx) ^ 2 + (s.vz - prev.vz) ^ 2))
		end
	end
	out.shearFlag = shear >= 10

	-- A jet: a wind maximum well above the winds below it and above it
	out.jet = out.maxWindH >= 150 and out.maxWindH <= top - 100 and out.maxWind - first.w >= 14 and out.maxWind - last.w >= 5
	return out
end

-- How much extra a balloon's sounding pays (1 = no bonus)
function Sounding.bonus(summary): number
	local bonus = 1 + 0.6 * summary.fraction
	if summary.inversion then
		bonus += 0.1
	end
	if summary.cloudBase then
		bonus += 0.15
	end
	if summary.jet or summary.shearFlag then
		bonus += 0.15
	end
	if summary.storm then
		bonus += 0.25
	end
	return math.floor(bonus * 100 + 0.5) / 100
end

-- A compact copy of the profile, for sending to the player (arrays, one entry per observation)
function Sounding.pack(samples)
	local out = { h = {}, t = {}, p = {}, w = {}, d = {}, rh = {} }
	for i, s in samples do
		out.h[i] = math.floor(s.h + 0.5)
		out.t[i] = math.floor(s.t * 10 + 0.5) / 10
		out.p[i] = math.floor(s.p * 10 + 0.5) / 10
		out.w[i] = math.floor(s.w * 10 + 0.5) / 10
		out.d[i] = math.floor(s.d + 0.5)
		out.rh[i] = math.floor(s.rh + 0.5)
	end
	return out
end

return Sounding