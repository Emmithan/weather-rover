local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local StormInfo = require(Shared:WaitForChild("StormInfo"))
local Climate = require(Shared:WaitForChild("Climate"))
local Wetness = require(Shared:WaitForChild("Wetness"))

local BiomeVisuals = {}

-- What the biome weather is doing around the camera right now (0 to 1 each). Other client scripts read this.
BiomeVisuals.state = { dust = 0, snow = 0, mist = 0, frost = 0, temp = 15, biome = "Plains", summary = "" }
local state = BiomeVisuals.state

local WIND = Climate.WIND
state.windDir = WIND
state.windSpeed = 5
local windVec = Vector3.new(WIND.X * 5, 0, WIND.Z * 5) -- the surface wind at the camera (m/s), smoothed
local SOFT = "rbxasset://textures/particles/smoke_main.dds"

-- Look
local DUST_COLOR = Color3.fromRGB(196, 160, 108) -- haze color in a dust storm
local DUST_DECAY = Color3.fromRGB(130, 92, 56)
local DUST_TINT = Color3.fromRGB(255, 222, 180)
local SNOW_COLOR = Color3.fromRGB(226, 233, 242)
local SNOW_DECAY = Color3.fromRGB(150, 160, 176)
local SNOW_TINT = Color3.fromRGB(226, 236, 255)
local MIST_COLOR = Color3.fromRGB(204, 214, 220)

local SNOW_RATE = 320 -- snowflakes per second in a full snowfall
local DUST_RATE = 120 -- dust particles per second in a full dust storm
local FOLLOW = 1.2 -- how quickly the weather around you fades in and out (higher = faster)
local UPDATE_EVERY = 0.25 -- how often the world's dust walls, mist banks and squall clouds are re-placed

-- The world's own dust walls, mist banks and squall clouds. cell and reach are in studs, and count is the most parts used.
local DUST = { cell = 90, reach = 600, near = 70, count = 36, min = 0.3 }
local MIST = { cell = 90, reach = 480, near = 30, count = 36, min = 0.22 }
local SQUALL = { cell = 150, reach = 900, near = 0, count = 14, min = 0.25, height = 130 }

local now = { t = 0, clock = 12, wet = 0 }

-- A pool of parts that gets reused as the weather moves. Each part shows one cell and fades in and out.
local function newPool(folder: Folder, count: number, name: string, cylinder: boolean, color: Color3)
	local slots = table.create(count)
	for i = 1, count do
		local part = Instance.new("Part")
		part.Name = name
		part.Anchored = true
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.CastShadow = false
		part.TopSurface = Enum.SurfaceType.Smooth
		part.BottomSurface = Enum.SurfaceType.Smooth
		part.Material = Enum.Material.SmoothPlastic
		part.Color = color
		part.Transparency = 1
		part.Size = Vector3.new(1, 1, 1)
		if cylinder then
			part.Shape = Enum.PartType.Cylinder
		else
			local mesh = Instance.new("SpecialMesh")
			mesh.MeshType = Enum.MeshType.Sphere
			mesh.Parent = part
		end
		part.Parent = folder

		slots[i] = {
			part = part,
			key = nil,
			keep = false,
			size = part.Size,
			targetSize = part.Size,
			transparency = 1,
			targetTransparency = 1,
		}
	end
	return slots
end

-- Hands out the parts: cells that are still wanted keep theirs, new cells get a free part, and cells that left fade away.
-- wanted is a list of { key, position, size, transparency, rotation? }.
local function assign(slots, wanted)
	local held = {}
	for _, slot in slots do
		slot.keep = false
		if slot.key then
			held[slot.key] = slot
		end
	end

	local pending = {}
	for _, w in wanted do
		local slot = held[w.key]
		if slot then
			slot.keep = true
			slot.targetSize = w.size
			slot.targetTransparency = w.transparency
		else
			table.insert(pending, w)
		end
	end

	local index = 1
	for _, w in pending do
		local found = nil
		while index <= #slots do
			local slot = slots[index]
			index += 1
			if not slot.keep and (slot.key == nil or slot.transparency > 0.97) then
				found = slot
				break
			end
		end
		if not found then
			break
		end

		found.key = w.key
		found.keep = true
		found.part.CFrame = CFrame.new(w.position) * (w.rotation or CFrame.identity)
		found.transparency = 1
		found.size = w.size * 0.6
		found.targetSize = w.size
		found.targetTransparency = w.transparency
	end

	for _, slot in slots do
		if slot.key and not slot.keep then
			slot.targetTransparency = 1
		end
	end
end

local function animate(slots, dt: number)
	local k = math.min(dt * 2.5, 1)
	for _, slot in slots do
		if slot.key then
			slot.transparency += (slot.targetTransparency - slot.transparency) * k
			slot.size = slot.size:Lerp(slot.targetSize, k)
			slot.part.Transparency = slot.transparency
			slot.part.Size = slot.size

			if not slot.keep and slot.transparency > 0.985 then
				slot.key = nil
				slot.part.Transparency = 1
			end
		end
	end
end

-- Every cell of a grid around a spot, strongest and nearest first. fn(x, z, distance, key) returns a table with a score, or nil.
local function cellsAround(px: number, pz: number, cfg, fn)
	local cs = cfg.cell
	local list = {}

	for ix = math.floor((px - cfg.reach) / cs), math.floor((px + cfg.reach) / cs) do
		for iz = math.floor((pz - cfg.reach) / cs), math.floor((pz + cfg.reach) / cs) do
			local x, z = (ix + 0.5) * cs, (iz + 0.5) * cs
			local dx, dz = x - px, z - pz
			local distance = math.sqrt(dx * dx + dz * dz)
			if distance < cfg.reach and distance >= cfg.near then
				local entry = fn(x, z, distance, (ix + 500) * 1000 + (iz + 500))
				if entry then
					entry.score -= distance * 0.0005
					table.insert(list, entry)
				end
			end
		end
	end

	table.sort(list, function(a, b)
		return a.score > b.score
	end)
	while #list > cfg.count do
		table.remove(list)
	end
	return list
end

local function emitterHolder(folder: Folder, name: string, size: Vector3): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Transparency = 1
	part.Size = size
	part.Parent = folder
	return part
end

function BiomeVisuals.start()
	local folder = Instance.new("Folder")
	folder.Name = "BiomeWeather"
	folder.Parent = workspace

	-- A screen tint of its own, so it never fights the storm's
	local grade = Instance.new("ColorCorrectionEffect")
	grade.Name = "BiomeGrade"
	grade.Parent = Lighting

	-- Falling snow: flakes spawn in a sheet above the camera and drift downwind
	local snowPart = emitterHolder(folder, "SnowEmitter", Vector3.new(140, 1, 140))
	local snowEmitter = Instance.new("ParticleEmitter")
	snowEmitter.Texture = SOFT
	snowEmitter.Color = ColorSequence.new(Color3.new(1, 1, 1))
	snowEmitter.LightEmission = 0.2
	snowEmitter.LightInfluence = 0.7
	snowEmitter.LockedToPart = false
	snowEmitter.EmissionDirection = Enum.NormalId.Bottom
	snowEmitter.SpreadAngle = Vector2.new(20, 20)
	snowEmitter.Lifetime = NumberRange.new(5, 7)
	snowEmitter.Speed = NumberRange.new(6, 11)
	snowEmitter.Acceleration = Vector3.new(WIND.X * 7, 0, WIND.Z * 7)
	snowEmitter.Rotation = NumberRange.new(0, 360)
	snowEmitter.RotSpeed = NumberRange.new(-30, 30)
	snowEmitter.Size = NumberSequence.new(0.55)
	snowEmitter.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.08, 0.2),
		NumberSequenceKeypoint.new(0.92, 0.2),
		NumberSequenceKeypoint.new(1, 1),
	})
	snowEmitter.Rate = 0
	snowEmitter.Enabled = false
	snowEmitter.Parent = snowPart

	-- Blowing dust: streaks of it fly past the camera, carried by the wind
	local dustPart = emitterHolder(folder, "DustEmitter", Vector3.new(150, 60, 1))
	local dustEmitter = Instance.new("ParticleEmitter")
	dustEmitter.Texture = SOFT
	dustEmitter.Color = ColorSequence.new(DUST_COLOR)
	dustEmitter.LightInfluence = 0.8
	dustEmitter.LockedToPart = false
	dustEmitter.EmissionDirection = Enum.NormalId.Front
	dustEmitter.SpreadAngle = Vector2.new(6, 6)
	dustEmitter.Lifetime = NumberRange.new(1.6, 2.4)
	dustEmitter.Speed = NumberRange.new(65, 95)
	dustEmitter.Rotation = NumberRange.new(0, 360)
	dustEmitter.RotSpeed = NumberRange.new(-60, 60)
	dustEmitter.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 4), NumberSequenceKeypoint.new(1, 9) })
	dustEmitter.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.15, 0.65),
		NumberSequenceKeypoint.new(0.85, 0.7),
		NumberSequenceKeypoint.new(1, 1),
	})
	dustEmitter.Rate = 0
	dustEmitter.Enabled = false
	dustEmitter.Parent = dustPart

	local pools = {
		dust = newPool(folder, DUST.count, "DustWall", false, Color3.fromRGB(190, 158, 112)),
		mist = newPool(folder, MIST.count, "MistBank", false, Color3.fromRGB(214, 222, 230)),
		deck = newPool(folder, SQUALL.count, "SquallCloud", false, Color3.fromRGB(150, 158, 170)),
		veil = newPool(folder, SQUALL.count, "SquallVeil", true, Color3.fromRGB(222, 232, 242)),
	}

	-- Places the walls, banks and squall clouds around the camera
	local function updatePools(position: Vector3)
		now.t = Climate.time()
		now.clock = Lighting.ClockTime
		now.wet = Wetness.get()

		local dustWanted = {}
		for _, c in cellsAround(position.X, position.Z, DUST, function(x, z, _, key)
			local amount = Climate.dustAt(Vector3.new(x, 0, z), now.t)
			if amount < DUST.min then
				return nil
			end
			return { key = key, x = x, z = z, amount = amount, score = amount }
		end) do
			local ground = Climate.ground(c.x, c.z)
			local h = 45 + 90 * c.amount
			table.insert(dustWanted, {
				key = c.key,
				position = Vector3.new(c.x, ground + h * 0.4, c.z),
				size = Vector3.new(DUST.cell * 1.7, h, DUST.cell * 1.7),
				transparency = 0.84 - 0.34 * c.amount,
			})
		end
		assign(pools.dust, dustWanted)

		local mistWanted = {}
		for _, c in cellsAround(position.X, position.Z, MIST, function(x, z, _, key)
			local amount = Climate.mistAt(Vector3.new(x, 0, z), now.t, now.clock, now.wet)
			if amount < MIST.min then
				return nil
			end
			return { key = key, x = x, z = z, amount = amount, score = amount }
		end) do
			local ground = Climate.ground(c.x, c.z)
			local h = 6 + 9 * c.amount
			table.insert(mistWanted, {
				key = c.key,
				position = Vector3.new(c.x, ground + 4 + h / 2, c.z),
				size = Vector3.new(MIST.cell * 1.9, h, MIST.cell * 1.9),
				transparency = 0.9 - 0.26 * c.amount,
			})
		end
		assign(pools.mist, mistWanted)

		local decks, veils = {}, {}
		for _, c in cellsAround(position.X, position.Z, SQUALL, function(x, z, _, key)
			local ground = Climate.ground(x, z)
			local amount = Climate.squallAt(Vector3.new(x, ground, z), now.t, now.clock)
			if amount < SQUALL.min then
				return nil
			end
			return { key = key, x = x, z = z, ground = ground, amount = amount, score = amount }
		end) do
			local top = c.ground + SQUALL.height
			local bottom = c.ground - 40
			table.insert(decks, {
				key = c.key,
				position = Vector3.new(c.x, top, c.z),
				size = Vector3.new(SQUALL.cell * 2.1, 20 + 12 * c.amount, SQUALL.cell * 2.1),
				transparency = 0.4 - 0.15 * c.amount,
			})
			table.insert(veils, {
				key = c.key,
				position = Vector3.new(c.x, (top + bottom) / 2, c.z),
				size = Vector3.new(top - bottom, 110, 110),
				rotation = CFrame.Angles(0, 0, math.pi / 2),
				transparency = 0.94 - 0.1 * c.amount,
			})
		end
		assign(pools.deck, decks)
		assign(pools.veil, veils)
	end

	local target = { dust = 0, snow = 0, mist = 0, frost = 0, wind = windVec }
	local sampleTimer, poolTimer, findTimer = 0, UPDATE_EVERY, 0
	local rainEmitter, hailEmitter = nil, nil
	local warned = false

	-- Runs just after StormVisuals, so what it sets for the fog and tint can be added to
	RunService:BindToRenderStep("BiomeVisuals", Enum.RenderPriority.Camera.Value + 3, function(dt)
		local camera = workspace.CurrentCamera
		local position = camera.CFrame.Position

		-- What's the weather at the camera? (checked 10 times a second)
		sampleTimer += dt
		if sampleTimer >= 0.1 then
			sampleTimer = 0
			local t = Climate.time()
			local clock = Lighting.ClockTime
			local wet = Wetness.get()

			local rain = StormInfo.intensityAt(position)
			target.snow = Climate.snowAt(position, rain, t, clock)
			target.dust = Climate.dustAt(position, t)
			target.mist = Climate.mistAt(position, t, clock, wet)

			local temp = Climate.temperatureAt(position.X, position.Z, position.Y, clock)
			state.temp = temp
			state.biome = Climate.name(position.X, position.Z)
			target.frost = Climate.frostAt(position, clock)
			target.wind = Climate.windVector(position.X, position.Z)

			local tags = {}
			if state.snow > 0.15 then
				table.insert(tags, "SNOW")
			end
			if state.dust > 0.15 then
				table.insert(tags, "DUST STORM")
			end
			if state.mist > 0.25 then
				table.insert(tags, "FOG")
			end
			if state.frost > 0.35 then
				table.insert(tags, "FROST")
			end
			state.summary = string.format("%s  %d°C", string.upper(state.biome), math.floor(temp + 0.5))
				.. (if #tags > 0 then "  " .. table.concat(tags, " + ") else "")
		end

		-- Fade the weather around you in and out smoothly
		local k = math.min(dt * FOLLOW, 1)
		state.dust += (target.dust - state.dust) * k
		state.snow += (target.snow - state.snow) * k
		state.mist += (target.mist - state.mist) * k
		state.frost += (target.frost - state.frost) * math.min(dt * 0.4, 1) -- frost forms and melts slowly
		windVec = windVec:Lerp(target.wind, math.min(dt * 1.5, 1))
		local speed = windVec.Magnitude
		local windDir = if speed > 0.05 then windVec / speed else WIND
		state.windDir, state.windSpeed = windDir, speed

		-- Particles
		snowPart.CFrame = CFrame.new(position + Vector3.new(0, 45, 0))
		snowEmitter.Rate = SNOW_RATE * state.snow
		snowEmitter.Acceleration = Vector3.new(windDir.X, 0, windDir.Z) * (7 * math.clamp(speed / 5, 0.4, 3))
		snowEmitter.Enabled = state.snow > 0.03

		local origin = position + Vector3.new(0, 8, 0)
		dustPart.CFrame = CFrame.lookAt(origin - windDir * 70, origin)
		dustEmitter.Rate = DUST_RATE * state.dust
		dustEmitter.Enabled = state.dust > 0.03

		-- Snow replaces the storm's rain and hail (StormVisuals names its two emitters)
		findTimer += dt
		if (not rainEmitter or not rainEmitter.Parent) and findTimer > 1 then
			findTimer = 0
			local holder = camera:FindFirstChild("RainEmitter")
			rainEmitter = holder and holder:FindFirstChild("Rain")
			hailEmitter = holder and holder:FindFirstChild("Hail")
		end
		if rainEmitter and rainEmitter.Parent then
			rainEmitter.Rate *= 1 - state.snow
		end
		if hailEmitter and hailEmitter.Parent then
			hailEmitter.Rate *= 1 - state.snow
		end

		-- Screen tint: dusty and dim, or bright and blue-white
		grade.TintColor = Color3.new(1, 1, 1):Lerp(DUST_TINT, state.dust * 0.8):Lerp(SNOW_TINT, state.snow * 0.6):Lerp(Color3.fromRGB(225, 238, 255), state.frost * 0.3)		
		grade.Brightness = -0.1 * state.dust + 0.05 * state.snow - 0.03 * state.mist
		grade.Saturation = -0.22 * state.dust - 0.22 * state.snow
		grade.Contrast = -0.06 * state.dust - 0.04 * state.mist

		-- Fog: added on top of whatever the storm set this frame
		local atmosphere = Lighting:FindFirstChildOfClass("Atmosphere")
		if atmosphere then
			atmosphere.Density = math.min(atmosphere.Density + 0.45 * state.dust + 0.22 * state.snow + 0.3 * state.mist, 0.95)
			atmosphere.Haze = math.min(atmosphere.Haze + 3 * state.dust + 1.2 * state.snow + 1.6 * state.mist, 10)
			atmosphere.Color = atmosphere.Color
				:Lerp(DUST_COLOR, state.dust * 0.85)
				:Lerp(SNOW_COLOR, state.snow * 0.6)
				:Lerp(MIST_COLOR, state.mist * 0.55)
			atmosphere.Decay = atmosphere.Decay:Lerp(DUST_DECAY, state.dust * 0.8):Lerp(SNOW_DECAY, state.snow * 0.5)
		end

		-- The grass and trees lean the way the surface wind blows, harder in a dust storm
		local wind = workspace.GlobalWind
		if wind.Magnitude < 70 then
			local mag = math.max(math.sqrt(wind.X ^ 2 + wind.Z ^ 2), speed * 1.2)
			workspace.GlobalWind = Vector3.new(windDir.X * mag, wind.Y, windDir.Z * mag)
				+ windDir * (35 * state.dust + 10 * state.snow)
		end

		-- The world's dust walls, mist banks and squall clouds
		poolTimer += dt
		if poolTimer >= UPDATE_EVERY then
			poolTimer = 0
			local ok, err = pcall(updatePools, position)
			if not ok and not warned then
				warned = true
				warn("[BiomeVisuals] " .. tostring(err))
			end
		end
		for _, slots in pools do
			animate(slots, dt)
		end
	end)
end

return BiomeVisuals