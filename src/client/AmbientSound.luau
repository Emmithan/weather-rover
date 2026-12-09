local ContentProvider = game:GetService("ContentProvider")
local Debris = game:GetService("Debris")
local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local StormInfo = require(Shared:WaitForChild("StormInfo"))
local WorldGen = require(Shared:WaitForChild("WorldGen"))
local Climate = require(Shared:WaitForChild("Climate"))
local BiomeVisuals = require(script.Parent.BiomeVisuals)

local AmbientSound = {}

local MASTER_VOLUME = 1 -- turns every ambient sound up or down
local DRIVE_DUCK = 0.3 -- how much the ambience is turned down when the rover is at full speed (0 = never)

local P, F, H, M = WorldGen.PLAINS, WorldGen.FOREST, WorldGen.HILLS, WorldGen.MOUNTAINS
local D, B, MA = WorldGen.DESERT, WorldGen.BADLANDS, WorldGen.MARSH

-- Looping sounds. Paste Toolbox asset ids between the quotes ("rbxassetid://105187159766272"). Blank = that layer stays off.
--   biomes: how strongly the layer plays in each biome (1 = full)
--   time:   "day", "night" or "any"
--   kind:   "animal" layers go quiet in bad weather, "wind" layers get louder in it
-- Search ideas: forestDay "forest birds ambience", forestNight "night forest crickets owl", plainsDay "meadow ambience birds",
--   plainsNight "crickets night loop", hillsWind "gentle wind loop", mountainWind "mountain wind howl", desertWind "desert wind loop",
--   desertNight "desert night ambience", marshDay "swamp ambience", marshNight "swamp frogs night", snowHush "snow wind soft", dustRoar "sandstorm"
local LAYERS = {
	forestDay = { id = "rbxassetid://9112781689", volume = 0.5, biomes = { [F] = 1, [H] = 0.3 }, time = "day", kind = "animal" },
	forestNight = { id = "rbxassetid://7274920568", volume = 0.5, biomes = { [F] = 1, [H] = 0.3, [MA] = 0.3 }, time = "night", kind = "animal" },
	plainsDay = { id = "rbxassetid://9112781510", volume = 0.45, biomes = { [P] = 1, [H] = 0.6 }, time = "day", kind = "animal" },
	plainsNight = { id = "rbxassetid://179507208", volume = 0.45, biomes = { [P] = 1, [H] = 0.6 }, time = "night", kind = "animal" },
	hillsWind = { id = "rbxassetid://133695413052572", volume = 0.4, biomes = { [H] = 1, [M] = 0.35, [P] = 0.12 }, time = "any", kind = "wind" },
	mountainWind = { id = "rbxassetid://687874741", volume = 0.6, biomes = { [M] = 1 }, time = "any", kind = "wind", altitude = true },
	desertWind = { id = "rbxassetid://112777481845857", volume = 0.5, biomes = { [D] = 1, [B] = 1 }, time = "any", kind = "wind" },
	desertNight = { id = "rbxassetid://118731768255378", volume = 0.4, biomes = { [D] = 1, [B] = 0.8 }, time = "night", kind = "animal" },
	marshDay = { id = "rbxassetid://9112777914", volume = 0.5, biomes = { [MA] = 1 }, time = "day", kind = "animal" },
	marshNight = { id = "rbxassetid://6189441072", volume = 0.55, biomes = { [MA] = 1 }, time = "night", kind = "animal" },
	snowHush = { id = "rbxassetid://336392497", volume = 0.5, special = "snow" },
	dustRoar = { id = "rbxassetid://6345454295", volume = 0.7, special = "dust" },
}

-- One-shot calls from somewhere around you. Add as many ids to each list as you like.
--   interval: seconds between calls (longer when the biome is only a partial match)
--   near:     how far from you the call comes from, in studs
local ONESHOTS = {
	birdCall = { ids = { "rbxassetid://105187159766272", "rbxassetid://121162620243432", "rbxassetid://109610333077900", "rbxassetid://124118218636156", "rbxassetid://81136143183012" }, volume = 0.5, biomes = { [F] = 1, [P] = 0.7, [H] = 0.5, [MA] = 0.4 }, time = "day", interval = { 7, 20 }, near = { 25, 90 } },
	owl = { ids = { "rbxassetid://133901775721002", "rbxassetid://137880413539660", "rbxassetid://178237833", "rbxassetid://1621169776", "rbxassetid://97600421164184"  }, volume = 0.55, biomes = { [F] = 1, [MA] = 0.6 }, time = "night", interval = { 25, 70 }, near = { 40, 120 } },
	frog = { ids = { "rbxassetid://73626983091367", "rbxassetid://128608067526645", "rbxassetid://128608067526645" }, volume = 0.45, biomes = { [MA] = 1 }, time = "night", interval = { 5, 16 }, near = { 15, 70 } },
	coyote = { ids = { "rbxassetid://9113956516", "rbxassetid://9113951583", "rbxassetid://9113954299", "rbxassetid://9113956884" }, volume = 0.6, biomes = { [D] = 1, [B] = 1 }, time = "night", interval = { 60, 150 }, near = { 80, 220 } },
	wolf = { ids = { "rbxassetid://89079094196786", "rbxassetid://87663220945458", "rbxassetid://9120789596"}, volume = 0.6, biomes = { [M] = 1 }, time = "night", interval = { 90, 220 }, near = { 100, 260 } },
}

-- How the biome mix around you is measured: offsets in studs, and how much each counts
local OFFSETS = { { 0, 0, 2 }, { 70, 0, 1 }, { -70, 0, 1 }, { 0, 70, 1 }, { 0, -70, 1 } }
local BIOME_COUNT = 7

local function smooth(t: number): number
	t = math.clamp(t, 0, 1)
	return t * t * (3 - 2 * t)
end

function AmbientSound.start()
	local player = Players.LocalPlayer
	local camera = workspace.CurrentCamera
	local rng = Random.new()

	local group = Instance.new("SoundGroup")
	group.Name = "AmbientAudio"
	group.Volume = MASTER_VOLUME
	group.Parent = SoundService

	local toLoad = {}
	local anyLayer = false

	local layers = {}
	for name, config in LAYERS do
		if config.id ~= "" then
			anyLayer = true
			local sound = Instance.new("Sound")
			sound.Name = name
			sound.SoundId = config.id
			sound.Looped = true
			sound.Volume = 0
			sound.SoundGroup = group
			sound.Parent = SoundService
			layers[name] = { sound = sound, level = 0, config = config }
			table.insert(toLoad, sound)
		end
	end

	-- One-shot templates (only the ids that were filled in)
	local pools = {}
	for name, pool in ONESHOTS do
		local list = {}
		for _, id in pool.ids do
			if id ~= "" then
				local sound = Instance.new("Sound")
				sound.SoundId = id
				sound.Volume = 0
				sound.SoundGroup = group
				sound.RollOffMode = Enum.RollOffMode.InverseTapered
				sound.RollOffMinDistance = 20
				sound.RollOffMaxDistance = pool.near[2] * 1.8
				sound.Parent = SoundService
				table.insert(list, sound)
				table.insert(toLoad, sound)
			end
		end
		if #list > 0 then
			anyLayer = true
			pools[name] = { list = list, config = pool, nextAt = os.clock() + rng:NextNumber(pool.interval[1], pool.interval[2]) * 0.5 }
		end
	end

	if not anyLayer then
		warn("[AmbientSound] No sound ids set yet. Paste asset ids into LAYERS and ONESHOTS in AmbientSound.luau")
	end

	task.spawn(function()
		pcall(function()
			ContentProvider:PreloadAsync(toLoad)
		end)
	end)

	-- Eases a layer toward a target level (0 to 1) and starts or stops it as needed
	local function drive(layer, target: number, dt: number, speed: number?)
		layer.level += (target - layer.level) * math.min(dt * 1.5, 1)
		layer.sound.Volume = layer.level * layer.config.volume
		if speed then
			layer.sound.PlaybackSpeed = speed
		end

		if layer.level > 0.01 then
			if not layer.sound.Playing then
				layer.sound:Play()
			end
		elseif layer.sound.Playing then
			layer.sound:Stop()
		end
	end

	-- A call from a random spot around the camera, so you can hear which way it comes from
	local function playOneShot(pool, level: number)
		local template = pool.list[rng:NextInteger(1, #pool.list)]
		local angle = rng:NextNumber(0, math.pi * 2)
		local distance = rng:NextNumber(pool.config.near[1], pool.config.near[2])
		local origin = camera.CFrame.Position
		local x, z = origin.X + math.cos(angle) * distance, origin.Z + math.sin(angle) * distance
		local height = Climate.ground(x, z)

		local anchor = Instance.new("Part")
		anchor.Anchored = true
		anchor.CanCollide = false
		anchor.CanQuery = false
		anchor.CanTouch = false
		anchor.Transparency = 1
		anchor.Size = Vector3.one
		anchor.Position = Vector3.new(x, height + 5, z)
		anchor.Parent = workspace

		local sound = template:Clone()
		sound.Volume = pool.config.volume * (0.6 + 0.4 * level)
		sound.PlaybackSpeed = rng:NextNumber(0.92, 1.08)
		sound.Parent = anchor
		sound:Play()
		Debris:AddItem(anchor, 16)
	end

	local function drivenSpeed(): number
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local seat = humanoid and humanoid.SeatPart
		if seat and seat:IsA("VehicleSeat") then
			return seat.AssemblyLinearVelocity.Magnitude
		end
		return 0
	end

	local target = {} -- biome weights around the camera right now
	local weights = {} -- ...eased, so crossing a border fades the sounds instead of switching them
	for b = 1, BIOME_COUNT do
		weights[b] = 0
	end
	local sampleTimer = 1
	local first = true

	RunService.RenderStepped:Connect(function(dt)
		local position = camera.CFrame.Position

		-- Which biomes are around me? (4 times a second)
		sampleTimer += dt
		if sampleTimer >= 0.25 then
			sampleTimer = 0
			table.clear(target)
			local total = 0
			for _, offset in OFFSETS do
				local _, biome = Climate.ground(position.X + offset[1], position.Z + offset[2])
				target[biome] = (target[biome] or 0) + offset[3]
				total += offset[3]
			end
			for biome, amount in target do
				target[biome] = amount / total
			end
		end

		local k = if first then 1 else math.min(dt * 0.8, 1)
		first = false
		for b = 1, BIOME_COUNT do
			weights[b] += ((target[b] or 0) - weights[b]) * k
		end

		-- Time of day: day sounds from about 6:30 to 18:30, with a long dawn and dusk
		local clock = Lighting.ClockTime
		local day = smooth((clock - 5.5) / 2) * (1 - smooth((clock - 17.5) / 2))
		local night = 1 - day

		-- Weather: animals go quiet in bad weather, and the wind gets louder
		local exposure = StormInfo.intensityAt(position)
		local weather = BiomeVisuals.state
		local calm = math.clamp(1 - exposure * 1.8 - weather.dust - weather.snow * 0.6, 0, 1)
		local stormy = math.clamp(exposure * 1.5 + weather.dust, 0, 1)

		-- Turn everything down a little while you're driving fast
		local duck = 1 - DRIVE_DUCK * math.clamp(drivenSpeed() / 24, 0, 1)
		local altitude = 0.35 + 0.65 * math.clamp((position.Y - 40) / 160, 0, 1)

		for _, layer in layers do
			local config = layer.config
			local level

			if config.special == "snow" then
				level = weather.snow ^ 0.8
			elseif config.special == "dust" then
				level = weather.dust
			else
				local biomeWeight = 0
				for biome, amount in config.biomes do
					biomeWeight += amount * weights[biome]
				end
				biomeWeight = math.min(biomeWeight, 1)

				local timeFactor = if config.time == "day" then day elseif config.time == "night" then night else 1
				local weatherFactor = if config.kind == "animal" then calm else 0.55 + 0.45 * stormy
				level = biomeWeight * timeFactor * weatherFactor
				if config.altitude then
					level *= altitude
				end
			end

			drive(layer, level * duck, dt, if config.kind == "wind" then 0.92 + 0.25 * stormy else nil)
		end

		-- One-shot calls
		local now = os.clock()
		for _, pool in pools do
			if now >= pool.nextAt then
				local config = pool.config
				local biomeWeight = 0
				for biome, amount in config.biomes do
					biomeWeight += amount * weights[biome]
				end
				biomeWeight = math.min(biomeWeight, 1)

				local timeFactor = if config.time == "day" then day else night
				if biomeWeight > 0.25 and timeFactor > 0.55 and calm > 0.5 then
					playOneShot(pool, biomeWeight * calm)
					pool.nextAt = now + rng:NextNumber(config.interval[1], config.interval[2]) / biomeWeight
				else
					pool.nextAt = now + 2 -- not the right place or time, check again shortly
				end
			end
		end
	end)
end

return AmbientSound