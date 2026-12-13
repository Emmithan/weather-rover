local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local WorldGen = require(script.Parent.WorldGen)
local Weather = require(script.Parent.Weather)
local StormInfo = require(script.Parent.StormInfo)

local Climate = {}

-- The server stamps the moment the world started, so the weather patterns are in step for every player
if RunService:IsServer() and ReplicatedStorage:GetAttribute("ClimateEpoch") == nil then
	ReplicatedStorage:SetAttribute("ClimateEpoch", workspace:GetServerTimeNow())
end

-- The direction dust and snow squalls drift toward (the same everywhere on the map)
Climate.WIND = Vector3.new(0.82, 0, 0.57)
local WIND = Climate.WIND

local SNOW_LINE = 120 -- where the mountains' snow cover starts (keep in step with SNOW_LINE in WorldGen.luau)

-- Each biome's climate:
--   temp    degrees warmer or colder than the plains used to be
--   swing   how big the day-and-night temperature swing is (1 = normal)
--   humid   how fog-prone it is (0 to 1)
--   dust    how much of a dust storm reaches it (0 to 1)
--   squall  how much of a snow squall reaches it (0 to 1)
--   evap    how fast puddles dry out (1 = normal)
Climate.INFO = {
	[WorldGen.PLAINS] = { name = "Plains", temp = 4, swing = 1.0, humid = 0.18, dust = 0.12, squall = 0, evap = 1.0 },
	[WorldGen.FOREST] = { name = "Forest", temp = 3, swing = 0.8, humid = 0.4, dust = 0, squall = 0, evap = 0.8 },
	[WorldGen.HILLS] = { name = "Hills", temp = 1, swing = 1.0, humid = 0.15, dust = 0, squall = 0.4, evap = 1.0 },
	[WorldGen.MOUNTAINS] = { name = "Mountains", temp = -4, swing = 1.1, humid = 0.1, dust = 0, squall = 1, evap = 1.1 },
	[WorldGen.DESERT] = { name = "Desert", temp = 12, swing = 1.7, humid = 0, dust = 1, squall = 0, evap = 2.6 },
	[WorldGen.BADLANDS] = { name = "Badlands", temp = 9, swing = 1.5, humid = 0, dust = 0.85, squall = 0, evap = 2.0 },
	[WorldGen.MARSH] = { name = "Marsh", temp = 5, swing = 0.7, humid = 1, dust = 0, squall = 0, evap = 0.45 },
}
local INFO = Climate.INFO

local function smooth(t: number): number
	t = math.clamp(t, 0, 1)
	return t * t * (3 - 2 * t)
end

-- Ground height and biome at any spot. Worked out once per 20-stud square and remembered.
local CELL = 20
local heightCache, biomeCache = {}, {}
local cached = 0

function Climate.ground(x: number, z: number): (number, number)
	local ix, iz = math.floor(x / CELL), math.floor(z / CELL)
	local key = (ix + 500) * 1000 + (iz + 500)

	if not biomeCache[key] then
		if cached > 30000 then
			heightCache, biomeCache, cached = {}, {}, 0
		end
		local height, biome = WorldGen.sample((ix + 0.5) * CELL, (iz + 0.5) * CELL)
		heightCache[key], biomeCache[key] = height, biome
		cached += 1
	end
	return heightCache[key], biomeCache[key]
end

function Climate.name(x: number, z: number): string
	local _, biome = Climate.ground(x, z)
	return (INFO[biome] or INFO[WorldGen.PLAINS]).name
end

-- Seconds since the world started (small numbers keep the noise smooth)
function Climate.time(): number
	local epoch = ReplicatedStorage:GetAttribute("ClimateEpoch")
	if not epoch then
		return 0
	end
	return workspace:GetServerTimeNow() - epoch
end

-- Noise that drifts with the wind and slowly changes shape. scale is the size of the patches, speed is how fast they
-- travel, and channel gives each kind of weather its own pattern. Returns 0 to 1.
local function drift(x: number, z: number, t: number, scale: number, speed: number, channel: number): number
	local sx = (x - WIND.X * speed * t) / scale
	local sz = (z - WIND.Z * speed * t) / scale
	local a = math.noise(sx + 0.173, sz + 0.311, channel * 13.7 + t * 0.002)
	local b = math.noise(sx * 2.3 + 5.1, sz * 2.3 + 1.7, channel * 13.7 + 40 + t * 0.003)
	return math.clamp(0.5 + (a + 0.5 * b) / 1.5 * 1.4, 0, 1)
end

-- Distance from a time of day, as a 0 to 1 bump (used for dawn and dusk)
local function bump(clock: number, center: number, halfWidth: number): number
	local d = math.abs((clock - center + 12) % 24 - 12)
	return smooth(1 - d / halfWidth)
end

-- Temperature in degrees C: altitude, time of day and the biome's own climate
function Climate.baseTemperatureAt(x: number, z: number, altitude: number, clock: number?): number
	clock = clock or Lighting.ClockTime
	local _, biome = Climate.ground(x, z)
	local info = INFO[biome] or INFO[WorldGen.PLAINS]
	local day = math.sin((clock - 10) / 24 * 2 * math.pi)
	return Weather.temperatureAt(altitude, clock) + info.temp + day * 9 * (info.swing - 1) - (ReplicatedStorage:GetAttribute("ClimateCold") or 0)
end

local Fronts -- loaded the first time it's needed (Fronts depends on GlobalWind, which depends on this file)

-- The temperature at a spot, including the cold air behind a front and the warm air ahead of it
function Climate.temperatureAt(x: number, z: number, altitude: number, clock: number?): number
	Fronts = Fronts or require(script.Parent.Fronts)
	return Climate.baseTemperatureAt(x, z, altitude, clock) + Fronts.effects(x, z).temp
end

-- The wind near the ground at a spot (m/s, world vector): the global flow, turned and strengthened by any front
function Climate.windVector(x: number, z: number): Vector3
	Fronts = Fronts or require(script.Parent.Fronts)
	return Fronts.surfaceWind(x, z)
end

-- The direction that wind blows toward, as a unit vector (the old fixed direction if the air is dead calm)
function Climate.windDirection(x: number, z: number): Vector3
	local w = Climate.windVector(x, z)
	if w.Magnitude < 0.05 then
		return WIND
	end
	return w.Unit
end

-- 0 = rain, 1 = snow, with sleet in between
local function snowFromTemp(temp: number): number
	return smooth((1.5 - temp) / 3.5)
end
Climate.snowFromTemp = snowFromTemp

-- How much of a storm's precipitation falls as snow here (rain cools the air a few degrees)
function Climate.precipSnow(position: Vector3, rain: number, clock: number?): number
	if rain <= 0.02 then
		return 0
	end
	return snowFromTemp(Climate.temperatureAt(position.X, position.Z, position.Y, clock) - 3 * math.min(rain, 1))
end

-- Dust storms: patches of dust that drift through the desert, over a ten-minute cycle that makes them come and go
function Climate.dustField(x: number, z: number, t: number): number
	if ReplicatedStorage:GetAttribute("ClimateForce") == "dust" then
		return 1
	end
	local threshold = 0.66 + 0.12 * math.sin(t * 0.0105)
	return smooth((drift(x, z, t, 650, 9, 1) - threshold) / 0.18)
end

-- How thick the dust is at a spot (0 to 1). A thunderstorm's gust front over dry ground kicks up its own wall of it.
function Climate.dustAt(position: Vector3, t: number?): number
	local _, biome = Climate.ground(position.X, position.Z)
	local info = INFO[biome]
	if not info or info.dust <= 0 then
		return 0
	end

	local amount = Climate.dustField(position.X, position.Z, t or Climate.time()) * info.dust
	local gust = StormInfo.zones(position).gust
	return math.max(amount, math.min(gust * 1.1, 1) * info.dust)
end

-- Snow squalls: patches of snow that drift over the mountains, but only in cold air
function Climate.squallAt(position: Vector3, t: number?, clock: number?): number
	local _, biome = Climate.ground(position.X, position.Z)
	local info = INFO[biome]
	if not info or info.squall <= 0 then
		return 0
	end
	if ReplicatedStorage:GetAttribute("ClimateForce") == "squall" then
		return info.squall
	end

	t = t or Climate.time()
	local threshold = 0.64 + 0.1 * math.sin(t * 0.0083 + 2)
	local amount = smooth((drift(position.X, position.Z, t, 520, 6, 2) - threshold) / 0.2)
	if amount <= 0 then
		return 0
	end

	local temp = Climate.temperatureAt(position.X, position.Z, position.Y, clock)
	return amount * info.squall * smooth((3 - temp) / 6)
end

-- Falling snow at a spot, from a storm's cold rain or from a squall. rain is how hard it's raining here (0 to 1).
function Climate.snowAt(position: Vector3, rain: number, t: number?, clock: number?): number
	local fromStorm = Climate.precipSnow(position, rain, clock) * math.clamp(rain * 1.6, 0, 1)
	local fromSquall = Climate.squallAt(position, t, clock) * 0.9
	return math.max(fromStorm, fromSquall)
end

-- Fog: humid places are foggy at dawn and dusk, and after rain
function Climate.mistAt(position: Vector3, t: number?, clock: number?, wetness: number?): number
	local _, biome = Climate.ground(position.X, position.Z)
	local info = INFO[biome]
	if not info or info.humid <= 0 then
		return 0
	end

	clock = clock or Lighting.ClockTime
	local timeFactor
	if ReplicatedStorage:GetAttribute("ClimateForce") == "mist" then
		timeFactor = 1
	else
		timeFactor = math.clamp(0.18 + 0.7 * bump(clock, 6.5, 3.5) + 0.35 * bump(clock, 21, 3) + 0.5 * (wetness or 0), 0, 1)
	end

	local patches = 0.45 + 0.9 * drift(position.X, position.Z, t or Climate.time(), 170, 1.5, 3)
	return math.clamp(info.humid * timeFactor * patches, 0, 1)
end

-- How much of the high mountains' snow cover lies under a spot (0 to 1)
function Climate.groundSnow(position: Vector3): number
	local height, biome = Climate.ground(position.X, position.Z)
	if biome ~= WorldGen.MOUNTAINS then
		return 0
	end
	return smooth((height - SNOW_LINE + 15) / 40)
end

-- Ground frost (0 to 1): builds when the air near the ground drops to freezing, and melts as it warms
function Climate.frostAt(position: Vector3, clock: number?): number
	return smooth((1.5 - Climate.temperatureAt(position.X, position.Z, position.Y, clock)) / 4.5)
end

-- How fast puddles dry out here (1 = normal)
function Climate.evaporation(x: number, z: number): number
	local _, biome = Climate.ground(x, z)
	local info = INFO[biome]
	return if info then info.evap else 1
end

return Climate