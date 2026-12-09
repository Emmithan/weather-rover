local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local StormInfo = require(ReplicatedStorage.Shared.StormInfo)
local World = require(script.Parent.World)
local Climate = require(ReplicatedStorage.Shared.Climate)
local Puddles = require(script.Parent.Puddles)

local Storm = {}

-- Fires with the ground position of every lightning strike (other server scripts can listen)
Storm.Struck = Instance.new("BindableEvent")

-- Every storm that's currently alive. The warning system reads this.
Storm.storms = {}

local TYPES = StormInfo.TYPES

-- Raw strength of one storm at a spot (0 to 1)
local function intensityOfStorm(position: Vector3, storm): number
	return StormInfo.intensityAt(position, storm)
end

-- Testing helpers
local FORCE_TYPE = nil -- set to a storm kind (like "supercell" or "thundershower") to always get that kind of its group
local TORNADO_CHANCE_SCALE = 1 -- multiplies every type's tornado chance (set to 10 to guarantee tornadoes while testing)
local FORCE_SCENARIO = nil -- "falseAlarm", "missed", "normal", "short", "late" or "none": forces how warnings treat severe storms
local SEVERE_ENABLED = true -- turn off to test showers alone
local SHOWERS_ENABLED = true -- turn off to test severe storms alone
local TIME_SCALE = 1 -- multiplies the waits between new storms (0.2 = five times faster)
-- You can also spawn one on demand: in the Command Bar (Output context set to Server) run
--   game.ReplicatedStorage:SetAttribute("SpawnStorm", "supercell")

-- Spawning
local FIRST_STORM_DELAY = { 70, 220 } -- seconds before the first severe storm original=60secs
local SEVERE_GAP = { 70, 220 } -- random wait between severe storms
local MAX_SEVERE = 3 -- most severe storms alive at once
local FIRST_SHOWER_DELAY = 20
local SHOWER_GAP = { 60, 180 } --original= 40,160
local MAX_SHOWERS = 2
local BREW_TIME = 45 -- pressure starts falling this many seconds before a severe storm forms

-- A storm forms this far from the player it's aimed at: START_BASE + its radius + speed * START_PER_SPEED
local START_BASE = 300
local START_PER_SPEED = 30

-- Effects on the rover
local WIND_ACCEL = 28 -- sideways push at full strength (gravity is 196)
local MIN_GRIP = 0.45 -- fraction of normal grip left under full-strength rain
local RAIN_CORE_SLIP = 0.35 -- extra grip lost in a heavy rain core (on top of normal rain)

-- Biome weather
local DUST_PUSH = 0.6 -- how hard a dust storm's wind shoves the rover (1 = as hard as a full storm's wind)
local SNOW_SLIP = 0.3 -- grip lost in falling snow, on top of the rain slip
local SNOW_GROUND_SLIP = 0.12 -- grip lost on the high mountains' packed snow
local ICE_SLIP = 0.6 -- grip lost on a frozen puddle

-- Lightning (severe storms only)
local STRIKE_MIN_GAP = 2.5
local STRIKE_MAX_GAP = 7

-- Tornadoes (only one can be on the ground at a time)
local TORNADO_FORM = 6
local TORNADO_ROPE = 8
local TORNADO_WANDER = 25
local TORNADO_PULL_RADIUS = 110
local TORNADO_PULL = 120
local TORNADO_SWIRL = 90
local TORNADO_LIFT = 420
local TORNADO_LIFT_RADIUS = 65
local TORNADO_KILL_PLAYERS = 48
local ROTATION_LEAD = 35 -- the radar shows rotation building this many seconds before a real tornado touches down

-- How reliable the forecast is for severe storms. Every number is a chance from 0 to 1.
local FORECAST = {
	supercell = { falseAlarm = 0.55, missed = 0.06 },
	squall = { falseAlarm = 0.30, missed = 0.10 },
	multicell = { falseAlarm = 0.15, missed = 0.10 },
	pulse = { falseAlarm = 0, missed = 0.45 },
}
local TORNADO_WARNING_WEIGHTS = { normal = 50, short = 22, late = 18, none = 10 }
local NORMAL_LEAD = 45
local TORNADO_CLASSES = { normal = true, short = true, late = true, none = true }

local function roundTo(value: number, steps: number): number
	return math.floor(value * steps + 0.5) / steps
end

-- Starts the storm cycle. Call once after the world is built.
function Storm.start()
	local rng = Random.new()
	local storms = Storm.storms
	local now = 0
	local nextId = 1
	local nextSevereAt = FIRST_STORM_DELAY
	local nextShowerAt = FIRST_SHOWER_DELAY
	local brewing = 0
	local publishTimer = 0

	-- Channel that tells every player where lightning hit
	local strikeEvent = Instance.new("RemoteEvent")
	strikeEvent.Name = "LightningStrike"
	strikeEvent.Parent = ReplicatedStorage

	-- A random player's position: storms are aimed at where the action is
	local function pickTarget(): Vector3
		local players = Players:GetPlayers()
		if #players > 0 then
			local player = players[rng:NextInteger(1, #players)]
			local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
			if root then
				return Vector3.new(root.Position.X, 0, root.Position.Z)
			end
		end
		return Vector3.zero
	end

	-- Chooses a kind of storm from a group, weighted by how common each is
	local function pickKind(group: string): string
		if FORCE_TYPE and TYPES[FORCE_TYPE] and TYPES[FORCE_TYPE].group == group then
			return FORCE_TYPE
		end

		local total = 0
		for _, info in TYPES do
			if info.group == group then
				total += info.weight
			end
		end

		local roll = rng:NextNumber() * total
		local last = "supercell"
		for name, info in TYPES do
			if info.group == group then
				last = name
				roll -= info.weight
				if roll <= 0 then
					return name
				end
			end
		end
		return last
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

	-- Decides how reliable the forecast will be for a severe storm
	local function rollScenario(name: string, tornadic: boolean)
		local odds = FORECAST[name] or { falseAlarm = 0, missed = 0 }
		local result = { warned = true, svrDelay = 0, tornado = "normal", lead = NORMAL_LEAD, lateBy = 10, falseAlarm = nil }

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
			local falseAlarm = if FORCE_SCENARIO ~= nil then FORCE_SCENARIO == "falseAlarm" else rng:NextNumber() < odds.falseAlarm
			if falseAlarm then
				local alarm = {
					start = rng:NextNumber(8, 35),
					ramp = rng:NextNumber(18, 25),
					hold = rng:NextNumber(15, 30),
					fade = rng:NextNumber(12, 18),
					peak = rng:NextNumber(0.5, 0.8),
				}
				alarm.warnAt = alarm.start + rng:NextNumber(6, 12)
				result.falseAlarm = alarm
			end
		end

		return result
	end

	-- Is a tornado already on the ground somewhere (other than this storm)?
	local function slotTaken(except)
		for _, other in storms do
			if other ~= except and other.tornadoStrength > 0 then
				return true
			end
		end
		return false
	end

	-- Creates a storm and aims it at a random player
	local function spawnStorm(kind: string)
		local info = TYPES[kind]
		local radius = roundTo(rng:NextNumber(info.size[1], info.size[2]), 10)
		local stretch = roundTo(rng:NextNumber(info.stretch[1], info.stretch[2]), 100)

		if info.maxLength then
			stretch = math.max(math.min(stretch, info.maxLength / radius), 1) -- a 750-stud shower can't be stretched past the map
		end

		local target = pickTarget()
		local startDistance = START_BASE + radius + info.speed * START_PER_SPEED
		local angle = rng:NextNumber(0, math.pi * 2)
		local center = target + Vector3.new(math.cos(angle), 0, math.sin(angle)) * startDistance
		local aim = target + Vector3.new(rng:NextNumber(-150, 150), 0, rng:NextNumber(-150, 150))

		local storm = {
			id = nextId,
			kind = kind,
			seed = rng:NextInteger(1, 1000000),
			phase = "forming",
			phaseTime = 0,
			phaseLength = info.timing[1] * rng:NextNumber(0.85, 1.2),
			activeLength = info.timing[2] * rng:NextNumber(0.7, 1.4),
			fadeLength = info.timing[3] * rng:NextNumber(0.85, 1.2),
			center = center,
			direction = (aim - center).Unit,
			radius = radius,
			stretch = stretch,
			intensity = 0,
			nextStrike = 0,
			activeTime = 0,
			rotation = 0,
			rotPos = Vector3.zero,
			tornadoPhase = "none",
			tornadoStrength = 0,
			plan = nil,
			scenario = nil,
			dropIn = nil,
		}
		nextId += 1

		local notes = {}
		if info.severe then
			local tornadic = rng:NextNumber() < math.min(info.tornado * TORNADO_CHANCE_SCALE, 1)
			if FORCE_SCENARIO == "falseAlarm" then
				tornadic = false
			elseif TORNADO_CLASSES[FORCE_SCENARIO or ""] then
				tornadic = true
			end

			if tornadic then
				storm.plan = { drop = rng:NextNumber(8, 20), mature = rng:NextNumber(22, 32) }
			end
			storm.scenario = rollScenario(kind, tornadic)

			table.insert(notes, if storm.scenario.warned then "warned on time" else "MISSED (no watch, severe warning late or absent)")
			if tornadic then
				table.insert(notes, "tornado, warning: " .. storm.scenario.tornado)
			end
			if storm.scenario.falseAlarm then
				table.insert(notes, "FALSE ALARM planned")
			end
		end

		table.insert(storms, storm)

		local severeCount, showerCount = 0, 0
		for _, s in storms do
			if TYPES[s.kind].severe then
				severeCount += 1
			else
				showerCount += 1
			end
		end
		print(string.format(
			"[Storm] %s: radius %d, length %d (now %d severe, %d showers)%s",
			info.name,
			math.floor(radius),
			math.floor(radius * stretch * 2),
			severeCount,
			showerCount,
			if #notes > 0 then " | " .. table.concat(notes, "; ") else ""
		))
	end

	-- Test hook: set the SpawnStorm attribute (from the Server context) to spawn a storm right now
	ReplicatedStorage:GetAttributeChangedSignal("SpawnStorm"):Connect(function()
		local kind = ReplicatedStorage:GetAttribute("SpawnStorm")
		if type(kind) == "string" and TYPES[kind] then
			spawnStorm(kind)
		end
		ReplicatedStorage:SetAttribute("SpawnStorm", nil)
	end)

	local function publish(featured)
		local out = table.create(#storms)
		for _, s in storms do
			table.insert(out, {
				id = s.id,
				k = s.kind,
				sd = s.seed,
				p = s.phase,
				x = roundTo(s.center.X, 10),
				z = roundTo(s.center.Z, 10),
				dx = roundTo(s.direction.X, 1000),
				dz = roundTo(s.direction.Z, 1000),
				r = s.radius,
				s = s.stretch,
				i = roundTo(s.intensity, 1000),
				ro = roundTo(s.rotation, 100),
				rx = roundTo(s.rotPos.X, 10),
				rz = roundTo(s.rotPos.Z, 10),
				ts = roundTo(s.tornadoStrength, 100),
			})
		end

		ReplicatedStorage:SetAttribute("Storms", HttpService:JSONEncode(out))
		ReplicatedStorage:SetAttribute("StormBrewing", brewing)

		ReplicatedStorage:SetAttribute("TornadoPhase", if featured then featured.tornadoPhase else "none")
		ReplicatedStorage:SetAttribute("TornadoX", if featured then featured.rotPos.X else 0)
		ReplicatedStorage:SetAttribute("TornadoZ", if featured then featured.rotPos.Z else 0)
		ReplicatedStorage:SetAttribute("TornadoStrength", if featured then featured.tornadoStrength else 0)
		ReplicatedStorage:SetAttribute("TornadoRotation", if featured then featured.rotation else 0)
		ReplicatedStorage:SetAttribute("TornadoStormId", if featured then featured.id else 0)
	end

	RunService.Heartbeat:Connect(function(dt)
		now += dt

		-- Spawning: severe storms and showers each have their own timer, so they can overlap freely
		local severeCount, showerCount = 0, 0
		for _, s in storms do
			if TYPES[s.kind].severe then
				severeCount += 1
			else
				showerCount += 1
			end
		end

		if SEVERE_ENABLED and now >= nextSevereAt then
			if severeCount < MAX_SEVERE then
				spawnStorm(pickKind("severe"))
				nextSevereAt = now + rng:NextNumber(SEVERE_GAP[1], SEVERE_GAP[2]) * TIME_SCALE
			else
				nextSevereAt = now + 10
			end
		end
		if SHOWERS_ENABLED and now >= nextShowerAt then
			if showerCount < MAX_SHOWERS then
				spawnStorm(pickKind("shower"))
				nextShowerAt = now + rng:NextNumber(SHOWER_GAP[1], SHOWER_GAP[2]) * TIME_SCALE
			else
				nextShowerAt = now + 10
			end
		end

		-- Every storm lives its own life
		for index = #storms, 1, -1 do
			local s = storms[index]
			local info = TYPES[s.kind]

			s.phaseTime += dt
			s.center += s.direction * info.speed * dt

			local length = if s.phase == "forming" then s.phaseLength elseif s.phase == "active" then s.activeLength else s.fadeLength
			local progress = math.clamp(s.phaseTime / length, 0, 1)

			if s.phase == "forming" then
				s.intensity = progress
				if progress >= 1 then
					s.phase, s.phaseTime, s.activeTime = "active", 0, 0
				end
			elseif s.phase == "active" then
				s.intensity = 1
				s.activeTime += dt
				if progress >= 1 then
					s.phase, s.phaseTime = "fading", 0
				end
			else
				s.intensity = 1 - progress
				if progress >= 1 then
					table.remove(storms, index)
					continue
				end
			end

			-- Tornado: drops from the wall cloud partway through some severe storms, one at a time
			if s.phase == "active" and s.plan then
				local t = s.activeTime - s.plan.drop
				if t >= 0 and s.tornadoStrength <= 0 and slotTaken(s) then
					print("[Storm] a tornado was due, but another one is already on the ground")
					s.plan = nil
				end
			end

			if s.phase == "active" and s.plan then
				local t = s.activeTime - s.plan.drop
				if t < 0 then
					s.tornadoPhase, s.tornadoStrength = "none", 0
				elseif t < TORNADO_FORM then
					s.tornadoPhase, s.tornadoStrength = "forming", t / TORNADO_FORM
				elseif t < TORNADO_FORM + s.plan.mature then
					s.tornadoPhase, s.tornadoStrength = "mature", 1
				elseif t < TORNADO_FORM + s.plan.mature + TORNADO_ROPE then
					s.tornadoPhase = "roping"
					s.tornadoStrength = 1 - (t - TORNADO_FORM - s.plan.mature) / TORNADO_ROPE
				else
					s.tornadoPhase, s.tornadoStrength, s.plan = "none", 0, nil
				end
			elseif s.phase == "fading" then
				s.tornadoPhase, s.tornadoStrength, s.plan = "none", 0, nil
			end

			-- Seconds until the funnel touches down (the warning system reads this)
			if s.plan and (s.phase == "forming" or s.phase == "active") then
				local untilActive = if s.phase == "forming" then s.phaseLength - s.phaseTime else 0
				local sinceActive = if s.phase == "active" then s.activeTime else 0
				s.dropIn = untilActive + s.plan.drop - sinceActive
			else
				s.dropIn = nil
			end

			-- Radar-indicated rotation: it builds before a real tornado touches down, and a false alarm builds and dies away
			local rotation = s.tornadoStrength
			if s.tornadoPhase == "forming" or s.tornadoPhase == "mature" then
				rotation = 1
			end
			if s.dropIn and s.dropIn > 0 and s.dropIn < ROTATION_LEAD then
				rotation = math.max(rotation, 1 - s.dropIn / ROTATION_LEAD)
			end

			local alarm = s.scenario and s.scenario.falseAlarm
			if alarm and s.phase == "active" then
				local t = s.activeTime - alarm.start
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
			s.rotation = rotation

			-- The rotation (and the tornado, if there is one) sits under the wall cloud and wanders a little
			if s.tornadoStrength > 0 or rotation > 0.02 then
				local wall = StormInfo.wallCenter(s)
				local time = os.clock()
				local wander = Vector3.new(math.noise(time * 0.12, 1.7 + s.id * 5.3), 0, math.noise(time * 0.12, 8.3 + s.id * 5.3))
					* TORNADO_WANDER
					* 2
				s.rotPos = Vector3.new(wall.X + wander.X, 0, wall.Z + wander.Z)
			end

			-- Lightning: only severe storms make it, and stronger and bigger ones strike more often
			if info.lightning and s.intensity > 0.45 then
				s.nextStrike -= dt
				if s.nextStrike <= 0 then
					local density = math.clamp(math.sqrt(s.radius * s.radius * s.stretch / 14400), 1, 4)
					s.nextStrike = rng:NextNumber(STRIKE_MIN_GAP, STRIKE_MAX_GAP) * info.strikes / (s.intensity * density)

					local spots = StormInfo.hotSpots(s)
					local x, z
					if #spots > 0 and rng:NextNumber() < 0.6 then
						local spot = spots[rng:NextInteger(1, #spots)]
						local angle = rng:NextNumber(0, math.pi * 2)
						local distance = spot.rad * 0.6 * math.sqrt(rng:NextNumber())
						x = spot.position.X + math.cos(angle) * distance
						z = spot.position.Z + math.sin(angle) * distance
					else
						local r, f = StormInfo.randomPoint(s, rng, 0.8)
						local point = StormInfo.toWorld(s, r, f)
						x, z = point.X, point.Z
					end

					local strikePosition = Vector3.new(x, World.heightAt(x, z), z)
					strikeEvent:FireAllClients(strikePosition)
					Storm.Struck:Fire(strikePosition)
				end
			end
		end

		-- Falling pressure before and during severe storms (the barometer reads this)
		brewing = 0
		if SEVERE_ENABLED and severeCount < MAX_SEVERE then
			brewing = math.clamp(1 - (nextSevereAt - now) / BREW_TIME, 0, 1)
		end
		for _, s in storms do
			if TYPES[s.kind].severe then
				brewing = math.max(brewing, if s.phase == "fading" then s.intensity else 1)
			end
		end

		-- Which funnel to show: a tornado on the ground, otherwise the strongest rotation
		local featured = nil
		for _, s in storms do
			if s.tornadoStrength > 0 then
				featured = s
				break
			end
		end
		if not featured then
			local best = 0.4
			for _, s in storms do
				if s.rotation > best then
					featured, best = s, s.rotation
				end
			end
		end

		-- Share everything with the players 10 times per second
		publishTimer += dt
		if publishTimer >= 0.1 then
			publishTimer = 0
			publish(featured)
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

	publish(nil)
end

-- Makes a rover feel the weather: rain reduces grip, severe storms push it around, a tornado drags it in.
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

		local position = chassis.Position

		-- Add up what every storm does to this spot
		local push = Vector3.zero -- wind, from severe storms (showers only breathe on you)
		local rain = 0 -- how hard it's raining here
		local core = 0 -- how deep in a heavy rain core
		for _, s in StormInfo.list() do
			local exposure = intensityOfStorm(position, s)
			if exposure > 0 then
				local info = TYPES[s.kind]
				local z = StormInfo.zones(position, s)
				rain = math.max(rain, exposure * (info.severity or 1))
				core = math.max(core, z.rain)

				local windy = exposure * (info.wind or 1) + z.updraft * 0.6 + z.gust * (info.gust or 0)
				if windy > 0 then
					local swirl = z.updraft * math.sin(os.clock() * 0.9) * 1.3
					push += CFrame.Angles(0, swirl, 0):VectorToWorldSpace(s.direction) * windy
				end
			end
		end

		-- Biome weather: dust storms shove you around, and snow (falling, or packed on the high mountains) makes the ground slippery
		local biomeTime = Climate.time()
		local dust = Climate.dustAt(position, biomeTime)
		if dust > 0.02 then
			push += Climate.WIND * dust * DUST_PUSH
		end
		local snow = Climate.snowAt(position, rain, biomeTime)
		local ice = Climate.groundSnow(position)
		local slick = Puddles.iceAt(position)

		-- Wind comes in gusts that rise and fall
		local gust = math.clamp(0.7 + math.noise(os.clock() * 0.4, 3.7) * 1.2, 0.2, 1.3)
		local acceleration = push * WIND_ACCEL * gust

		-- Tornado: drags the rover in, spins it around, and lifts it near the core
		local grab = 0
		local tornado = StormInfo.tornado()
		if tornado.strength > 0.05 then
			local toTornado = Vector3.new(tornado.position.X - position.X, 0, tornado.position.Z - position.Z)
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

		-- Sideways pushes act on the body, but lift has to carry the whole rover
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

		-- Rain makes the wheels slippery, a heavy core much more so, and a tornado's grip takes it away
		for _, wheel in wheels do
				local targetGrip = wheel.baseGrip
				* (1 - (1 - MIN_GRIP) * rain)
				* (1 - RAIN_CORE_SLIP * core)
				* (1 - 0.85 * grab)
				* (1 - SNOW_SLIP * snow)
				* (1 - SNOW_GROUND_SLIP * ice)
				* (1 - ICE_SLIP * slick)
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