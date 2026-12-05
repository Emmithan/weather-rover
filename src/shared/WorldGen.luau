local WorldGen = {}

-- Size and layout
WorldGen.SIZE = 4096 -- map width and length in studs
WorldGen.CELL = 4 -- terrain voxel size (4 is Roblox's resolution)
WorldGen.FLOOR = -80 -- bottom of the terrain
WorldGen.SEED = 7.32 -- change this number for a different world

local SIZE = WorldGen.SIZE
local FLOOR = WorldGen.FLOOR
local SEED = WorldGen.SEED

-- Biome layout (the size of each region, in studs)
local ELEVATION_SCALE = 1500
local MOISTURE_SCALE = 1100
local RANGE_SCALE = 1250
local CONTRAST = 1.4 -- how fully the biome fields use their range (higher = more extreme regions)

-- Mountains
local MOUNTAIN_ZONE = 0.42 -- elevation needed for ranges to appear (lower = more mountains)
local BAND_NARROWNESS = 5.5 -- higher = thinner ranges, lower = wider ones
local RANGE_HEIGHT = 150 -- how tall the ranges rise above the lowlands
local SNOW_LINE = 120 -- snow starts at this height

-- Start area and map edge
local SPAWN_RADIUS = 380 -- the start area is always gentle plains
local RIM_WIDTH = 220 -- the mountain wall around the map edge
local RIM_HEIGHT = 150

local MIN_WEIGHT = 0.002 -- biomes with less influence than this are skipped to save time

-- Biome ids
local PLAINS, FOREST, HILLS, MOUNTAINS, DESERT, BADLANDS, MARSH = 1, 2, 3, 4, 5, 6, 7
WorldGen.PLAINS, WorldGen.FOREST, WorldGen.HILLS, WorldGen.MOUNTAINS = PLAINS, FOREST, HILLS, MOUNTAINS
WorldGen.DESERT, WorldGen.BADLANDS, WorldGen.MARSH = DESERT, BADLANDS, MARSH

local BIOMES = {
	{ name = "Plains", color = Color3.fromRGB(122, 164, 88) },
	{ name = "Forest", color = Color3.fromRGB(48, 100, 58) },
	{ name = "Hills", color = Color3.fromRGB(136, 154, 84) },
	{ name = "Mountains", color = Color3.fromRGB(128, 126, 124) },
	{ name = "Desert", color = Color3.fromRGB(210, 188, 130) },
	{ name = "Badlands", color = Color3.fromRGB(190, 120, 84) },
	{ name = "Marsh", color = Color3.fromRGB(84, 104, 72) },
}
WorldGen.BIOMES = BIOMES

local SNOW_COLOR = Color3.fromRGB(238, 242, 246)

local function smooth(t: number): number
	t = math.clamp(t, 0, 1)
	return t * t * (3 - 2 * t)
end

-- Layered noise, roughly -0.5 to 0.5. "channel" gives each use its own pattern.
local function fbm(x: number, z: number, scale: number, octaves: number, channel: number): number
	local total, amplitude, norm, frequency = 0, 1, 0, 1
	for octave = 1, octaves do
		total += math.noise(
			x / scale * frequency + 0.137 * octave,
			z / scale * frequency + 0.291 * octave,
			SEED + channel * 17.31 + octave * 0.5
		) * amplitude
		norm += amplitude
		amplitude *= 0.5
		frequency *= 2
	end
	return total / norm
end

-- Stretches noise into a 0 to 1 range
local function n01(value: number): number
	return math.clamp(0.5 + value * CONTRAST, 0, 1)
end

-- Ground height and biome at any point. The server builds the terrain from this,
-- and the minimap draws from it too.
function WorldGen.sample(x: number, z: number): (number, number)
	local elevation = n01(fbm(x, z, ELEVATION_SCALE, 2, 1))
	local moisture = n01(fbm(x, z, MOISTURE_SCALE, 2, 2))
	local ridgeField = fbm(x, z, RANGE_SCALE, 3, 3)

	local half = SIZE / 2
	local edge = math.max(math.abs(x), math.abs(z))
	local rim = smooth((edge - (half - RIM_WIDTH)) / RIM_WIDTH)
	local spawn = smooth(1 - math.sqrt(x * x + z * z) / SPAWN_RADIUS)
	local keep = 1 - spawn

	-- Mountain ranges: long winding bands that follow the zero line of a noise field
	local band = smooth(1 - math.abs(ridgeField) * BAND_NARROWNESS)
	local zone = smooth((elevation - MOUNTAIN_ZONE) / 0.2)
	local mountain = band * zone * keep

	-- How much each lowland biome claims this spot
	local dry = smooth((0.42 - moisture) / 0.2)
	local wet = smooth((moisture - 0.52) / 0.2)
	local high = smooth((elevation - 0.5) / 0.2)
	local low = smooth((0.4 - elevation) / 0.2)

	local wPlains = 0.25 + spawn * 4
	local wForest = wet * (1 - low) * (1 - high) * keep
	local wHills = high * (1 - dry) * keep
	local wDesert = dry * (1 - high) * keep
	local wBadlands = dry * high * keep
	local wMarsh = wet * low * keep

	-- Share the space the mountains left over
	local lowland = (1 - mountain) / (wPlains + wForest + wHills + wDesert + wBadlands + wMarsh)
	wPlains *= lowland
	wForest *= lowland
	wHills *= lowland
	wDesert *= lowland
	wBadlands *= lowland
	wMarsh *= lowland

	-- Blend each biome's own terrain shape by its weight
	local height = 0

	if wPlains > MIN_WEIGHT then
		height += wPlains * (14 + fbm(x, z, 260, 2, 10) * 22)
	end
	if wForest > MIN_WEIGHT then
		height += wForest * (26 + fbm(x, z, 150, 3, 11) * 60)
	end
	if wHills > MIN_WEIGHT then
		height += wHills * (48 + fbm(x, z, 190, 3, 12) * 130)
	end
	if wDesert > MIN_WEIGHT then
		-- Big dunes with finer ripples on top
		local ripples = math.clamp(1 - math.abs(fbm(x, z, 64, 1, 14)) * 3.4, 0, 1)
		height += wDesert * (10 + fbm(x, z, 320, 2, 13) * 34 + ripples * 7)
	end
	if wBadlands > MIN_WEIGHT then
		-- Flat-topped mesas: heights snap to terraces with steep risers between them
		local step = 15
		local t = (60 + fbm(x, z, 230, 3, 15) * 170) / step
		local fraction = t - math.floor(t)
		height += wBadlands * (math.floor(t) + smooth((fraction - 0.4) / 0.25)) * step
	end
	if wMarsh > MIN_WEIGHT then
		height += wMarsh * (4 + fbm(x, z, 110, 2, 16) * 10)
	end
	if mountain > MIN_WEIGHT then
		local peaks = 0.5 + 0.5 * n01(fbm(x, z, 380, 2, 4)) -- varies along the range, which makes passes
		local crags = math.clamp(1 - math.abs(fbm(x, z, 70, 2, 5)) * 3.2, 0, 1)
		height += mountain * (30 + band * math.sqrt(band) * zone * RANGE_HEIGHT * peaks + crags * 16 * band)
	end

	-- Fine bumpiness, and the rim wall around the map edge
	height += fbm(x, z, 26, 1, 17) * 3
	if rim > 0 then
		height += rim * RIM_HEIGHT * (0.75 + 0.5 * n01(fbm(x, z, 200, 2, 18)))
	end

	-- Which biome has the most say here?
	local biome, top = PLAINS, wPlains
	if wForest > top then
		biome, top = FOREST, wForest
	end
	if wHills > top then
		biome, top = HILLS, wHills
	end
	if wDesert > top then
		biome, top = DESERT, wDesert
	end
	if wBadlands > top then
		biome, top = BADLANDS, wBadlands
	end
	if wMarsh > top then
		biome, top = MARSH, wMarsh
	end
	if mountain > top or rim > 0.45 then
		biome = MOUNTAINS
	end

	return math.max(height, FLOOR + 8), biome
end

function WorldGen.heightAt(x: number, z: number): number
	local height = WorldGen.sample(x, z)
	return height
end

function WorldGen.biomeAt(x: number, z: number): number
	local _, biome = WorldGen.sample(x, z)
	return biome
end

-- Steepness as rise over run (1 = 45 degrees)
function WorldGen.slopeAt(x: number, z: number): number
	local d = 6
	local dx = (WorldGen.heightAt(x + d, z) - WorldGen.heightAt(x - d, z)) / (2 * d)
	local dz = (WorldGen.heightAt(x, z + d) - WorldGen.heightAt(x, z - d)) / (2 * d)
	return math.sqrt(dx * dx + dz * dz)
end

local STRATA = {
	Enum.Material.Sandstone,
	Enum.Material.Ground,
	Enum.Material.Sandstone,
	Enum.Material.Limestone,
	Enum.Material.Rock,
}

-- Surface material for a spot. slope is rise over run.
function WorldGen.materialFor(height: number, biome: number, slope: number, x: number, z: number): Enum.Material
	local patch = math.noise(x / 70 + 0.37, z / 70 + 0.61, SEED + 91.7) -- patchy variation, about -0.4 to 0.4

	if biome == MOUNTAINS then
		if height > SNOW_LINE + patch * 40 and slope < 0.85 then
			return Enum.Material.Snow
		elseif patch < -0.1 then
			return Enum.Material.Slate
		elseif height < 60 and slope < 0.5 then
			return Enum.Material.Ground
		end
		return Enum.Material.Rock
	elseif biome == FOREST then
		if slope > 1.1 then
			return Enum.Material.Rock
		elseif patch < -0.2 then
			return Enum.Material.Ground
		end
		return Enum.Material.LeafyGrass
	elseif biome == HILLS then
		if slope > 0.75 then
			return Enum.Material.Rock
		elseif patch > 0.2 then
			return Enum.Material.Ground
		end
		return Enum.Material.Grass
	elseif biome == DESERT then
		if height < 8 and patch > 0.1 then
			return Enum.Material.Salt
		elseif slope > 0.6 then
			return Enum.Material.Sandstone
		end
		return Enum.Material.Sand
	elseif biome == BADLANDS then
		return STRATA[math.floor(height / 6) % #STRATA + 1]
	elseif biome == MARSH then
		if patch > 0.2 then
			return Enum.Material.Ground
		elseif patch < -0.25 then
			return Enum.Material.LeafyGrass
		end
		return Enum.Material.Mud
	end

	-- Plains
	if slope > 1.1 then
		return Enum.Material.Rock
	elseif patch > 0.28 then
		return Enum.Material.Ground
	end
	return Enum.Material.Grass
end

-- Color for a spot on the minimap
function WorldGen.mapColor(height: number, biome: number): Color3
	if biome == MOUNTAINS and height > SNOW_LINE then
		return SNOW_COLOR
	end
	local base = BIOMES[biome].color
	local lift = 0.86 + 0.28 * math.clamp(height / 160, 0, 1)
	return Color3.new(math.min(base.R * lift, 1), math.min(base.G * lift, 1), math.min(base.B * lift, 1))
end

-- Prints how much of the map each biome covers (the rim wall is left out)
function WorldGen.report()
	local counts = {}
	local steps = 64
	local reach = SIZE / 2 - RIM_WIDTH
	for i = 1, steps do
		for j = 1, steps do
			local x = -reach + (i - 0.5) / steps * reach * 2
			local z = -reach + (j - 0.5) / steps * reach * 2
			local _, biome = WorldGen.sample(x, z)
			counts[biome] = (counts[biome] or 0) + 1
		end
	end

	local parts = {}
	for id, info in BIOMES do
		table.insert(parts, string.format("%s %d%%", info.name, math.floor((counts[id] or 0) / (steps * steps) * 100 + 0.5)))
	end
	print("[World] biome share: " .. table.concat(parts, ", "))
end

return WorldGen