local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local StormInfo = require(Shared:WaitForChild("StormInfo"))
local EFScale = require(Shared:WaitForChild("EFScale"))

local Tornado = {}

local SEED = 5
local LEVELS = 14 -- funnel levels (more = smoother funnel)
local ORBITERS = 3 -- swirling puffs per level
local CHUNKS = 26 -- flying debris
local DUST_PUFFS = 10 -- ground dust cloud

local TOP_HEIGHT = 210 -- where the funnel meets the wall cloud
local SHAKE_RANGE = 170 -- studs from an EF2 where the camera starts to shake (bigger tornadoes reach further)
local MAX_SHAKE = 0.07

-- Only the terrain counts as "ground" when finding where the funnel touches down
local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Include
rayParams.FilterDescendantsInstances = { workspace.Terrain }

local function lerp(a: number, b: number, t: number): number
	return a + (b - a) * t
end

-- Funnel radius at a height (0 = ground, 1 = cloud)
local function radiusAt(t: number, bottom: number, top: number): number
	return bottom + (top - bottom) * t ^ 2.2
end

-- Hides or shows a part without touching it when nothing has changed
local function hide(entry, hidden: boolean)
	if entry.hidden ~= hidden then
		entry.hidden = hidden
		entry.part.Transparency = if hidden then 1 else entry.visible
	end
end

function Tornado.start()
	local rng = Random.new(SEED)

	local folder = Instance.new("Folder")
	folder.Name = "Tornado"

	local allParts = {}
	local allFrames = {}

	local function newEntry(shape: Enum.PartType, transparency: number, color: Color3, material: Enum.Material, sphereMesh: boolean?)
		local part = Instance.new("Part")
		part.Anchored = true
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.CastShadow = false
		part.TopSurface = Enum.SurfaceType.Smooth
		part.BottomSurface = Enum.SurfaceType.Smooth
		part.Shape = shape
		part.Material = material
		part.Color = color
		part.Transparency = 1
		part.Size = Vector3.new(1, 1, 1)
		part.Parent = folder

		if sphereMesh then
			local mesh = Instance.new("SpecialMesh")
			mesh.MeshType = Enum.MeshType.Sphere
			mesh.Parent = part
		end

		table.insert(allParts, part)
		return { part = part, visible = transparency, hidden = true, index = #allParts }
	end

	-- Funnel body: stacked cone segments, darker toward the ground
	local body = {}
	for s = 1, LEVELS - 1 do
		local t1 = (s - 1) / (LEVELS - 1)
		local t2 = s / (LEVELS - 1)
		local shade = 70 + (t1 + t2) / 2 * 36
		local entry = newEntry(Enum.PartType.Cylinder, 0.3, Color3.fromRGB(shade, shade + 4, shade + 14), Enum.Material.SmoothPlastic)
		entry.t1, entry.t2 = t1, t2
		body[s] = entry
	end

	-- Swirling puffs that show the rotation
	local orbiters = {}
	for level = 1, LEVELS do
		local t = (level - 1) / (LEVELS - 1)
		for k = 1, ORBITERS do
			local shade = rng:NextInteger(48, 88)
			local entry = newEntry(Enum.PartType.Ball, 0.15, Color3.fromRGB(shade, shade + 4, shade + 12), Enum.Material.SmoothPlastic)
			entry.t = t
			entry.angle = k / ORBITERS * math.pi * 2 + rng:NextNumber(0, 1.5)
			table.insert(orbiters, entry)
		end
	end

	-- Dust cloud at the base
	local dust = {}
	for _ = 1, DUST_PUFFS do
		local color = Color3.fromRGB(rng:NextInteger(96, 124), rng:NextInteger(80, 100), rng:NextInteger(58, 76))
		local entry = newEntry(Enum.PartType.Block, 0.5, color, Enum.Material.SmoothPlastic, true)
		entry.angle = rng:NextNumber(0, math.pi * 2)
		entry.ring = rng:NextNumber(10, 30)
		entry.lift = rng:NextNumber(2, 12)
		entry.width = rng:NextNumber(20, 34)
		entry.speed = rng:NextNumber(0.6, 1.2)
		table.insert(dust, entry)
	end

	-- Flying debris
	local chunks = {}
	for _ = 1, CHUNKS do
		local size = rng:NextNumber(1.5, 4)
		local shade = rng:NextInteger(40, 90)
		local entry = newEntry(Enum.PartType.Block, 0, Color3.fromRGB(shade + 15, shade, shade - 10), Enum.Material.Wood)
		entry.part.Size = Vector3.new(size, size * rng:NextNumber(0.4, 1), size * rng:NextNumber(0.6, 1.4))
		entry.baseSize = entry.part.Size
		entry.t = rng:NextNumber(0.02, 0.5)
		entry.angle = rng:NextNumber(0, math.pi * 2)
		entry.extra = rng:NextNumber(4, 24)
		entry.speed = rng:NextNumber(2.5, 6)
		entry.tumble = Vector3.new(rng:NextNumber(1, 4), rng:NextNumber(1, 4), rng:NextNumber(1, 4))
		table.insert(chunks, entry)
	end

	local topPos: Vector3? = nil
	local basePos: Vector3? = nil
	local groundY = 0
	local groundTarget = 0
	local rayTimer = 1
	local shown = false
	local currentStrength = 0
	local currentEf = EFScale.get(0)
	local appliedEf = nil

	RunService.RenderStepped:Connect(function(dt)
		local tornado = StormInfo.tornado()
		currentStrength = tornado.strength

		-- A funnel cloud can hang from the wall cloud before a tornado touches down, or without ever doing so
		local aloft = tornado.strength <= 0.01 and tornado.rotation > 0.4
		local visible = tornado.strength > 0.01 or aloft
		if visible ~= shown then
			shown = visible
			folder.Parent = if visible then workspace else nil
		end
		if not visible then
			topPos, basePos = nil, nil
			return
		end

		-- How big this tornado is (its EF rating decides the width of the funnel and the dust and debris around it)
		local ef = EFScale.get(tornado.ef)
		currentEf = ef
		local bottom, top = ef.radius, ef.top
		local scale = bottom / 9
		if ef ~= appliedEf then
			appliedEf = ef
			for _, chunk in chunks do
				chunk.part.Size = chunk.baseSize * math.clamp(scale, 0.6, 2)
			end
		end

		-- The funnel hangs from the wall cloud of the storm that owns it
		local owner = StormInfo.find(tornado.stormId) or StormInfo.get()
		local wall = StormInfo.wallCenter(owner)

		-- Ground height under the funnel (checked 10 times a second)
		rayTimer += dt
		if rayTimer >= 0.1 then
			rayTimer = 0
			local hit = workspace:Raycast(
				Vector3.new(tornado.position.X, 300, tornado.position.Z),
				Vector3.new(0, -500, 0),
				rayParams
			)
			if hit then
				groundTarget = hit.Position.Y
			end
		end

		if not topPos then
			groundY = groundTarget
		else
			groundY = lerp(groundY, groundTarget, math.min(dt * 4, 1))
		end

		-- Glide toward the published positions (they update 10 times a second)
		local topTarget = Vector3.new(wall.X, StormInfo.wallHeight(owner) + 4, wall.Z)
		local baseTarget = Vector3.new(tornado.position.X, groundY, tornado.position.Z)
		if not topPos or not basePos then
			topPos, basePos = topTarget, baseTarget
		else
			local follow = math.min(dt * 3, 1)
			topPos = topPos:Lerp(topTarget, follow)
			basePos = basePos:Lerp(baseTarget, follow)
		end

		local topPoint = topPos :: Vector3
		local basePoint = basePos :: Vector3
		local time = os.clock()

		-- The funnel descends from the cloud while forming, and thins and lifts as it ropes out
		local reach, thick = 1, 1
		local aloftReach = math.clamp((tornado.rotation - 0.4) * 0.9, 0, 0.35)
		if aloft then
			reach, thick = aloftReach, 0.55
		elseif tornado.phase == "forming" then
			reach = math.max(tornado.strength, aloftReach)
		elseif tornado.phase == "roping" then
			reach = math.clamp(tornado.strength * 1.7, 0, 1)
			thick = 0.3 + 0.7 * tornado.strength
		end

		-- Centerline of the funnel from the ground (t = 0) up to the cloud (t = 1), swaying as it goes
		local sway = 12 * math.sqrt(scale)
		local function axisPoint(t: number): Vector3
			local point = basePoint:Lerp(topPoint, t)
			local drift = Vector3.new(math.noise(time * 0.6, t * 2.5, 1.3), 0, math.noise(time * 0.6, t * 2.5, 7.9))
			return point + drift * sway * math.sin(t * math.pi)
		end

		for _, segment in body do
			local mid = (segment.t1 + segment.t2) / 2
			hide(segment, mid < 1 - reach)

			local p1, p2 = axisPoint(segment.t1), axisPoint(segment.t2)
			local r = radiusAt(mid, bottom, top) * thick
			segment.part.Size = Vector3.new((p2 - p1).Magnitude * 1.25, r * 2, r * 2)
			allFrames[segment.index] = CFrame.lookAt((p1 + p2) / 2, p2) * CFrame.Angles(0, math.pi / 2, 0)
		end

		for _, orbiter in orbiters do
			hide(orbiter, orbiter.t < 1 - reach)

			local r = radiusAt(orbiter.t, bottom, top) * thick
			local angle = orbiter.angle - time * (2 + (1 - orbiter.t) * 4)
			local size = 4 + r * 0.6
			orbiter.part.Size = Vector3.new(size, size, size)
			allFrames[orbiter.index] = CFrame.new(axisPoint(orbiter.t) + Vector3.new(math.cos(angle), 0, math.sin(angle)) * r * 0.95)
		end

		-- Dust and debris only appear once the funnel is on the ground
		local grounded = math.clamp((reach - 0.75) / 0.25, 0, 1) * math.min(thick * 1.3, 1)

		for _, puff in dust do
			hide(puff, grounded < 0.05)

			local angle = puff.angle - time * puff.speed
			local ring = puff.ring * (0.6 + 0.4 * grounded) * scale
			local width = math.max(puff.width * grounded * scale, 0.1)
			puff.part.Size = Vector3.new(width, width * 0.42, width)
			allFrames[puff.index] = CFrame.new(basePoint + Vector3.new(math.cos(angle) * ring, puff.lift * math.sqrt(scale), math.sin(angle) * ring))
		end

		for _, chunk in chunks do
			hide(chunk, grounded < 0.2)

			local r = radiusAt(chunk.t, bottom, top) * thick + chunk.extra * scale * (0.5 + 0.5 * thick)
			local angle = chunk.angle - time * chunk.speed
			local position = axisPoint(chunk.t)
				+ Vector3.new(math.cos(angle) * r, math.sin(time * 1.7 + chunk.angle) * 3, math.sin(angle) * r)
			allFrames[chunk.index] =
				CFrame.new(position) * CFrame.Angles(time * chunk.tumble.X, time * chunk.tumble.Y, time * chunk.tumble.Z)
		end

		workspace:BulkMoveTo(allParts, allFrames, Enum.BulkMoveMode.FireCFrameChanged)
	end)

	-- The camera rattles when you're near the funnel, more so for a bigger tornado
	RunService:BindToRenderStep("TornadoShake", Enum.RenderPriority.Camera.Value + 2, function()
		if not shown or not basePos then
			return
		end

		local camera = workspace.CurrentCamera
		local cameraPosition = camera.CFrame.Position
		local distance = Vector2.new(cameraPosition.X - basePos.X, cameraPosition.Z - basePos.Z).Magnitude
		local range = SHAKE_RANGE * currentEf.pull / 105
		local amount = MAX_SHAKE * currentEf.power * math.clamp(1 - distance / range, 0, 1) ^ 2 * currentStrength
		if amount > 0.001 then
			local t = os.clock()
			camera.CFrame = camera.CFrame
				* CFrame.Angles(
					math.noise(t * 14, 2.1) * amount,
					math.noise(t * 14, 6.3) * amount,
					math.noise(t * 11, 9.7) * amount
				)
		end
	end)
end

return Tornado