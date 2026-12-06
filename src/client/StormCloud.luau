local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local StormInfo = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("StormInfo"))

local StormCloud = {}

local CLOUD_BASE = 240 -- height of the underside, in studs
local SHAFT_BOTTOM = -90 -- rain columns reach below the terrain so they never end in mid-air

local TONE_FORMING = Color3.fromRGB(150, 156, 166) -- puffs start out lighter and darken as the storm grows
local FLASH_COLOR = Color3.fromRGB(190, 205, 255)

function StormCloud.start()
	local folder = Instance.new("Folder")
	folder.Name = "StormCloud"

	local puffs = {}
	local shafts = {}
	local allParts = {}
	local frames = {}
	local built = { kind = nil, seed = nil, radius = nil, stretch = nil }
	local shaftTop = CLOUD_BASE + 8

	-- Builds the cloud for one storm. Called again whenever a new storm appears.
	local function build(storm)
		folder:ClearAllChildren()
		table.clear(puffs)
		table.clear(shafts)

		local layout = StormInfo.layout(storm)
		local R, S = storm.radius, storm.stretch
		local L = R * S
		local k = math.clamp(R / 120, 0.8, 2.4) -- puffs grow with the storm
		local ks = math.sqrt(k)
		local rng = Random.new(storm.seed)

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

		-- r is to the storm's right and f is along its path, both in studs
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
		local bellyWidth = 65 * k
		local bellyCount = math.clamp(math.floor(math.pi * R * L / (bellyWidth * bellyWidth * 0.6)), 16, 60)
		for _ = 1, bellyCount do
			local r, f = StormInfo.randomPoint(storm, rng, 0.9)
			local width = rng:NextNumber(50, 85) * k
			addPuff(
				"belly",
				r,
				f,
				CLOUD_BASE + rng:NextNumber(0, 18),
				width,
				rng:NextNumber(18, 28) * ks,
				width * rng:NextNumber(0.8, 1.15),
				rng:NextNumber(50, 62)
			)
		end

		-- Towers: rings of puffs that get narrower and brighter toward the top
		local topHeight = 0
		for _, tower in layout.towers do
			topHeight = math.max(topHeight, tower.height)
			local step = tower.height / math.max(tower.levels - 1, 1)
			local perLevel = if tower.levels <= 3 then 3 else 4

			for level = 0, tower.levels - 1 do
				local t = if tower.levels > 1 then level / (tower.levels - 1) else 0
				local height = CLOUD_BASE + 20 + t * tower.height
				local ring = tower.rad * (1.6 - 0.85 * t)
				local width = tower.rad * (2.4 - 1.0 * t)
				local thickness = math.min(step * 1.15, tower.rad * 1.6) + tower.rad * 0.25

				for i = 1, perLevel do
					local angle = (i / perLevel + level * 0.17) * math.pi * 2 + rng:NextNumber(-0.3, 0.3)
					addPuff(
						"tower",
						tower.r + math.sin(angle) * ring,
						tower.f + tower.lean * t + math.cos(angle) * ring,
						height + rng:NextNumber(-4, 4),
						width,
						thickness,
						width * rng:NextNumber(0.85, 1.1),
						62 + t * 56 + rng:NextNumber(-4, 4)
					)
				end
			end

			-- Overshooting top: a small bright dome pushing above the tower
			if tower.dome then
				for _ = 1, 2 do
					addPuff(
						"tower",
						tower.r + rng:NextNumber(-0.12, 0.12) * tower.rad,
						tower.f + tower.lean + tower.rad * 0.5 + rng:NextNumber(-0.12, 0.12) * tower.rad,
						CLOUD_BASE + 20 + tower.height + 26,
						tower.rad * 0.55,
						tower.rad * 0.45,
						tower.rad * 0.55,
						128
					)
				end
			end
		end

		-- Anvil: pale and flat, spreading out ahead of the towers
		local anvilHeight = CLOUD_BASE + 20 + topHeight * 0.95
		for _, a in layout.anvil do
			addPuff(
				"anvil",
				a.r,
				a.f,
				anvilHeight + rng:NextNumber(-8, 8),
				a.w,
				rng:NextNumber(10, 16) * ks,
				a.w * rng:NextNumber(0.8, 1.1),
				rng:NextNumber(108, 128)
			)
		end

		-- Wall cloud: a dark lowered lump (only supercells have one)
		if layout.wall and layout.wall.cloud then
			for _ = 1, 4 do
				local width = rng:NextNumber(30, 44) * k
				addPuff(
					"wall",
					layout.wall.r + rng:NextNumber(-16, 16) * k,
					layout.wall.f + rng:NextNumber(-16, 16) * k,
					CLOUD_BASE - 30 + rng:NextNumber(0, 10),
					width,
					rng:NextNumber(14, 20) * ks,
					width * rng:NextNumber(0.85, 1.1),
					rng:NextNumber(34, 44)
				)
			end
		end

		-- Shelf cloud: long horizontal puffs along the gust front, each turned to follow its curve
		for _, s in layout.shelf do
			addPuff(
				"shelf",
				s.r,
				s.f,
				CLOUD_BASE - 8 + rng:NextNumber(0, 8),
				s.len,
				15 * ks,
				s.len * 0.45,
				rng:NextNumber(74, 84),
				s.yaw
			)
		end

		-- Rain shafts: columns that show where each kind of rain is falling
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

		for _ = 1, 3 do
			local r, f = StormInfo.randomPoint(storm, rng, 0.7)
			addShaft(r, f, rng:NextNumber(36, 60) * k, Color3.fromRGB(150, 165, 185), 0.94)
		end
		for _, c in layout.rain do
			addShaft(c.r, c.f, c.rad * 2 * 1.1, Color3.fromRGB(105, 118, 138), 0.9)
			if c.heavy then
				addShaft(c.r, c.f, c.rad * 2 * 0.65, Color3.fromRGB(80, 92, 112), 0.8)
			end
		end
		for _, c in layout.hail do
			addShaft(c.r, c.f, c.rad * 2 * 0.7, Color3.fromRGB(208, 232, 226), 0.8)
		end

		-- Everything gets moved together once per frame
		allParts = {}
		for _, puff in puffs do
			table.insert(allParts, puff.part)
		end
		for _, shaft in shafts do
			table.insert(allParts, shaft.part)
		end
		frames = table.create(#allParts)
	end

	-- A lightning strike lights up the puffs near it
	task.spawn(function()
		local strikeEvent = ReplicatedStorage:WaitForChild("LightningStrike")
		strikeEvent.OnClientEvent:Connect(function(ground: Vector3)
			for _, puff in puffs do
				local position = puff.part.Position
				local distance = Vector2.new(position.X - ground.X, position.Z - ground.Z).Magnitude
				local strength = math.clamp(1 - distance / 160, 0, 1)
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

		-- A new storm, or a different shape: build its cloud
		if built.kind ~= storm.kind or built.seed ~= storm.seed or built.radius ~= storm.radius or built.stretch ~= storm.stretch then
			build(storm)
			built.kind, built.seed, built.radius, built.stretch = storm.kind, storm.seed, storm.radius, storm.stretch
			lastIntensity = -1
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