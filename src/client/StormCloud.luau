local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local StormInfo = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("StormInfo"))

local StormCloud = {}

local SEED = 11 -- change for a different cloud shape
local CLOUD_BASE = 130 -- height of the underside, in studs
local SHAFT_BOTTOM = -90 -- rain columns reach below the terrain so they never end in mid-air

local TONE_FORMING = Color3.fromRGB(150, 156, 166) -- puffs start out lighter and darken as the storm grows
local FLASH_COLOR = Color3.fromRGB(190, 205, 255)

local function lerp(a: number, b: number, t: number): number
	return a + (b - a) * t
end

function StormCloud.start()
	local radius = StormInfo.get().radius
	local zones = StormInfo.ZONES
	local rng = Random.new(SEED)

	local folder = Instance.new("Folder")
	folder.Name = "StormCloud"

	local function newPart(): Part
		local part = Instance.new("Part")
		part.Anchored = true
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.CastShadow = false
		part.TopSurface = Enum.SurfaceType.Smooth
		part.BottomSurface = Enum.SurfaceType.Smooth
		part.Parent = folder
		return part
	end

	-- Positions are in the storm's own frame: r is to its right, f is toward its direction of travel
	local puffs = {}
	local function addPuff(group: string, r: number, f: number, height: number, width: number, thickness: number, depth: number, shade: number, yaw: number?)
		local part = newPart()
		part.Name = "Puff_" .. group
		part.Material = Enum.Material.SmoothPlastic

		local mesh = Instance.new("SpecialMesh")
		mesh.MeshType = Enum.MeshType.Sphere
		mesh.Parent = part

		table.insert(puffs, {
			part = part,
			group = group,
			r = r,
			f = f,
			h = height,
			size = Vector3.new(width, thickness, depth),
			color = Color3.fromRGB(shade, shade + 4, shade + 14),
			yaw = yaw or 0,
			phase = rng:NextNumber(0, math.pi * 2),
			flash = 0,
			lit = false,
		})
	end

	-- Dark flat underbelly over the whole footprint
	for _ = 1, 22 do
		local angle = rng:NextNumber(0, math.pi * 2)
		local distance = radius * 0.85 * math.sqrt(rng:NextNumber())
		local width = rng:NextNumber(50, 85)
		addPuff(
			"belly",
			math.sin(angle) * distance,
			math.cos(angle) * distance,
			CLOUD_BASE + rng:NextNumber(0, 18),
			width,
			rng:NextNumber(18, 28),
			width * rng:NextNumber(0.8, 1.15),
			rng:NextNumber(50, 62)
		)
	end

	-- The main tower rises above the updraft, leaning slightly forward and getting brighter toward the top
	local updraft = zones.updraft
	for level = 0, 4 do
		local height = CLOUD_BASE + 22 + level * 30
		local ring = 38 - level * 5
		local width = 58 - level * 6
		local lean = level * 0.03 * radius

		for i = 1, 4 do
			local angle = (i / 4 + level * 0.17) * math.pi * 2 + rng:NextNumber(-0.3, 0.3)
			addPuff(
				"tower",
				updraft.right * radius + math.sin(angle) * ring,
				updraft.forward * radius + lean + math.cos(angle) * ring,
				height + rng:NextNumber(-4, 4),
				width,
				34,
				width * rng:NextNumber(0.85, 1.1),
				62 + level * 14 + rng:NextNumber(-4, 4)
			)
		end
	end

	-- Overshooting top: a small bright dome pushing above the tower
	for _ = 1, 2 do
		addPuff(
			"tower",
			updraft.right * radius + rng:NextNumber(-6, 6),
			updraft.forward * radius + 0.12 * radius + rng:NextNumber(-6, 6),
			CLOUD_BASE + 166,
			26,
			22,
			26,
			128
		)
	end

	-- Anvil: pale and flat, fanning out ahead of the tower
	for _ = 1, 14 do
		local fraction = rng:NextNumber()
		local f = (updraft.forward + (1.0 - updraft.forward) * fraction) * radius
		local r = updraft.right * radius * (1 - fraction) + rng:NextNumber(-1, 1) * radius * (0.25 + 0.5 * fraction)
		local width = rng:NextNumber(60, 100)
		addPuff(
			"anvil",
			r,
			f,
			CLOUD_BASE + rng:NextNumber(118, 138),
			width,
			rng:NextNumber(10, 16),
			width * rng:NextNumber(0.8, 1.1),
			rng:NextNumber(108, 128)
		)
	end

	-- Wall cloud: a dark lowered lump hanging below the updraft
	for _ = 1, 4 do
		local width = rng:NextNumber(30, 44)
		addPuff(
			"wall",
			updraft.right * radius + rng:NextNumber(-16, 16),
			updraft.forward * radius + 0.12 * radius + rng:NextNumber(-16, 16),
			CLOUD_BASE - 30 + rng:NextNumber(0, 10),
			width,
			rng:NextNumber(14, 20),
			width * rng:NextNumber(0.85, 1.1),
			rng:NextNumber(34, 44)
		)
	end

	-- Shelf cloud: long horizontal puffs along the gust front, each turned to follow the arc
	for step = -4, 4 do
		local angle = math.rad(step * 17.5)
		addPuff(
			"shelf",
			math.sin(angle) * radius * 0.85,
			math.cos(angle) * radius * 0.85,
			CLOUD_BASE - 8 + rng:NextNumber(0, 8),
			58,
			15,
			26,
			rng:NextNumber(74, 84),
			-angle
		)
	end

	-- Rain shafts: columns that show where each kind of rain is falling
	local shafts = {}
	local shaftTop = CLOUD_BASE + 8
	local function addShaft(r: number, f: number, diameter: number, color: Color3, baseTransparency: number)
		local part = newPart()
		part.Name = "RainShaft"
		part.Shape = Enum.PartType.Cylinder
		part.Material = Enum.Material.SmoothPlastic
		part.Color = color
		part.Transparency = 1
		part.Size = Vector3.new(shaftTop - SHAFT_BOTTOM, diameter, diameter)
		table.insert(shafts, { part = part, r = r, f = f, base = baseTransparency })
	end

	-- Light rain around the edges
	for _ = 1, 3 do
		local angle = rng:NextNumber(0, math.pi * 2)
		local distance = radius * 0.65 * math.sqrt(rng:NextNumber())
		addShaft(
			math.sin(angle) * distance,
			math.cos(angle) * distance,
			rng:NextNumber(36, 60),
			Color3.fromRGB(150, 165, 185),
			0.94
		)
	end

	-- Heavy rain core: a wide dark column with a denser one inside it
	local rain = zones.rain
	addShaft(rain.right * radius, rain.forward * radius, rain.radius * radius * 2 * 1.1, Color3.fromRGB(105, 118, 138), 0.9)
	addShaft(rain.right * radius, rain.forward * radius, rain.radius * radius * 2 * 0.65, Color3.fromRGB(80, 92, 112), 0.8)

	-- Hail core: pale and slightly green
	local hail = zones.hail
	addShaft(hail.right * radius, hail.forward * radius, hail.radius * radius * 2 * 0.7, Color3.fromRGB(208, 232, 226), 0.8)

	-- Everything gets moved together once per frame
	local allParts = {}
	for _, puff in puffs do
		table.insert(allParts, puff.part)
	end
	for _, shaft in shafts do
		table.insert(allParts, shaft.part)
	end
	local frames = table.create(#allParts)

	-- A lightning strike lights up the puffs near it
	task.spawn(function()
		local strikeEvent = ReplicatedStorage:WaitForChild("LightningStrike")
		strikeEvent.OnClientEvent:Connect(function(ground: Vector3)
			for _, puff in puffs do
				local position = puff.part.Position
				local distance = Vector2.new(position.X - ground.X, position.Z - ground.Z).Magnitude
				local strength = math.clamp(1 - distance / 120, 0, 1)
				puff.flash = math.max(puff.flash, strength, 0.2)
			end
		end)
	end)

	local center: Vector3? = nil
	local shown = false
	local lastIntensity = -1

	RunService.RenderStepped:Connect(function(dt)
		local storm = StormInfo.get()
		local intensity = storm.intensity
		local visible = intensity > 0.02

		if visible ~= shown then
			shown = visible
			folder.Parent = if visible then workspace else nil
		end
		if not visible then
			center = nil
			return
		end

		-- Glide toward the storm's published position (it updates 10 times a second)
		local target = Vector3.new(storm.center.X, 0, storm.center.Z)
		center = if center then center:Lerp(target, math.min(dt * 3, 1)) else target

		-- The whole cloud faces the way the storm is travelling
		local yaw = math.atan2(-storm.direction.X, -storm.direction.Z)
		local stormFrame = CFrame.new(center) * CFrame.Angles(0, yaw, 0)

		local time = os.clock()
		local growth = intensity ^ 0.6
		local spread = 0.4 + 0.6 * growth
		local heightScale = 0.3 + 0.7 * growth
		local sizeScale = 0.2 + 0.8 * growth
		local anvilGrowth = math.clamp((intensity - 0.5) / 0.5, 0, 1)
		local wallGrowth = math.clamp((intensity - 0.4) / 0.4, 0, 1)

		-- Sizes and colors only need redoing when the storm's strength has actually moved
		local changed = false
		if math.abs(intensity - lastIntensity) > 0.001 then
			changed = true
			lastIntensity = intensity
		end

		for index, puff in puffs do
			local height = CLOUD_BASE + (puff.h - CLOUD_BASE) * heightScale + math.sin(time * 0.3 + puff.phase) * 2.5
			frames[index] = stormFrame * CFrame.new(puff.r * spread, height, -puff.f * spread) * CFrame.Angles(0, puff.yaw, 0)

			if changed then
				local scale = sizeScale
				if puff.group == "anvil" then
					scale *= math.max(anvilGrowth, 0.02)
				elseif puff.group == "wall" then
					scale *= math.max(wallGrowth, 0.02)
				end
				puff.part.Size = puff.size * scale
			end

			-- Color: lighter while forming, darker at full strength, brightened by lightning
			if puff.flash > 0.01 then
				puff.flash = math.max(puff.flash - dt * 3.5, 0)
				local tone = puff.color:Lerp(TONE_FORMING, (1 - intensity) * 0.7)
				puff.part.Color = tone:Lerp(FLASH_COLOR, puff.flash)

				local glowing = puff.flash > 0.5
				if glowing ~= puff.lit then
					puff.lit = glowing
					puff.part.Material = if glowing then Enum.Material.Neon else Enum.Material.SmoothPlastic
				end
			elseif changed or puff.lit then
				puff.lit = false
				puff.part.Material = Enum.Material.SmoothPlastic
				puff.part.Color = puff.color:Lerp(TONE_FORMING, (1 - intensity) * 0.7)
			end
		end

		-- Rain shafts fade in as the storm builds
		local fade = math.clamp((intensity - 0.3) / 0.4, 0, 1)
		for index, shaft in shafts do
			frames[#puffs + index] = stormFrame
				* CFrame.new(shaft.r * spread, (shaftTop + SHAFT_BOTTOM) / 2, -shaft.f * spread)
				* CFrame.Angles(0, 0, math.pi / 2)
			shaft.part.Transparency = 1 - (1 - shaft.base) * fade
		end

		workspace:BulkMoveTo(allParts, frames, Enum.BulkMoveMode.FireCFrameChanged)
	end)
end

return StormCloud