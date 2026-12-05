local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local StormInfo = require(ReplicatedStorage.Shared.StormInfo)
local Hull = require(script.Parent.Hull)

local Vegetation = {}

-- Scattering
local SEED = 21 -- change for a different layout
local TREES = 170
local BUSHES = 260
local SHRUBS = 380
local MAP_LIMIT = 420 -- keep plants inside the map edge
local START_CLEAR = 70 -- keep the rover parking area open (centered on 0, -10)
local SITE_CLEAR = 16 -- keep ground around survey beacons open
local TREE_SPACING = 9
local BUSH_SPACING = 4

-- Tornado
local RIP_RADIUS = { tree = 40, bush = 60, shrub = 78 } -- how far from the funnel each kind gets torn out
local RIP_MIN_STRENGTH = 0.75 -- the funnel has to be on the ground
local RELEASE_BELOW = 0.25 -- debris is let go once the tornado is this weak
local MAX_AIRBORNE = 70 -- cap on plants in the air at once
local RIP_PER_TICK = 3 -- how many get torn out at a time
local TICK = 0.15 -- seconds between rip checks
local ORBIT_SPEED = 42 -- how fast debris circles the funnel
local CLIMB_SPEED = 30 -- how fast it rises
local CEILING = 90 -- height where debris stops climbing
local MAX_AGE = 28 -- longest a plant stays caught up
local FALL_TIME = 8 -- seconds a released plant lies around before disappearing
local REGROW_TIME = 150 -- seconds until a torn-out plant grows back

-- Impacts on rovers
local HIT_RADIUS = { tree = 9, bush = 7, shrub = 5.5 } -- how close debris has to get to the rover's center
local HIT_DAMAGE = { tree = 22, bush = 9, shrub = 4 } -- hull damage at the reference speed
local HIT_MIN_SPEED = 20 -- debris slower than this (relative to the rover) is harmless
local HIT_REF_SPEED = 50 -- the speed at which damage equals the numbers above
local HIT_BOUNCE = 25 -- how hard a plant is knocked away when it hits

local BARK = Color3.fromRGB(92, 66, 44)
local GRASS = Enum.Material.Grass

local folder = Instance.new("Folder")
local plants = {}

local function shade(rng: Random, r: number, g: number, b: number, spread: number): Color3
	local d = rng:NextNumber(-spread, spread)
	return Color3.fromRGB(math.clamp(r + d, 0, 255), math.clamp(g + d * 1.2, 0, 255), math.clamp(b + d * 0.6, 0, 255))
end

-- Adds one part to a plant. shape: "sphere" (an ellipsoid), "cylinder" (stands upright) or nil (a block)
local function addPart(
	model: Model,
	base: CFrame,
	offset: CFrame,
	size: Vector3,
	color: Color3,
	material: Enum.Material,
	shape: string?,
	solid: boolean?
): Part
	local part = Instance.new("Part")
	part.Anchored = true
	part.CanCollide = solid == true
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Material = material
	part.Color = color
	part.Size = size

	if shape == "cylinder" then
		part.Shape = Enum.PartType.Cylinder
		part.CFrame = base * offset * CFrame.Angles(0, 0, math.pi / 2)
	else
		part.CFrame = base * offset
		if shape == "sphere" then
			local mesh = Instance.new("SpecialMesh")
			mesh.MeshType = Enum.MeshType.Sphere
			mesh.Parent = part
		end
	end

	part.Parent = model
	return part
end

local function buildTree(rng: Random, model: Model, base: CFrame)
	local height = rng:NextNumber(12, 18)
	local width = height * rng:NextNumber(0.09, 0.12)

	-- The trunk is the only solid part, and the first part, so it anchors the rest of the plant
	addPart(model, base, CFrame.new(0, height / 2 - 0.8, 0), Vector3.new(height, width, width), BARK, Enum.Material.Wood, "cylinder", true)

	if rng:NextNumber() < 0.55 then
		-- Conifer: three stacked layers getting narrower toward the top
		for layer = 0, 2 do
			local w = rng:NextNumber(8, 10.5) * (1 - layer * 0.3)
			addPart(
				model,
				base,
				CFrame.new(0, height * (0.45 + layer * 0.2), 0),
				Vector3.new(w, height * 0.34, w),
				shade(rng, 34, 92, 50, 10),
				GRASS,
				"sphere"
			)
		end
	else
		-- Broadleaf: a rounded canopy made of overlapping lobes
		local w = rng:NextNumber(12, 15)
		addPart(model, base, CFrame.new(0, height + 1.5, 0), Vector3.new(w, w * 0.8, w), shade(rng, 62, 120, 48, 12), GRASS, "sphere")
		for _ = 1, 2 do
			local angle = rng:NextNumber(0, math.pi * 2)
			local s = w * rng:NextNumber(0.6, 0.75)
			addPart(
				model,
				base,
				CFrame.new(math.cos(angle) * w * 0.35, height + rng:NextNumber(-0.5, 1.2), math.sin(angle) * w * 0.35),
				Vector3.new(s, s * 0.8, s),
				shade(rng, 62, 120, 48, 12),
				GRASS,
				"sphere"
			)
		end
	end
end

local function buildBush(rng: Random, model: Model, base: CFrame)
	for i = 1, 3 do
		local s = rng:NextNumber(2.8, 4.4)
		local angle = rng:NextNumber(0, math.pi * 2)
		local spread = if i == 1 then 0 else s * 0.5
		addPart(
			model,
			base,
			CFrame.new(math.cos(angle) * spread, s * 0.35, math.sin(angle) * spread),
			Vector3.new(s, s * 0.8, s),
			shade(rng, 48, 108, 46, 14),
			GRASS,
			"sphere"
		)
	end
end

local function buildShrub(rng: Random, model: Model, base: CFrame)
	local dry = rng:NextNumber() < 0.3
	local color = if dry then shade(rng, 128, 114, 64, 12) else shade(rng, 86, 118, 58, 12)
	for _ = 1, 2 do
		local s = rng:NextNumber(1.6, 2.8)
		addPart(
			model,
			base,
			CFrame.new(rng:NextNumber(-0.6, 0.6), s * 0.3, rng:NextNumber(-0.6, 0.6)),
			Vector3.new(s, s * 0.6, s),
			color,
			GRASS,
			"sphere"
		)
	end
end

local BUILDERS = { tree = buildTree, bush = buildBush, shrub = buildShrub }

-- Builds (or rebuilds) one plant from its saved record
local function buildPlant(plant)
	local model = Instance.new("Model")
	model.Name = plant.kind

	BUILDERS[plant.kind](Random.new(plant.seed), model, plant.base)

	-- Weld everything to the first part, so a plant moves as one piece when it's torn out
	local primary = model:FindFirstChildWhichIsA("BasePart") :: BasePart
	model.PrimaryPart = primary
	for _, child in model:GetChildren() do
		if child:IsA("BasePart") and child ~= primary then
			local weld = Instance.new("WeldConstraint")
			weld.Part0 = primary
			weld.Part1 = child
			weld.Parent = child
		end
	end

	model.Parent = folder
	plant.model = model
end

-- Scatters the vegetation across the map. Run once after the terrain and survey sites exist.
function Vegetation.create()
	if folder.Parent then
		return
	end
	folder.Name = "Vegetation"
	folder.Parent = workspace

	local rng = Random.new(SEED)

	-- Only the terrain counts as ground when placing a plant
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { workspace.Terrain }

	local avoid = {}
	local sites = workspace:FindFirstChild("Sites")
	if sites then
		for _, beacon in sites:GetChildren() do
			if beacon:IsA("BasePart") then
				table.insert(avoid, Vector2.new(beacon.Position.X, beacon.Position.Z))
			end
		end
	end

	local placed = { tree = {}, bush = {} }
	local built = 0

	-- Finds a spot for one plant. clump > 0 makes plants gather into patches instead of spreading evenly.
	local function place(kind: string, minUp: number, spacing: number, clump: number)
		for _ = 1, 60 do
			local x = rng:NextNumber(-MAP_LIMIT, MAP_LIMIT)
			local z = rng:NextNumber(-MAP_LIMIT, MAP_LIMIT)
			local spot = Vector2.new(x, z)

			if (spot - Vector2.new(0, -10)).Magnitude < START_CLEAR then
				continue
			end

			local nearSite = false
			for _, point in avoid do
				if (spot - point).Magnitude < SITE_CLEAR then
					nearSite = true
					break
				end
			end
			if nearSite then
				continue
			end

			-- Patches: some areas are dense with plants and others are open
			if clump > 0 then
				local density = math.clamp(math.noise(x / 85, z / 85, 3.3) + 0.55, 0, 1)
				if rng:NextNumber() > density ^ clump then
					continue
				end
			end

			local crowded = false
			local list = placed[kind]
			if list then
				for _, other in list do
					if (spot - other).Magnitude < spacing then
						crowded = true
						break
					end
				end
			end
			if crowded then
				continue
			end

			local hit = workspace:Raycast(Vector3.new(x, 200, z), Vector3.new(0, -400, 0), params)
			if hit and hit.Material == Enum.Material.Grass and hit.Normal.Y >= minUp then
				if list then
					table.insert(list, spot)
				end

				local plant = {
					kind = kind,
					seed = rng:NextInteger(1, 1000000),
					base = CFrame.new(hit.Position) * CFrame.Angles(0, rng:NextNumber(0, math.pi * 2), 0),
					state = "rooted",
					model = nil,
				}
				buildPlant(plant)
				table.insert(plants, plant)

				built += 1
				if built % 20 == 0 then
					task.wait()
				end
				return
			end
		end
	end

	for _ = 1, TREES do
		place("tree", 0.9, TREE_SPACING, 1.3)
	end
	for _ = 1, BUSHES do
		place("bush", 0.82, BUSH_SPACING, 0.8)
	end
	for _ = 1, SHRUBS do
		place("shrub", 0.75, 0, 0)
	end
end

-- Makes tornadoes tear plants out of the ground. Run once.
function Vegetation.start()
	local rng = Random.new()
	local airborne = {}
	local timer = 0

	local function scheduleRegrow(plant)
		plant.model = nil
		plant.state = "gone"
		task.delay(REGROW_TIME, function()
			if folder.Parent then
				plant.state = "rooted"
				buildPlant(plant)
			end
		end)
	end

	-- Pulls a plant out of the ground
	local function rip(plant)
		local model = plant.model
		if not model or not model.PrimaryPart then
			return
		end

		plant.state = "airborne"
		local primary = model.PrimaryPart

		for _, part in model:GetDescendants() do
			if part:IsA("BasePart") then
				part.Anchored = false
				part.CanCollide = false
			end
		end

		-- The server steers the debris itself, so it behaves the same for everyone
		pcall(function()
			primary:SetNetworkOwner(nil)
		end)
		primary.AssemblyLinearVelocity = Vector3.new(rng:NextNumber(-8, 8), 18, rng:NextNumber(-8, 8))

		table.insert(airborne, {
			plant = plant,
			model = model,
			primary = primary,
			age = 0,
			extra = rng:NextNumber(2, 14),
			climb = rng:NextNumber(0.6, 1.2),
			groundY = plant.base.Position.Y,
            hasHit = false,
			spin = Vector3.new(rng:NextNumber(-4, 4), rng:NextNumber(-4, 4), rng:NextNumber(-4, 4)),
		})
	end

	-- Stops steering a plant: it falls, lies around for a while, and then disappears
	local function letGo(item)
		item.primary.CanCollide = true
		Debris:AddItem(item.model, FALL_TIME)
		scheduleRegrow(item.plant)
	end

	RunService.Heartbeat:Connect(function(dt)
		local tornado = StormInfo.tornado()
		local center = tornado.position

		-- Tear out plants near the funnel, closest first
		timer += dt
		if tornado.strength >= RIP_MIN_STRENGTH and timer >= TICK then
			timer = 0

			if #airborne < MAX_AIRBORNE then
				local candidates = {}
				for _, plant in plants do
					if plant.state == "rooted" then
						local position = plant.base.Position
						local distance = Vector2.new(position.X - center.X, position.Z - center.Z).Magnitude
						local reach = RIP_RADIUS[plant.kind] * tornado.strength
						if distance < reach then
							table.insert(candidates, { plant = plant, score = distance / reach })
						end
					end
				end

				table.sort(candidates, function(a, b)
					return a.score < b.score
				end)

				for i = 1, math.min(#candidates, RIP_PER_TICK, MAX_AIRBORNE - #airborne) do
					rip(candidates[i].plant)
				end
			end
		end

		-- Spin everything that's been torn out up the funnel
		for index = #airborne, 1, -1 do
			local item = airborne[index]
			local primary = item.primary

			if not primary.Parent then
				table.remove(airborne, index)
				scheduleRegrow(item.plant)
			else
				item.age += dt

				if tornado.strength < RELEASE_BELOW or item.age > MAX_AGE then
					table.remove(airborne, index)
					letGo(item)
				else
					local position = primary.Position
					local offset = Vector3.new(position.X - center.X, 0, position.Z - center.Z)
					local distance = math.max(offset.Magnitude, 1)
					local radial = offset / distance
					local tangent = Vector3.new(-radial.Z, 0, radial.X)

					-- The funnel widens with height, so debris spirals outward as it climbs
					local height = position.Y - item.groundY
					local orbit = 6 + height * 0.3 + item.extra
					local radialSpeed = math.clamp((orbit - distance) * 1.5, -45, 45)
					local up = if height < CEILING then CLIMB_SPEED * item.climb else math.clamp((CEILING - height) * 0.8, -20, 0)

					local wanted = tangent * ORBIT_SPEED + radial * radialSpeed + Vector3.yAxis * up
					primary.AssemblyLinearVelocity = primary.AssemblyLinearVelocity:Lerp(wanted, math.min(dt * 3, 1))
					primary.AssemblyAngularVelocity = item.spin

                    
					-- Smash into a rover? The plant breaks away and the rover takes the damage
					local kind = item.plant.kind
					for rover in Hull.rovers do
						local chassis = rover.PrimaryPart
						if chassis and (chassis.Position - primary.Position).Magnitude < HIT_RADIUS[kind] then
							local relative = primary.AssemblyLinearVelocity - chassis.AssemblyLinearVelocity
							local speed = relative.Magnitude
							if speed >= HIT_MIN_SPEED then
								Hull.Impact:Fire(rover, HIT_DAMAGE[kind] * math.clamp(speed / HIT_REF_SPEED, 0.6, 2))

								-- Knock the plant away from the rover, then let it fall
								local away = (primary.Position - chassis.Position) * Vector3.new(1, 0, 1)
								local direction = if away.Magnitude > 0.1 then away.Unit else Vector3.xAxis
								primary.AssemblyLinearVelocity = direction * HIT_BOUNCE + Vector3.new(0, 14, 0)

								table.remove(airborne, index)
								letGo(item)
								break
							end
						end
					end

				end
			end
		end
	end)
end

return Vegetation