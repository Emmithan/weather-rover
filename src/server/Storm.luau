local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local StormInfo = require(ReplicatedStorage.Shared.StormInfo)
local World = require(script.Parent.World)

local Storm = {}

-- Fires with the ground position of every lightning strike (other server scripts can listen)
Storm.Struck = Instance.new("BindableEvent")

-- The warning system reads this: seconds until a planned tornado touches down, how long the
-- active phase has run, and how the forecast will treat the current storm
Storm.info = { dropIn = nil, activeTime = 0, scenario = nil }

local TYPES = StormInfo.TYPES

-- Testing helpers
local FORCE_TYPE = "supercell" -- set to "supercell", "squall", "multicell" or "pulse" to always get that kind
local TORNADO_CHANCE_SCALE = 10 -- multiplies every type's tornado chance (set to 10 to guarantee tornadoes while testing)
local FORCE_SCENARIO = "normal" -- "falseAlarm", "missed", "normal", "short", "late" or "none": forces how the warnings treat every storm

-- Timing
local FIRST_STORM_DELAY = 60 -- calm time before the first storm
local GAP_TIME = 75 -- calm time between storms
local BREW_TIME = 45 -- pressure starts falling this many seconds before a storm forms

-- A storm forms this far from the player it's aimed at: START_BASE + its radius + speed * START_PER_SPEED
local START_BASE = 300
local START_PER_SPEED = 30

-- Effects on the rover
local WIND_ACCEL = 28 -- sideways push at full strength (gravity is 196)
local MIN_GRIP = 0.45 -- fraction of normal grip left at full strength
local RAIN_CORE_SLIP = 0.35 -- extra grip lost in the heavy rain core (on top of normal rain)

-- Lightning
local STRIKE_MIN_GAP = 2.5 -- shortest wait between strikes (seconds), at full strength
local STRIKE_MAX_GAP = 7 -- longest wait between strikes

-- Tornadoes
local TORNADO_FORM = 6 -- seconds for the funnel to reach the ground
local TORNADO_ROPE = 8 -- seconds for it to thin out and lift
local TORNADO_WANDER = 25 -- how far it meanders from the wall cloud, in studs
local TORNADO_PULL_RADIUS = 110 -- how far away it starts dragging a rover in
local TORNADO_PULL = 120 -- inward acceleration at its strongest (gravity is 196)
local TORNADO_SWIRL = 90 -- sideways acceleration that spins a rover around it
local TORNADO_LIFT = 420 -- upward acceleration in the core (must beat gravity, 196, or nothing lifts)
local TORNADO_LIFT_RADIUS = 65 -- how close you have to be to be lifted
local TORNADO_KILL_PLAYERS = 48 -- anyone this close to a tornado at full strength dies, in a rover or not
local ROTATION_LEAD = 35 -- the radar shows rotation building this many seconds before a real tornado touches down

-- How reliable the forecast is. Every number is a chance from 0 to 1.
-- falseAlarm: chance that a storm WITHOUT a tornado still builds rotation and triggers a Tornado Warning
-- missed: chance that the storm catches the forecast off guard (no Watch, and a late or missing Severe Warning)
local FORECAST = {
	supercell = { falseAlarm = 0.55, missed = 0.06 },
	squall = { falseAlarm = 0.30, missed = 0.10 },
	multicell = { falseAlarm = 0.15, missed = 0.10 },
	pulse = { falseAlarm = 0, missed = 0.45 },
}

-- When a tornado is on the way, how the warning for it behaves (relative weights)
local TORNADO_WARNING_WEIGHTS = { normal = 50, short = 22, late = 18, none = 10 }
local NORMAL_LEAD = 45 -- seconds of warning before touchdown
local TORNADO_CLASSES = { normal = true, short = true, late = true, none = true }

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

	-- What kind of storm this is
	local kind = "supercell"
	local radius = 240
	local stretch = 1
	local seed = 1

	-- Channel that tells every player where lightning hit
	local strikeEvent = Instance.new("RemoteEvent")
	strikeEvent.Name = "LightningStrike"
	strikeEvent.Parent = ReplicatedStorage
	local nextStrike = 0

	-- Tornado state
	local plan = nil -- when this storm's tornado will drop, if it has one
	local scenario = nil -- how the forecast will treat this storm
	local activeTime = 0
	local tornadoPhase = "none"
	local tornadoStrength = 0
	local tornadoRotation = 0
	local tornadoPosition = Vector3.zero

	-- The storm as a table the shared functions understand
	local function snapshot()
		return {
			phase = phase,
			kind = kind,
			seed = seed,
			center = position,
			direction = direction,
			radius = radius,
			stretch = stretch,
			intensity = intensity,
		}
	end

	local function setPhase(name: string, length: number)
		phase = name
		phaseTime = 0
		phaseLength = length

		if name == "active" then
			activeTime = 0
		end
	end

	-- Chooses a kind of storm, weighted by how common each is
	local function pickKind(): string
		if FORCE_TYPE and TYPES[FORCE_TYPE] then
			return FORCE_TYPE
		end

		local total = 0
		for _, info in TYPES do
			total += info.weight
		end

		local roll = rng:NextNumber() * total
		for name, info in TYPES do
			roll -= info.weight
			if roll <= 0 then
				return name
			end
		end
		return "supercell"
	end

	-- How the warning for a real tornado will behave
	local function pickTornadoWarning(): string
		local total = 0
		for _, weight in TORNADO_WARNING_WEIGHTS do
			total += weight
		end

		local roll = rng:NextNumber() * total
		for name, weight in TORNADO_WARNING_WEIGHTS do
			roll -= weight
			if roll <= 0 then
				return name
			end
		end
		return "normal"
	end

	-- Decides how reliable the forecast will be for this storm
	local function rollScenario(name: string, tornadic: boolean)
		local odds = FORECAST[name] or { falseAlarm = 0, missed = 0 }
		local result = { warned = true, svrDelay = 0, tornado = "normal", lead = NORMAL_LEAD, lateBy = 10, falseAlarm = nil }

		-- Missed storm: no Watch, and the Severe Warning comes late or not at all
		local missed = if FORCE_SCENARIO ~= nil then FORCE_SCENARIO == "missed" else rng:NextNumber() < odds.missed
		if missed then
			result.warned = false
			result.svrDelay = if rng:NextNumber() < 0.5 then math.huge else rng:NextNumber(40, 80)
		end

		if tornadic then
			if not result.warned then
				result.tornado = if rng:NextNumber() < 0.5 then "late" else "none"
			elseif TORNADO_CLASSES[FORCE_SCENARIO or ""] then
				result.tornado = FORCE_SCENARIO
			else
				result.tornado = pickTornadoWarning()
			end
			result.lead = if result.tornado == "short" then rng:NextNumber(8, 18) else NORMAL_LEAD
			result.lateBy = rng:NextNumber(8, 16)
		else
			-- No tornado: sometimes the radar sees rotation that never turns into one
			local falseAlarm = if FORCE_SCENARIO ~= nil then FORCE_SCENARIO == "falseAlarm" else rng:NextNumber() < odds.falseAlarm
			if falseAlarm then
				local alarm = {
					start = rng:NextNumber(8, 35), -- seconds into the storm's active phase
					ramp = rng:NextNumber(18, 25),
					hold = rng:NextNumber(15, 30),
					fade = rng:NextNumber(12, 18),
					peak = rng:NextNumber(0.5, 0.8), -- how strong the rotation gets (a real tornado reaches 1)
				}
				alarm.warnAt = alarm.start + rng:NextNumber(6, 12)
				result.falseAlarm = alarm
			end
		end

		return result
	end

	-- Rolls a new storm and aims it at a random player, so storms happen where the action is
	local function startNewStorm()
		kind = pickKind()
		local info = TYPES[kind]
		radius = rng:NextNumber(info.size[1], info.size[2])
		stretch = rng:NextNumber(info.stretch[1], info.stretch[2])
		seed = rng:NextInteger(1, 1000000)
		nextStrike = 0

		print(string.format("[Storm] %s: radius %d, length %d", info.name, math.floor(radius), math.floor(radius * stretch * 2)))

		local target = Vector3.zero
		local players = Players:GetPlayers()
		if #players > 0 then
			local player = players[rng:NextInteger(1, #players)]
			local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
			if root then
				target = Vector3.new(root.Position.X, 0, root.Position.Z)
			end
		end

		local startDistance = START_BASE + radius + info.speed * START_PER_SPEED
		local angle = rng:NextNumber(0, math.pi * 2)
		position = target + Vector3.new(math.cos(angle), 0, math.sin(angle)) * startDistance
		local aim = target + Vector3.new(rng:NextNumber(-150, 150), 0, rng:NextNumber(-150, 150))
		direction = (aim - position).Unit

		-- Decide now what this storm will do, so the warnings can behave to match
		activeTime = 0
		local tornadic = rng:NextNumber() < math.min(info.tornado * TORNADO_CHANCE_SCALE, 1)
		if FORCE_SCENARIO == "falseAlarm" then
			tornadic = false
		elseif TORNADO_CLASSES[FORCE_SCENARIO or ""] then
			tornadic = true
		end

		if tornadic then
			plan = { drop = rng:NextNumber(8, 20), mature = rng:NextNumber(22, 32) }
		else
			plan = nil
		end

		scenario = rollScenario(kind, tornadic)
		Storm.info.scenario = scenario

		local notes = { if scenario.warned then "warned on time" else "MISSED (no watch, severe warning late or absent)" }
		if tornadic then
			table.insert(notes, "tornado, warning: " .. scenario.tornado)
		end
		if scenario.falseAlarm then
			table.insert(notes, "FALSE ALARM planned")
		end
		print("[Storm] forecast: " .. table.concat(notes, "; "))
	end

	local function publish()
		ReplicatedStorage:SetAttribute("StormPhase", phase)
		ReplicatedStorage:SetAttribute("StormKind", kind)
		ReplicatedStorage:SetAttribute("StormSeed", seed)
		ReplicatedStorage:SetAttribute("StormRadius", radius)
		ReplicatedStorage:SetAttribute("StormStretch", stretch)
		ReplicatedStorage:SetAttribute("StormX", position.X)
		ReplicatedStorage:SetAttribute("StormZ", position.Z)
		ReplicatedStorage:SetAttribute("StormDirX", direction.X)
		ReplicatedStorage:SetAttribute("StormDirZ", direction.Z)
		ReplicatedStorage:SetAttribute("StormIntensity", intensity)
		ReplicatedStorage:SetAttribute("StormBrewing", brewing)
		ReplicatedStorage:SetAttribute("TornadoPhase", tornadoPhase)
		ReplicatedStorage:SetAttribute("TornadoX", tornadoPosition.X)
		ReplicatedStorage:SetAttribute("TornadoZ", tornadoPosition.Z)
		ReplicatedStorage:SetAttribute("TornadoStrength", tornadoStrength)
		ReplicatedStorage:SetAttribute("TornadoRotation", tornadoRotation)
	end

	RunService.Heartbeat:Connect(function(dt)
		phaseTime = phaseTime + dt

		if phase == "calm" then
			intensity = 0
			if phaseTime >= phaseLength then
				startNewStorm()
				setPhase("forming", TYPES[kind].timing[1])
			end
		else
			local info = TYPES[kind]
			position = position + direction * info.speed * dt
			local progress = math.clamp(phaseTime / phaseLength, 0, 1)

			if phase == "forming" then
				intensity = progress
				if progress >= 1 then
					setPhase("active", info.timing[2])
				end
			elseif phase == "active" then
				intensity = 1
				if progress >= 1 then
					setPhase("fading", info.timing[3])
				end
			else
				intensity = 1 - progress
				if progress >= 1 then
					intensity = 0
					setPhase("calm", GAP_TIME)
				end
			end
		end

		if phase == "active" then
			activeTime = activeTime + dt
		end
		Storm.info.activeTime = if phase == "active" then activeTime else 0

		-- Tornado: drops from the wall cloud partway through some storms
		if phase == "active" and plan then
			local t = activeTime - plan.drop
			if t < 0 then
				tornadoPhase, tornadoStrength = "none", 0
			elseif t < TORNADO_FORM then
				tornadoPhase, tornadoStrength = "forming", t / TORNADO_FORM
			elseif t < TORNADO_FORM + plan.mature then
				tornadoPhase, tornadoStrength = "mature", 1
			elseif t < TORNADO_FORM + plan.mature + TORNADO_ROPE then
				tornadoPhase = "roping"
				tornadoStrength = 1 - (t - TORNADO_FORM - plan.mature) / TORNADO_ROPE
			else
				tornadoPhase, tornadoStrength, plan = "none", 0, nil
			end
		elseif phase == "fading" or phase == "calm" then
			tornadoPhase, tornadoStrength, plan = "none", 0, nil
		end

		-- Seconds until the funnel touches down (the warning system reads this)
		if plan and (phase == "forming" or phase == "active") then
			local untilActive = if phase == "forming" then phaseLength - phaseTime else 0
			local sinceActive = if phase == "active" then activeTime else 0
			Storm.info.dropIn = untilActive + plan.drop - sinceActive
		else
			Storm.info.dropIn = nil
		end

		-- Radar-indicated rotation: it builds before a real tornado touches down, and a false alarm builds and dies away
		local rotation = tornadoStrength
		if tornadoPhase == "forming" or tornadoPhase == "mature" then
			rotation = 1
		end

		local dropIn = Storm.info.dropIn
		if dropIn and dropIn > 0 and dropIn < ROTATION_LEAD then
			rotation = math.max(rotation, 1 - dropIn / ROTATION_LEAD)
		end

		local alarm = scenario and scenario.falseAlarm
		if alarm and phase == "active" then
			local t = activeTime - alarm.start
			local envelope = 0
			if t > 0 then
				if t < alarm.ramp then
					envelope = t / alarm.ramp
				elseif t < alarm.ramp + alarm.hold then
					envelope = 1
				elseif t < alarm.ramp + alarm.hold + alarm.fade then
					envelope = 1 - (t - alarm.ramp - alarm.hold) / alarm.fade
				end
			end
			rotation = math.max(rotation, envelope * alarm.peak)
		end
		tornadoRotation = rotation

		-- The rotation (and the tornado, if there is one) sits under the wall cloud and wanders a little
		if tornadoStrength > 0 or rotation > 0.02 then
			local wall = StormInfo.wallCenter(snapshot())
			local time = os.clock()
			local wander = Vector3.new(math.noise(time * 0.12, 1.7), 0, math.noise(time * 0.12, 8.3)) * TORNADO_WANDER * 2
			tornadoPosition = Vector3.new(wall.X + wander.X, 0, wall.Z + wander.Z)
		end

		-- Falling pressure before and during storms (the barometer reads this)
		if phase == "calm" then
			brewing = math.clamp(1 - (phaseLength - phaseTime) / BREW_TIME, 0, 1)
		elseif phase == "fading" then
			brewing = intensity
		else
			brewing = 1
		end

		-- Lightning: stronger and bigger storms strike more often
		if intensity > 0.45 then
			nextStrike = nextStrike - dt
			if nextStrike <= 0 then
				local density = math.clamp(math.sqrt(radius * radius * stretch / 14400), 1, 4)
				nextStrike = rng:NextNumber(STRIKE_MIN_GAP, STRIKE_MAX_GAP) * TYPES[kind].strikes / (intensity * density)

				local current = snapshot()
				local spots = StormInfo.hotSpots(current)
				local x, z

				if #spots > 0 and rng:NextNumber() < 0.6 then
					-- Most strikes hit the strongest parts of the storm
					local spot = spots[rng:NextInteger(1, #spots)]
					local angle = rng:NextNumber(0, math.pi * 2)
					local distance = spot.rad * 0.6 * math.sqrt(rng:NextNumber())
					x = spot.position.X + math.cos(angle) * distance
					z = spot.position.Z + math.sin(angle) * distance
				else
					local r, f = StormInfo.randomPoint(current, rng, 0.8)
					local point = StormInfo.toWorld(current, r, f)
					x, z = point.X, point.Z
				end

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

	-- The tornado kills anyone who gets too close, in a rover or out of one
	task.spawn(function()
		while true do
			task.wait(0.1)
			local tornado = StormInfo.tornado()
			if tornado.strength > 0.5 then
				for _, player in Players:GetPlayers() do
					local character = player.Character
					local humanoid = character and character:FindFirstChildOfClass("Humanoid")
					local root = character and character:FindFirstChild("HumanoidRootPart")
					if humanoid and root and humanoid.Health > 0 then
						local offset = Vector3.new(root.Position.X - tornado.position.X, 0, root.Position.Z - tornado.position.Z)
						if offset.Magnitude < TORNADO_KILL_PLAYERS * tornado.strength then
							-- Fling the body around the funnel
							local spin = if offset.Magnitude > 0.5 then Vector3.new(-offset.Z, 0, offset.X).Unit * 80 else Vector3.zero
							pcall(function()
								root:SetNetworkOwner(nil)
							end)
							root.AssemblyLinearVelocity = spin + Vector3.new(0, 90, 0)
							humanoid.Health = 0
						end
					end
				end
			end
		end
	end)

	publish()
end

-- Makes a rover feel the storm: rain reduces grip, wind pushes it around, a tornado drags it in.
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

	-- The wheels hang off the body on suspension, so lifting a rover means lifting all of it
	local function totalMass(): number
		local seen, mass = {}, 0
		for _, part in rover:GetDescendants() do
			if part:IsA("BasePart") then
				local root = part.AssemblyRootPart
				if root and not seen[root] then
					seen[root] = true
					mass += root.AssemblyMass
				end
			end
		end
		return mass
	end

	local fullMass = totalMass()
	local massTimer = 0
	local captured = false

	local connection = RunService.Heartbeat:Connect(function(dt)
		massTimer += dt
		if massTimer >= 1 then
			massTimer = 0
			fullMass = totalMass()
		end

		local storm = StormInfo.get()
		local info = TYPES[storm.kind] or TYPES.supercell
		local exposure = StormInfo.intensityAt(chassis.Position, storm)
		local zones = StormInfo.zones(chassis.Position, storm)

		-- Wind comes in gusts, swirls around an updraft, and surges at the gust front
		local gust = math.clamp(0.7 + math.noise(os.clock() * 0.4, 3.7) * 1.2, 0.2, 1.3)
		local swirl = zones.updraft * math.sin(os.clock() * 0.9) * 1.3
		local windDirection = CFrame.Angles(0, swirl, 0):VectorToWorldSpace(storm.direction)
		local strength = exposure + zones.updraft * 0.6 + zones.gust * info.gust
		local acceleration = windDirection * WIND_ACCEL * gust * strength

		-- Tornado: drags the rover in, spins it around, and lifts it near the core
		local grab = 0
		local tornado = StormInfo.tornado()
		if tornado.strength > 0.05 then
			local toTornado = Vector3.new(tornado.position.X - chassis.Position.X, 0, tornado.position.Z - chassis.Position.Z)
			local distance = toTornado.Magnitude
			if distance < TORNADO_PULL_RADIUS and distance > 0.5 then
				local inward = toTornado / distance
				local spin = Vector3.new(-inward.Z, 0, inward.X)
				grab = math.clamp((1 - distance / TORNADO_PULL_RADIUS) * 1.5, 0, 1) * tornado.strength
				local lift = math.clamp(1 - distance / TORNADO_LIFT_RADIUS, 0, 1) * tornado.strength
				acceleration += (inward * TORNADO_PULL + spin * TORNADO_SWIRL) * grab + Vector3.yAxis * TORNADO_LIFT * lift
			end
		end
		rover:SetAttribute("TornadoGrab", grab)

		-- Sideways pushes act on the body as before, but lift has to carry the whole rover
		local sideways = Vector3.new(acceleration.X, 0, acceleration.Z) * chassis.AssemblyMass
		wind.Force = sideways + Vector3.new(0, acceleration.Y * fullMass, 0)

		-- Caught in a tornado: the server takes over the rover's physics, so the pull and lift always work
		if grab > 0.08 and not captured then
			captured = true
			pcall(function()
				chassis:SetNetworkOwner(nil)
			end)
		elseif grab < 0.02 and captured then
			captured = false
			pcall(function()
				chassis:SetNetworkOwnershipAuto()
			end)
		end

		-- Rain makes the wheels slippery, the heavy rain core much more so, and a tornado's grip takes it away
		for _, wheel in wheels do
			local targetGrip = wheel.baseGrip
				* (1 - (1 - MIN_GRIP) * exposure)
				* (1 - RAIN_CORE_SLIP * zones.rain)
				* (1 - 0.85 * grab)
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