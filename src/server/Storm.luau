local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local StormInfo = require(ReplicatedStorage.Shared.StormInfo)
local World = require(script.Parent.World)

local Storm = {}

-- Fires with the ground position of every lightning strike (other server scripts can listen)
Storm.Struck = Instance.new("BindableEvent")

-- Storm behavior (times are in seconds)
local RADIUS = 240 -- how wide the storm is
local SPEED = 5 -- how fast it drifts, in studs per second
local START_DISTANCE = 330 -- how far from the map center it forms
local FIRST_STORM_DELAY = 5 -- calm time before the first storm (original=5)
local GAP_TIME = 75 -- calm time between storms
local FORM_TIME = 35 -- storm builds up
local ACTIVE_TIME = 80 -- storm at full strength
local FADE_TIME = 35 -- storm dies down
local BREW_TIME = 45 -- pressure starts falling this many seconds before a storm forms

-- Effects on the rover
local WIND_ACCEL = 28 -- sideways push at full strength (gravity is 196)
local MIN_GRIP = 0.45 -- fraction of normal grip left at full strength

-- Lightning
local STRIKE_MIN_GAP = 2.5 -- shortest wait between strikes (seconds), at full strength
local STRIKE_MAX_GAP = 7 -- longest wait between strikes

-- Starts the storm cycle. Call once after the world is built.
function Storm.start()
	local rng = Random.new()
	local phase = "calm"
	local phaseTime = 0
	local phaseLength = FIRST_STORM_DELAY
	local position = Vector3.zero
	local direction = Vector3.new(0, 0, 1)
	local intensity = 0
    local brewing = 0
	local publishTimer = 0

	ReplicatedStorage:SetAttribute("StormRadius", RADIUS)
	ReplicatedStorage:SetAttribute("StormSpeed", SPEED)

    -- Channel that tells every player where lightning hit
	local strikeEvent = Instance.new("RemoteEvent")
	strikeEvent.Name = "LightningStrike"
	strikeEvent.Parent = ReplicatedStorage
	local nextStrike = 0

	local function setPhase(name: string, length: number)
		phase = name
		phaseTime = 0
		phaseLength = length
	end

	-- Pick a random edge of the map and a path across it
	local function startNewStorm()
		local angle = rng:NextNumber(0, math.pi * 2)
		position = Vector3.new(math.cos(angle), 0, math.sin(angle)) * START_DISTANCE
		local aim = Vector3.new(rng:NextNumber(-100, 100), 0, rng:NextNumber(-100, 100))
		direction = (aim - position).Unit
	end

	local function publish()
		ReplicatedStorage:SetAttribute("StormPhase", phase)
		ReplicatedStorage:SetAttribute("StormX", position.X)
		ReplicatedStorage:SetAttribute("StormZ", position.Z)
		ReplicatedStorage:SetAttribute("StormDirX", direction.X)
		ReplicatedStorage:SetAttribute("StormDirZ", direction.Z)
		ReplicatedStorage:SetAttribute("StormIntensity", intensity)
        ReplicatedStorage:SetAttribute("StormBrewing", brewing)
	end

	RunService.Heartbeat:Connect(function(dt)
		phaseTime = phaseTime + dt

		if phase == "calm" then
			intensity = 0
			if phaseTime >= phaseLength then
				startNewStorm()
				setPhase("forming", FORM_TIME)
			end
		else
			position = position + direction * SPEED * dt
			local progress = math.clamp(phaseTime / phaseLength, 0, 1)

			if phase == "forming" then
				intensity = progress
				if progress >= 1 then
					setPhase("active", ACTIVE_TIME)
				end
			elseif phase == "active" then
				intensity = 1
				if progress >= 1 then
					setPhase("fading", FADE_TIME)
				end
			else
				intensity = 1 - progress
				if progress >= 1 then
					intensity = 0
					setPhase("calm", GAP_TIME)
				end
			end
		end

        -- Falling pressure before and during storms (the barometer reads this)
		if phase == "calm" then
			brewing = math.clamp(1 - (phaseLength - phaseTime) / BREW_TIME, 0, 1)
		elseif phase == "fading" then
			brewing = intensity
		else
			brewing = 1
		end

        -- Lightning: stronger storms strike more often
		if intensity > 0.45 then
			nextStrike = nextStrike - dt
			if nextStrike <= 0 then
				nextStrike = rng:NextNumber(STRIKE_MIN_GAP, STRIKE_MAX_GAP) / intensity

				local angle = rng:NextNumber(0, math.pi * 2)
				local distance = RADIUS * 0.8 * math.sqrt(rng:NextNumber())
				local x = position.X + math.cos(angle) * distance
				local z = position.Z + math.sin(angle) * distance
				local strikePosition = Vector3.new(x, World.heightAt(x, z), z)
				strikeEvent:FireAllClients(strikePosition)
				Storm.Struck:Fire(strikePosition)
			end
		end

		-- Share the storm's state with everyone 10 times per second
		publishTimer = publishTimer + dt
		if publishTimer >= 0.1 then
			publishTimer = 0
			publish()
		end
	end)

	publish()
end

-- Makes a rover feel the storm: rain reduces grip, wind pushes it around.
function Storm.affect(rover: Model)
	local chassis = rover.PrimaryPart
	if not chassis then
		return
	end

	-- Find the wheels (the cylinders) and remember their normal grip
	local wheels = {}
	for _, part in rover:GetChildren() do
		if part:IsA("Part") and part.Shape == Enum.PartType.Cylinder and part.CustomPhysicalProperties then
			local grip = part.CustomPhysicalProperties.Friction
			table.insert(wheels, { part = part, baseGrip = grip, currentGrip = grip })
		end
	end

	-- A force that acts as wind
	local attachment = Instance.new("Attachment")
	attachment.Name = "WindAttachment"
	attachment.Parent = chassis

	local wind = Instance.new("VectorForce")
	wind.Name = "Wind"
	wind.Attachment0 = attachment
	wind.RelativeTo = Enum.ActuatorRelativeTo.World
	wind.ApplyAtCenterOfMass = true
	wind.Force = Vector3.zero
	wind.Parent = chassis

	local connection = RunService.Heartbeat:Connect(function()
		local storm = StormInfo.get()
		local exposure = StormInfo.intensityAt(chassis.Position, storm)

		-- Wind comes in gusts that rise and fall
		local gust = math.clamp(0.7 + math.noise(os.clock() * 0.4, 3.7) * 1.2, 0.2, 1.3)
		wind.Force = storm.direction * WIND_ACCEL * gust * exposure * chassis.AssemblyMass

		-- Rain makes the wheels slippery
		for _, wheel in wheels do
			local targetGrip = wheel.baseGrip * (1 - (1 - MIN_GRIP) * exposure)
			if math.abs(targetGrip - wheel.currentGrip) > 0.02 then
				wheel.currentGrip = targetGrip
				local old = wheel.part.CustomPhysicalProperties
				wheel.part.CustomPhysicalProperties = PhysicalProperties.new(
					old.Density,
					targetGrip,
					old.Elasticity,
					old.FrictionWeight,
					old.ElasticityWeight
				)
			end
		end
	end)

	rover.Destroying:Connect(function()
		connection:Disconnect()
	end)
end

return Storm