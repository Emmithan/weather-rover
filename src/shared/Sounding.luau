local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Atmosphere = require(script.Parent.Atmosphere)
local Climate = require(script.Parent.Climate)
local GlobalWind = require(script.Parent.GlobalWind)
local StormInfo = require(script.Parent.StormInfo)
local Weather = require(script.Parent.Weather)
local Fronts = require(script.Parent.Fronts)

local Sounding = {}

Sounding.TOP = 1200 -- how high a balloon climbs above its launch point, in studs (12 km)
Sounding.RISE = 28 -- studs per second
Sounding.STEP = 20 -- one observation every this many studs of height (200 m)
Sounding.M_PER_STUD = Atmosphere.M_PER_STUD

local M = Atmosphere.M_PER_STUD
local TYPES = StormInfo.TYPES

-- Normally a sounding reads the air as it is right now. A forecast shifts the clock ahead, and can leave the storms out.
local mode = { shift = 0, storms = true }

local function clockSeconds(): number
	return Climate.time() + mode.shift
end

local function windTime(): number
	return GlobalWind.now() + mode.shift
end

local COMPASS = { "N", "NE", "E", "SE", "S", "SW", "W", "NW" }

local SEED = 3.7
local MPS_TO_MPH = 2.23694
local INVERSION = 5.5 -- warming near the ground on a clear night, in degrees C
local INVERSION_STEP = 0.15 -- warming of at least this much between observations counts as an inversion
local SEVERE_CLOUD = { 240, 380 } -- absolute heights (studs) of a severe storm's cloud layer
local SHOWER_CLOUD = { 190, 235 } -- ...and of a shower's

local function smooth(t: number): number
	t = math.clamp(t, 0, 1)
	return t * t * (3 - 2 * t)
end

local function lerp(a: number, b: number, t: number): number
	return a + (b - a) * t
end

-- A compass point for a heading in degrees (0 = north)
function Sounding.compass(degrees: number): string
	return COMPASS[math.floor((degrees % 360) / 45 + 0.5) % 8 + 1]
end

-- The character of the air over a spot right now: how unstable and how moist it is, whether there's a cap, and so on.
-- It differs across the map and changes slowly through the day.
local function buildEnv(x: number, z: number, groundY: number, clock: number, rain: number)
	local time = clockSeconds()
	local sun = math.clamp(math.sin((clock - 6) / 12 * math.pi), 0, 1)
	local _, biome = Climate.ground(x, z)
	local info = Climate.INFO[biome]
	local humid = if info then info.humid else 0.2

	local air = math.noise(x / 1400 + 0.31, z / 1400 + 0.77, time * 0.0006 + SEED)
	local wetNoise = math.noise(x / 900 + 4.1, z / 900 + 9.3, time * 0.0009 + SEED + 11.7)
	local capNoise = math.noise(x / 1100 + 7.7, z / 1100 + 2.2, time * 0.0005 + SEED + 5.5)

	-- Fronts and drylines change the air near them
	local fr = Fronts.effects(x, z, if mode.shift == 0 then nil else windTime())

	local instab = math.clamp(0.4 + 0.3 * sun + 0.9 * air + fr.instab, 0, 1)
	local moist = math.clamp(0.25 + 0.55 * humid + 0.9 * wetNoise + 0.3 * rain + fr.moist, 0, 1)

	return {
		t0 = Climate.baseTemperatureAt(x, z, groundY, clock) + fr.temp,
		sun = sun,
		time = time,
		instab = instab,
		moist = moist,
		gLow = lerp(5.6, 8.6, instab), -- how fast the air cools with height below 3 km (degrees C per km)
		gMid = lerp(5.6, 7.4, instab), -- ...from 3 to 8 km
		dd0 = lerp(15, 2.5, moist), -- how far the dewpoint is below the temperature at the ground
		ddMid = lerp(27, 9, moist), -- ...and in the dry air of the middle levels
		dMin = lerp(4.5, 1.2, moist), -- ...and at the top of the moist boundary layer
		zbl = 600 + 1000 * sun, -- the depth of the mixed boundary layer, in meters
		cap = math.max(0, 2.4 + 4 * capNoise + 1.5 * (1 - sun) - sun) * (1 - fr.capCut), -- strength of the warm lid, in degrees C
		zc = 1500 + 1100 * (0.5 + capNoise), -- how high the lid sits, in meters
		turn = fr.turn,
		boost = fr.boost,
	}
end

-- Temperature (C) at a height above the ground (meters)
local function envT(env, h: number): number
	local km = h / 1000
	local drop
	if km <= 3 then
		drop = env.gLow * km
	elseif km <= 8 then
		drop = env.gLow * 3 + env.gMid * (km - 3)
	else
		drop = env.gLow * 3 + env.gMid * 5 + 6.4 * (math.min(km, 11) - 8) -- the air stops cooling at the tropopause
	end

	local nocturnal = INVERSION * (1 - env.sun) * smooth(1 - math.abs(h - 550) / 500)
	local cap = env.cap * smooth((h - env.zc + 350) / 700) * (1 - smooth((h - 4500) / 3500))
	return env.t0 - drop + nocturnal + cap
end

-- How far the dewpoint is below the temperature (C) at a height (meters)
local function envD(env, h: number): number
	local function boundary(height: number): number
		return math.max(env.dMin, env.dd0 - (env.gLow - 1.8) * height / 1000)
	end

	if h <= env.zbl then
		return boundary(h)
	end
	local d0 = boundary(env.zbl)
	return d0 + (env.ddMid - d0) * smooth((h - env.zbl) / 3500) + 7 * smooth((h - 8000) / 3000)
end

-- Pressure (hPa) at a height above the ground (meters): the weight of the air above, worked out layer by layer
local function pressureAt(env, p0: number, h: number): number
	if h <= 0 then
		return p0
	end

	local steps = math.max(math.ceil(h / 250), 1)
	local dz = h / steps
	local p = p0
	for i = 0, steps - 1 do
		local zm = (i + 0.5) * dz
		local t = envT(env, zm)
		local tv = Atmosphere.virtual(t, Atmosphere.mixingRatio(p, t - envD(env, zm)))
		p *= math.exp(-Atmosphere.G * dz / (Atmosphere.RD * tv))
	end
	return p
end

-- One observation at a point in the air. groundY is the height of the launch site's ground (studs).
-- Winds are in mph, and the direction is where the wind blows FROM.
function Sounding.sample(position: Vector3, groundY: number, clock: number)
	local hs = math.max(position.Y - groundY, 0)
	local hm = hs * M
	local storms = mode.storms
	local rain = if storms then StormInfo.intensityAt(position) else 0
	local severe = if storms then StormInfo.severeAt(position) else 0
	local env = buildEnv(position.X, position.Z, groundY, clock, rain)

	-- Temperature and humidity (storms chill the air under them, and a cloud is saturated)
	local t = envT(env, hm) - 3 * severe * (1 - smooth(hm / 3000))
	local depression = envD(env, hm)

	local cloud = false
	if storms then
		for _, s in StormInfo.list() do
			if s.intensity > 0.25 then
				local layer = if TYPES[s.kind].severe then SEVERE_CLOUD else SHOWER_CLOUD
				if position.Y >= layer[1] and position.Y <= layer[2] and StormInfo.intensityAt(position, s) > 0.2 then
					cloud = true
					break
				end
			end
		end
	end
	if cloud then
		depression = 0
	end
	local td = t - depression

	-- Pressure: lower under and near storms, and thinner with height
	local fp = Fronts.pressureOffset(position.X, position.Z, if mode.shift == 0 then nil else windTime())
	local p0
	if storms then
		local near = StormInfo.intensityAt(position, StormInfo.widen(StormInfo.get(), 3))
		p0 = Weather.pressure(ReplicatedStorage:GetAttribute("StormBrewing") or 0, near) + fp
	else
		p0 = Weather.pressure(0, 0) + fp
	end
	local p = pressureAt(env, p0, hm)

	-- Wind: the steering flow's profile, turned and strengthened near the ground by fronts, plus whatever storms add
	local east, north = GlobalWind.profile(hm, windTime(), clock)
	local low = 1 - smooth(hm / 4500)
	local turn = math.rad(env.turn * low)
	local boost = 1 + (env.boost - 1) * low
	east, north =
		(east * math.cos(turn) + north * math.sin(turn)) * boost, (-east * math.sin(turn) + north * math.cos(turn)) * boost

	local storm = if storms then StormInfo.windAt(position) else Vector3.zero
	local vx = east * MPS_TO_MPH + storm.X
	local vz = -north * MPS_TO_MPH + storm.Z
	local toward = math.deg(math.atan2(vx, -vz))

	return {
		h = hs,
		t = t,
		p = p,
		td = td,
		rh = Atmosphere.humidity(t, td),
		w = math.sqrt(vx * vx + vz * vz),
		d = (toward + 180) % 360,
		cloud = cloud,
		storm = severe,
		hail = if storms then StormInfo.zones(position).hail else 0,
		vx = vx,
		vz = vz,
	}
end

-- A whole sounding of the air over a spot, without a balloon (for testing, and for forecasts)
function Sounding.profileAt(position: Vector3, groundY: number, clock: number)
	local samples = {}
	local h = 2.4
	while h <= Sounding.TOP do
		table.insert(samples, Sounding.sample(Vector3.new(position.X, groundY + h, position.Z), groundY, clock))
		h = (math.floor(h / Sounding.STEP) + 1) * Sounding.STEP
	end
	return Sounding.pack(samples)
end

-- A sounding for a time ahead: clock is the game clock then, and shift is how many seconds ahead the slow weather
-- fields are read. Storms are left out unless storms is true (they can't be predicted that far, so only the
-- background air is forecast).
function Sounding.forecastAt(position: Vector3, groundY: number, clock: number, shift: number, storms: boolean)
	local oldShift, oldStorms = mode.shift, mode.storms
	mode.shift, mode.storms = shift, storms
	local ok, result = pcall(Sounding.profileAt, position, groundY, clock)
	mode.shift, mode.storms = oldShift, oldStorms
	if not ok then
		error(result)
	end
	return result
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
		jetWind = nil,
		jetH = nil,
		shear06 = nil,
		shearFlag = false,
		storm = false,
		complete = complete,
		reason = reason,
	}

	local sixKm = nil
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
		if i > 1 and s.t - samples[i - 1].t > INVERSION_STEP then
			out.inversion = true
			out.inversionBase = out.inversionBase or samples[i - 1].h
		end
		if not sixKm and s.h >= 600 then
			sixKm = s
		end
	end

	-- Bulk shear through the lowest 6 km (600 studs): a big number means supercell-supporting winds
	if sixKm then
		local dx, dz = sixKm.vx - first.vx, sixKm.vz - first.vz
		out.shear06 = math.sqrt(dx * dx + dz * dz)
		out.shearFlag = out.shear06 >= 40
	end

	-- A low-level jet: the winds peak somewhere in the lowest 2.5 km and then ease off above that
	local peak, peakH, peakIndex = 0, 0, 0
	for i = 1, n do
		local s = samples[i]
		if s.h <= 250 and s.w > peak then
			peak, peakH, peakIndex = s.w, s.h, i
		end
	end
	if peakIndex > 0 and peakH >= 40 then
		local above = math.huge
		for i = peakIndex + 1, n do
			local s = samples[i]
			if s.h > peakH + 30 and s.h <= peakH + 160 then
				above = math.min(above, s.w)
			end
		end
		if above < math.huge and peak - above >= 5 and peak - first.w >= 10 then
			out.jet, out.jetWind, out.jetH = true, peak, peakH
		end
	end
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