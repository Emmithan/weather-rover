local ContentProvider = game:GetService("ContentProvider")
local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")

local PuddleView = require(script.Parent.PuddleView)

local RoverSound = {}

local MASTER_VOLUME = 1 -- turns every rover sound up or down

-- Looping sounds. Paste Toolbox asset ids between the quotes ("rbxassetid://9125703162").
-- Blank = that layer stays off. volume is the loudest that layer ever gets (0 to 1).
local LAYERS = {
	engine = { id = "rbxassetid://532147820", volume = 0.55 },
	roadGrass = { id = "rbxassetid://110522236020035", volume = 0.5 },
	roadDirt = { id = "rbxassetid://114765760744945", volume = 0.55 },
	roadSand = { id = "rbxassetid://116763433481680", volume = 0.5 },
	roadRock = { id = "rbxassetid://74074974661737", volume = 0.6 },
	roadSnow = { id = "rbxassetid://13798884825671", volume = 0.5 },
	wet = { id = "rbxassetid://117561124924720", volume = 0.4 },
	water = { id = "rbxassetid://131880769929031", volume = 0.7 },
	slide = { id = "rbxassetid://18952286141", volume = 0.5 },
}

-- One-shot sounds. Add as many ids to each list as you like, and one is picked at random each time.
local POOLS = {
	splash = { volume = 0.8, ids = { "rbxassetid://9125703162" } },
	creak = { volume = 0.5, ids = { "rbxassetid://128733305173933" } },
	land = { volume = 0.8, ids = { "rbxassetid://9114589343" } },
	start = { volume = 0.6, ids = { "rbxassetid://122916392041853" } },
	stop = { volume = 0.5, ids = { "rbxassetid://97790881292083" } },
}

-- How far away things can be heard
local RANGE = 220 -- rovers closer than this to the camera get their sounds
local DROP_RANGE = 280 -- ...and lose them again beyond this
local HEARING = 150 -- sounds fade to nothing at this distance

-- Driving
local FULL_SPEED = 24 -- studs per second at which the rover sounds fully "at speed"
local CHECK_EVERY = 0.1 -- how often each rover checks the ground and puddles
local RAY_LENGTH = 8
local GROUND_DISTANCE = 4.5 -- the rover counts as on the ground when the ground is this close

-- Suspension and landings
local CREAK_SPEED = 9 -- how fast a wheel has to move up or down to creak (studs per second)
local CREAK_COOLDOWN = 0.7
local LAND_MIN_AIR = 0.25 -- seconds in the air before a landing counts
local LAND_MIN_FALL = 8 -- falling speed before a landing is heard

local WHEEL_NAMES = { "FrontLeft", "MidLeft", "BackLeft", "FrontRight", "MidRight", "BackRight" }

-- What each ground material sounds like
local SURFACE = {
	[Enum.Material.Grass] = "grass",
	[Enum.Material.LeafyGrass] = "grass",
	[Enum.Material.Ground] = "dirt",
	[Enum.Material.Mud] = "dirt",
	[Enum.Material.Sand] = "sand",
	[Enum.Material.Salt] = "sand",
	[Enum.Material.Sandstone] = "rock",
	[Enum.Material.Rock] = "rock",
	[Enum.Material.Slate] = "rock",
	[Enum.Material.Limestone] = "rock",
	[Enum.Material.Snow] = "snow",
}
local SURFACE_LAYER = {
	grass = "roadGrass",
	dirt = "roadDirt",
	sand = "roadSand",
	rock = "roadRock",
	snow = "roadSnow",
}

local started = false

function RoverSound.start()
	if started then
		return
	end
	started = true
	PuddleView.start()

	local rng = Random.new()
	local camera = workspace.CurrentCamera

	-- Everything goes through one group so the whole mix has a master volume
	local group = Instance.new("SoundGroup")
	group.Name = "RoverAudio"
	group.Volume = MASTER_VOLUME
	group.Parent = SoundService

	-- Only the terrain counts as ground
	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Include
	rayParams.FilterDescendantsInstances = { workspace.Terrain }

	-- Sound templates. Each rover clones what it needs, so the files only load once.
	local toLoad = {}
	local layerTemplates = {}
	local poolTemplates = {}

	local function makeTemplate(id: string, looped: boolean): Sound
		local sound = Instance.new("Sound")
		sound.SoundId = id
		sound.Looped = looped
		sound.Volume = 0
		sound.SoundGroup = group
		sound.RollOffMode = Enum.RollOffMode.InverseTapered
		sound.RollOffMinDistance = 10
		sound.RollOffMaxDistance = HEARING
		sound.Parent = SoundService
		table.insert(toLoad, sound)
		return sound
	end

	for name, config in LAYERS do
		if config.id ~= "" then
			layerTemplates[name] = makeTemplate(config.id, true)
		end
	end
	for name, pool in POOLS do
		poolTemplates[name] = {}
		for _, id in pool.ids do
			if id ~= "" then
				table.insert(poolTemplates[name], makeTemplate(id, false))
			end
		end
	end

	-- Load everything up front so the first drive doesn't start with silence
	task.spawn(function()
		pcall(function()
			ContentProvider:PreloadAsync(toLoad)
		end)
	end)

	local rigs = {}

	-- Plays a one-shot sound from a rover. level is 0 to 1.
	local function playOnce(rig, name: string, level: number, low: number, high: number)
		local list = poolTemplates[name]
		if not list or #list == 0 then
			return
		end
		local sound = list[rng:NextInteger(1, #list)]:Clone()
		sound.Volume = POOLS[name].volume * math.clamp(level, 0, 1.2)
		sound.PlaybackSpeed = rng:NextNumber(low, high)
		sound.Parent = rig.chassis
		sound:Play()
		Debris:AddItem(sound, 8)
	end

	-- Eases one looping layer toward a target level (0 to 1), and starts or stops it as needed
	local function drive(rig, name: string, target: number, dt: number, rate: number, pitch: number?)
		local layer = rig.loops[name]
		if not layer then
			return
		end

		layer.level += (target - layer.level) * math.min(dt * rate, 1)
		layer.sound.Volume = layer.level * layer.max
		if pitch then
			layer.sound.PlaybackSpeed = pitch
		end

		if layer.level > 0.01 then
			if not layer.sound.Playing then
				layer.sound:Play()
			end
		elseif layer.sound.Playing then
			layer.sound:Stop()
		end
	end

	-- Gives a rover its sounds
	local function build(rover: Model)
		local chassis = rover.PrimaryPart
		local seat = rover:FindFirstChildOfClass("VehicleSeat")
		if not chassis or not seat then
			return
		end

		local rig = {
			rover = rover,
			chassis = chassis,
			seat = seat,
			loops = {},
			wheels = {},
			timer = rng:NextNumber(0, CHECK_EVERY), -- spreads the ground checks out so rovers don't all land on one frame
			grounded = true,
			surface = "grass",
			waterWheels = 0,
			lastWater = 0,
			occupied = seat.Occupant ~= nil,
			airTime = 0,
			fallSpeed = 0,
			lastCreak = 0,
			lastLand = -10,
		}

		for name, template in layerTemplates do
			local sound = template:Clone()
			sound.Parent = chassis
			rig.loops[name] = { sound = sound, max = LAYERS[name].volume, level = 0 }
		end

		for _, name in WHEEL_NAMES do
			local wheel = rover:FindFirstChild(name)
			if wheel and wheel:IsA("BasePart") then
				table.insert(rig.wheels, {
					part = wheel,
					hub = rover:FindFirstChild(name .. "Hub"),
					radius = wheel.Size.Y / 2,
					prevY = nil,
				})
			end
		end

		rigs[rover] = rig
	end

	local function destroyRig(rig)
		for _, layer in rig.loops do
			layer.sound:Destroy()
		end
		rigs[rig.rover] = nil
	end

	-- How many wheels are in a puddle right now
	local function countWater(rig): number
		local origin = rig.chassis.Position
		local nearby = {}
		for _, puddle in PuddleView.list do
			if (puddle.Position - origin).Magnitude < 40 and PuddleView.level(puddle) > 0.08 then
				table.insert(nearby, puddle)
			end
		end
		if #nearby == 0 then
			return 0
		end

		local count = 0
		for _, wheel in rig.wheels do
			local bottom = wheel.part.Position - Vector3.new(0, wheel.radius, 0)
			for _, puddle in nearby do
				if PuddleView.contains(puddle, bottom, 1.2) then
					count += 1
					break
				end
			end
		end
		return count
	end

	local function update(rig, dt: number, now: number)
		local chassis = rig.chassis
		local seat = rig.seat

		local velocity = chassis.AssemblyLinearVelocity
		local flat = Vector3.new(velocity.X, 0, velocity.Z)
		local speed = flat.Magnitude
		local speedFactor = math.clamp(speed / FULL_SPEED, 0, 1)

		-- What's under the rover, and are any wheels in water (checked 10 times a second)
		rig.timer += dt
		if rig.timer >= CHECK_EVERY then
			rig.timer = 0

			local hit = workspace:Raycast(chassis.Position, Vector3.new(0, -RAY_LENGTH, 0), rayParams)
			rig.grounded = hit ~= nil and hit.Distance < GROUND_DISTANCE
			if hit then
				rig.surface = SURFACE[hit.Material] or "dirt"
			end
			rig.waterWheels = if rig.grounded then countWater(rig) else 0
		end

		-- Landings: the harder the fall, the bigger the thump
		if rig.grounded then
			if rig.airTime > LAND_MIN_AIR and rig.fallSpeed > LAND_MIN_FALL then
				rig.lastLand = now
				playOnce(rig, "land", math.clamp(rig.fallSpeed / 30, 0.35, 1), 0.85, 1.1)
			end
			rig.airTime = 0
			rig.fallSpeed = 0
		else
			rig.airTime += dt
			rig.fallSpeed = math.max(rig.fallSpeed, -velocity.Y)
		end

		-- Getting in and out
		local occupied = seat.Occupant ~= nil
		if occupied ~= rig.occupied then
			rig.occupied = occupied
			playOnce(rig, if occupied then "start" else "stop", 1, 0.95, 1.05)
		end

		-- Engine: pitch and volume follow speed and throttle
		local throttle = math.abs(seat.ThrottleFloat)
		local engineTarget = if occupied then 0.35 + 0.65 * math.max(speedFactor, throttle * 0.8) else 0
		drive(rig, "engine", engineTarget, dt, 4, 0.65 + 0.9 * speedFactor + 0.25 * throttle)

		-- Wheel noise: the layer for the current ground fades in as you speed up, and the others fade out
		local wetness = ReplicatedStorage:GetAttribute("GroundWetness") or 0
		local waterShare = math.clamp(rig.waterWheels / #rig.wheels, 0, 1)
		local roll = if rig.grounded then speedFactor ^ 0.7 else 0
		local rollPitch = 0.8 + 0.5 * speedFactor

		local current = SURFACE_LAYER[rig.surface]
		for _, layerName in SURFACE_LAYER do
			local target = if layerName == current then roll * (1 - 0.7 * waterShare) else 0
			drive(rig, layerName, target, dt, 6, rollPitch)
		end

		-- Tire hiss on wet ground, and the sound of pushing through puddles
		drive(rig, "wet", if rig.surface == "snow" then 0 else roll * wetness, dt, 3, rollPitch)
		drive(rig, "water", math.clamp(rig.waterWheels / 3, 0, 1) * math.clamp(speed / 10, 0, 1), dt, 8, 0.9 + 0.3 * speedFactor)

		-- A splash the moment a wheel hits the water
		if rig.waterWheels > 0 and rig.lastWater == 0 and speed > 5 then
			playOnce(rig, "splash", 0.4 + 0.6 * speedFactor, 0.9, 1.15)
		end
		rig.lastWater = rig.waterWheels

		-- Sliding: sideways slip, and the scrubbing of spinning on the spot
		local sideways = math.abs(velocity:Dot(chassis.CFrame.RightVector))
		local spinning = math.abs(chassis.AssemblyAngularVelocity.Y)
		local slide = math.max(math.clamp((sideways - 4) / 12, 0, 1), math.clamp((spinning - 0.4) / 1.5, 0, 1) * 0.8)
		drive(rig, "slide", if rig.grounded then slide else 0, dt, 8, 0.85 + 0.3 * speedFactor)

		-- Suspension creaks: how quickly the wheels are moving up and down against the body
		local peak = 0
		for _, wheel in rig.wheels do
			local hub = wheel.hub
			if hub and hub.Parent then
				local height = chassis.CFrame:PointToObjectSpace(hub.Position).Y
				if wheel.prevY and dt > 0 then
					peak = math.max(peak, math.abs(height - wheel.prevY) / dt)
				end
				wheel.prevY = height
			end
		end

		if peak > CREAK_SPEED and now - rig.lastCreak > CREAK_COOLDOWN and (speed > 2 or now - rig.lastLand < 1) then
			rig.lastCreak = now
			playOnce(rig, "creak", 0.35 + (peak - CREAK_SPEED) / 20, 0.85, 1.15)
		end
	end

	local scanTimer = 0

	RunService.RenderStepped:Connect(function(dt)
		local now = os.clock()
		local cameraPosition = camera.CFrame.Position

		-- Look for rovers that have come into range
		scanTimer += dt
		if scanTimer >= 0.5 then
			scanTimer = 0
			for _, rover in workspace:GetChildren() do
				if rover.Name == "Rover" and rover:IsA("Model") and not rigs[rover] then
					local chassis = rover.PrimaryPart
					if chassis and (chassis.Position - cameraPosition).Magnitude < RANGE then
						build(rover)
					end
				end
			end
		end

		for rover, rig in rigs do
			if not rover:IsDescendantOf(workspace) or not rig.chassis.Parent then
				rigs[rover] = nil
			elseif (rig.chassis.Position - cameraPosition).Magnitude > DROP_RANGE then
				destroyRig(rig)
			else
				update(rig, dt, now)
			end
		end
	end)
end

return RoverSound