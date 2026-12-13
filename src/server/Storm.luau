local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local StormInfo = require(ReplicatedStorage.Shared.StormInfo)
local EFScale = require(ReplicatedStorage.Shared.EFScale)
local World = require(script.Parent.World)
local Climate = require(ReplicatedStorage.Shared.Climate)
local Puddles = require(script.Parent.Puddles)
local GlobalWind = require(ReplicatedStorage.Shared.GlobalWind)
local Fronts = require(ReplicatedStorage.Shared.Fronts)
local StormEnvironment = require(script.Parent.StormEnvironment)

local Storm = {}

-- Fires with the ground position of every lightning strike (other server scripts can listen)
Storm.Struck = Instance.new("BindableEvent")

-- Fires with the storm when its tornado lifts: that's when it gets its official rating
Storm.Rated = Instance.new("BindableEvent")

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
local FORCE_EF = nil -- set to 0 through 5 to give every tornado that rating (or, from the Command Bar: game.ReplicatedStorage:SetAttribute("ForceEF", 4))
local SEVERE_ENABLED = true -- turn off to test showers alone
local SHOWERS_ENABLED = true -- turn off to test severe storms alone
local TIME_SCALE = 1 -- multiplies the waits between new storms (0.2 = five times faster)
local FAST_TORNADO = false -- true: tornadoes drop 18 to 34 seconds after a storm matures (handy for testing)
-- Spawn a storm on demand from the Command Bar (Output context set to Server):
--   game.ReplicatedStorage:SetAttribute("SpawnStorm", "supercell")       -- somewhere random on the map
--   game.ReplicatedStorage:SetAttribute("SpawnStormNear", "supercell")   -- near the first player, heading for them

-- The world starts with weather already out there, partway through its life
local INITIAL_SEVERE = 0
local INITIAL_SHOWERS = 1

-- New storms form on their own timers, anywhere on the map
local FIRST_STORM_DELAY = 180 -- seconds before the first newly forming severe storm
local SEVERE_GAP = { 180, 600 } -- random wait between severe storms
local MAX_SEVERE = 3 -- most severe storms alive at once
local FIRST_SHOWER_DELAY = 60
local SHOWER_GAP = { 180, 600 }
local MAX_SHOWERS = 3

-- Where storms form and how they roam
local SPAWN_LIMIT = 1500 -- storms form within this distance of the middle of the map (the map is 2048 each way)
local SPAWN_CLEARANCE = 700 -- a new storm's edge forms at least this far from every player
local STORM_SPACING = 400 -- ...and this far from other storms
local UPWIND = 700 -- new storms form up to this far upwind of where they would otherwise appear
local TURN_RATE = 0.012 -- how fast a storm swings round to a new steering direction (radians per second)
local DEV_SPREAD = 8 -- each storm drifts off the steering direction by a few degrees of its own
local EXIT_LIMIT = 1900 -- a storm this far from the middle of the map has left it, and fades away
-- Degrees to the right of the steering wind that each kind of storm tracks (supercells peel off to the right)
local DEVIATION = { supercell = 15, squall = 0, multicell = -5, pulse = 0, shower = 0, thundershower = 0 }
-- Storm environment and boundaries
local SITE_TRIES = 5 -- places a new storm could form that are looked over, favoring the best air
local ENV_CHECK = 12 -- seconds between checks of the air ahead of a storm
local STARVE_CAPE = 150 -- air with less instability than this (J/kg) can't feed a severe storm
local STARVE_CHECKS = 3 -- ...and a storm that finds it this many checks in a row dies out
local INIT_EVERY = 20 -- seconds between looks along the fronts and drylines for a place to start a storm
local INIT_COOLDOWN = 120 -- ...and the wait before the same boundary starts another
local INIT_CAPE = 700 -- the air has to hold at least this much instability (J/kg)
local INIT_CIN = 100 -- ...and not be capped harder than this
local FRONT_OFFSET = 120 -- storms start this far ahead of the boundary
local RIDE_AHEAD = 140 -- squall lines ride this far ahead of the cold front
local NEAR_DISTANCE = 450 -- storms spawned "near" a player form this far beyond their own radius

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

-- Tornadoes (only one can be on the ground at a time). Sizes and strengths come from the rating in EFScale.luau.
local TORNADO_FORM = 6
local TORNADO_ROPE = 8
local TORNADO_WANDER = 25
local TORNADO_PULL = 150 -- inward acceleration at its strongest, before the rating's power is applied (gravity is 196)
local TORNADO_SWIRL = 90 -- sideways acceleration that spins a rover around it
local ROTATION_LEAD = 70 -- the radar shows rotation building this many seconds before a real tornado touches down

-- Being caught: inside a rating's capture distance a formed tornado grabs the rover and carries it up the funnel
local CAPTURE_MIN_STRENGTH = 0.55 -- the funnel has to be this far formed to grab anything
local RELEASE_BELOW = 0.25 -- everything caught is let go once the tornado is this weak
local RIDE_MAX = 18 -- longest a rover is carried before it's thrown clear (seconds)
local RIDE_ORBIT_SPEED = 42 -- how fast a caught rover circles the funnel (at EF2 power)
local RIDE_TURN = 2.4 -- how fast it spins (radians per second, at EF2 power)

-- Flinging: when a rover is torn apart, its driver is thrown clear (all scaled by the rating's power)
local FLING_SPEED = 60 -- sideways, around the funnel
local FLING_OUT = 45 -- outward
local FLING_UP = 32 -- upward
local FLING_DPS = 18 -- bleeding damage after being flung
local FLING_BLEED = 6 -- seconds the bleeding lasts
local FLING_LIMP = 2.5 -- seconds a flung player stays limp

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

local function flat(a: Vector3, b: Vector3): number
	return Vector2.new(a.X - b.X, a.Z - b.Z).Magnitude
end

local flung = {} -- player -> { bleed = seconds of bleeding left, limp = seconds left limp }

-- Where something caught in the funnel is headed: round and round it (counterclockwise), and up
local function spiral(position: Vector3, center: Vector3, groundY: number, base: number, widen: number, extra: number, orbitSpeed: number, climb: number, ceiling: number)
	local offset = Vector3.new(position.X - center.X, 0, position.Z - center.Z)
	local distance = math.max(offset.Magnitude, 1)
	local radial = offset / distance
	local tangent = Vector3.new(radial.Z, 0, -radial.X)

	-- The funnel widens with height, so whatever's caught spirals outward as it climbs
	local height = position.Y - groundY
	local orbit = base + height * widen + extra
	local radialSpeed = math.clamp((orbit - distance) * 1.6, -55, 55)
	local up = if height < ceiling then climb else math.clamp((ceiling - height) * 0.8, -20, 0)

	return tangent * orbitSpeed + radial * radialSpeed + Vector3.yAxis * up, radial, tangent
end

-- Throws a player clear (their rover was torn apart) and starts the bleeding
local function fling(character: Model, velocity: Vector3)
	local player = Players:GetPlayerFromCharacter(character)
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local root = character:FindFirstChild("HumanoidRootPart")
	if not (player and humanoid and root) or humanoid.Health <= 0 then
		return
	end

	flung[player] = { bleed = FLING_BLEED, limp = FLING_LIMP }

	-- Wait a moment so the seat is gone before the velocity is set
	task.defer(function()
		if root.Parent and humanoid.Health > 0 then
			humanoid.PlatformStand = true
			pcall(function()
				root:SetNetworkOwner(nil)
			end)
			root.AssemblyLinearVelocity = velocity
			root.AssemblyAngularVelocity = Vector3.new(math.random() * 8 - 4, math.random() * 10 - 5, math.random() * 8 - 4)
		end
	end)
end

-- The storm that has a tornado on the ground right now (nil if there isn't one)
function Storm.tornadoStorm()
	for _, s in Storm.storms do
		if s.tornadoStrength > 0 then
			return s
		end
	end
	return nil
end

-- Starts the storm cycle. Call once after the world is built.
function Storm.start()
	local rng = Random.new()
	local storms = Storm.storms
	local now = 0
	local nextId = 1
	local nextSevereAt = FIRST_STORM_DELAY
	local nextShowerAt = FIRST_SHOWER_DELAY
	local brewing = 0 -- pressure now only falls as a storm gets close (see Barometer), so nothing is "brewing" map-wide
	local publishTimer = 0
	local initTimer = INIT_EVERY * 0.6

	-- Channel that tells every player where lightning hit
	local strikeEvent = Instance.new("RemoteEvent")
	strikeEvent.Name = "LightningStrike"
	strikeEvent.Parent = ReplicatedStorage

	-- Where the players are (the middle of the map when nobody has spawned yet)
	local function playerPositions(): { Vector3 }
		local list = {}
		for _, player in Players:GetPlayers() do
			local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
			if root then
				table.insert(list, Vector3.new(root.Position.X, 0, root.Position.Z))
			end
		end
		if #list == 0 then
			table.insert(list, Vector3.zero)
		end
		return list
	end

	-- Where a new storm forms: anywhere on the map, but not on top of a player or another storm
	local function pickSpawn(radius: number, stretch: number, awayFrom: { Vector3 }): Vector3
		local reach = radius * math.min(stretch, 2)
		local best, bestScore = Vector3.zero, -math.huge

		for _ = 1, 40 do
			local candidate = Vector3.new(rng:NextNumber(-SPAWN_LIMIT, SPAWN_LIMIT), 0, rng:NextNumber(-SPAWN_LIMIT, SPAWN_LIMIT))
			-- Storms form upwind, so the steering wind carries them across the map
			candidate -= GlobalWind.direction() * rng:NextNumber(0, UPWIND)
			candidate = Vector3.new(math.clamp(candidate.X, -SPAWN_LIMIT, SPAWN_LIMIT), 0, math.clamp(candidate.Z, -SPAWN_LIMIT, SPAWN_LIMIT))
			local score = math.huge
			for _, point in awayFrom do
				score = math.min(score, flat(candidate, point) - SPAWN_CLEARANCE - reach)
			end
			for _, other in storms do
				local otherReach = other.radius * math.min(other.stretch, 2)
				score = math.min(score, flat(candidate, other.center) - STORM_SPACING - (reach + otherReach) * 0.9)
			end

			if score >= 0 then
				return candidate
			end
			if score > bestScore then
				best, bestScore = candidate, score
			end
		end
		return best -- nothing was clear of everything, so take the least crowded spot
	end

		-- Chooses a kind of storm from a group, weighted by how common each is (and by how the air favors it)
	local function pickKind(group: string, env: any?): string
		if FORCE_TYPE and TYPES[FORCE_TYPE] and TYPES[FORCE_TYPE].group == group then
			return FORCE_TYPE
		end

		local weights, total = {}, 0
		for name, info in TYPES do
			if info.group == group then
				local w = info.weight * (if env then StormEnvironment.kindFactor(name, env) else 1)
				weights[name] = w
				total += w
			end
		end

		local roll = rng:NextNumber() * total
		local last = "supercell"
		for name, w in weights do
			last = name
			roll -= w
			if roll <= 0 then
				return name
			end
		end
		return last
	end

	-- A tornado's EF rating: stronger ones come from supercells, and from air with a lot of spin
	local function pickEF(kind: string, env: any?): number
		local forced = ReplicatedStorage:GetAttribute("ForceEF") or FORCE_EF
		if type(forced) == "number" then
			return math.clamp(math.floor(forced), 0, 5)
		end
		local base = EFScale.WEIGHTS[kind] or EFScale.WEIGHTS.default
		if env then
			base = StormEnvironment.efWeights(base, env)
		end
		return EFScale.pick(base, rng)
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

	-- Decides how reliable the forecast will be for a severe storm. activeStart is how far into its mature phase it already is.
	local function rollScenario(name: string, tornadic: boolean, activeStart: number, activeLength: number)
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
				-- The rotation shows up somewhere in the storm's mature phase
				local start = if FAST_TORNADO
					then activeStart + rng:NextNumber(8, 35)
					else rng:NextNumber(activeStart + 30, math.max(activeStart + 60, activeLength * 0.6))
				local alarm = {
					start = start,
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

	-- Creates a storm. opts.mature starts it partway through its life, and opts.near forms it close to the first player
	-- and aims it at them (a testing helper).
	local function spawnStorm(kind: string, opts: any?)
		opts = opts or {}
		local info = TYPES[kind]
		local radius = roundTo(rng:NextNumber(info.size[1], info.size[2]), 10)
		local stretch = roundTo(rng:NextNumber(info.stretch[1], info.stretch[2]), 100)

		if info.maxLength then
			stretch = math.max(math.min(stretch, info.maxLength / radius), 1) -- a 750-stud shower can't be stretched past the map
		end

		-- Where it forms, and the way it first heads
		local center, aim
		if opts.near then
			local target = playerPositions()[1]
			local angle = rng:NextNumber(0, math.pi * 2)
			center = target + Vector3.new(math.cos(angle), 0, math.sin(angle)) * (radius * 0.8 + NEAR_DISTANCE)
			aim = target
		else
			center = opts.center or pickSpawn(radius, stretch, if opts.mature then { Vector3.zero } else playerPositions())
			aim = Vector3.new(rng:NextNumber(-600, 600), 0, rng:NextNumber(-600, 600))
		end
		-- Storms move with the steering wind, a little to one side depending on the kind of storm.
		-- A storm formed "near" a player is a testing helper: it heads for them and ignores the wind.
		local dev = (DEVIATION[kind] or 0) + rng:NextNumber(-DEV_SPREAD, DEV_SPREAD)
		local toward = CFrame.Angles(0, -math.rad(dev), 0):VectorToWorldSpace(GlobalWind.direction())
		if opts.near then
			toward = aim - center
			if toward.Magnitude < 1 then
				toward = Vector3.xAxis
			end
		end

				-- A squall line that starts on a cold front travels the same way the front does
		if opts.front and opts.front.kind == "cold" then
			toward = opts.front.normal
		end

		-- The air it forms in sets how big it is, how long it lives, and how likely a tornado is
		local env = opts.env or StormEnvironment.at(center.X, center.Z)
		if info.severe then
			radius = roundTo(radius * StormEnvironment.sizeFactor(env), 10)
		end

		local storm = {
			id = nextId,
			kind = kind,
			seed = rng:NextInteger(1, 1000000),
			phase = "forming",
			phaseTime = 0,
			phaseLength = info.timing[1] * rng:NextNumber(0.85, 1.2),
			activeLength = info.timing[2] * rng:NextNumber(0.7, 1.3) * (if info.severe then StormEnvironment.lifeFactor(env) else 1),
			fadeLength = info.timing[3] * rng:NextNumber(0.85, 1.2),
			center = center,
			direction = toward.Unit,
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
			ef = nil, -- the tornado's EF rating (storms that never make one leave this empty)
			peakMph = nil, -- its strongest winds
			touched = false,
			env = env,
			envTimer = rng:NextNumber(4, 12),
			starve = 0,
			front = if opts.front then { kind = opts.front.kind, k = opts.front.k } else nil,
			dev = dev,
			free = opts.near == true, -- ignores the steering wind
		}
		nextId += 1

		-- A mature storm starts partway through its life
		local activeStart = 0
		if opts.mature then
			activeStart = rng:NextNumber(0, 0.35) * storm.activeLength
			storm.phase = "active"
			storm.intensity = 1
			storm.phaseTime = activeStart
			storm.activeTime = activeStart
		end

		local notes = {}
		if info.severe then
			local tornadic = rng:NextNumber() < math.min(info.tornado * TORNADO_CHANCE_SCALE * StormEnvironment.tornadoFactor(env), 1)
			if FORCE_SCENARIO == "falseAlarm" then
				tornadic = false
			elseif TORNADO_CLASSES[FORCE_SCENARIO or ""] then
				tornadic = true
			end

			if tornadic then
				-- The tornado drops at some point in the storm's mature phase (it has to leave time to form, run and rope out)
				local mature = rng:NextNumber(22, 32)
				local earliest = activeStart + (if FAST_TORNADO then 18 else 70)
				local latest = math.max(storm.activeLength - mature - TORNADO_ROPE - 40, earliest + 10)
				storm.plan = {
					drop = if FAST_TORNADO then rng:NextNumber(earliest, earliest + 16) else rng:NextNumber(earliest, latest),
					mature = mature,
				}
				storm.ef = pickEF(kind, env)
				storm.peakMph = EFScale.randomPeak(storm.ef, rng)
			end
			storm.scenario = rollScenario(kind, tornadic, activeStart, storm.activeLength)

			table.insert(notes, if storm.scenario.warned then "warned on time" else "MISSED (no watch, severe warning late or absent)")
			if tornadic then
				table.insert(notes, string.format("tornado EF%d (%d mph), warning: %s", storm.ef, math.floor(storm.peakMph + 0.5), storm.scenario.tornado))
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

		local nearest = math.huge
		for _, point in playerPositions() do
			nearest = math.min(nearest, flat(point, center))
		end
		print(string.format(
			"[Storm] %s: radius %d, length %d, %s, %d studs from the nearest player (now %d severe, %d showers)%s",
			info.name,
			math.floor(radius),
			math.floor(radius * stretch * 2),
			if opts.mature then "already underway" else "forming",
			math.floor(nearest),
			severeCount,
			showerCount,
			if #notes > 0 then " | " .. table.concat(notes, "; ") else ""
		))

		if info.severe then
			print("[Storm]   air ahead: " .. StormEnvironment.describe(env))
		end

	end

		-- Looks over a few places a storm could form, and favors the one where the air supports it best
	local function chooseSite(group: string, mature: boolean?): (Vector3, any)
		local away = if mature then { Vector3.zero } else playerPositions()
		local best, bestEnv, bestScore = Vector3.zero, nil, -math.huge
		for _ = 1, SITE_TRIES do
			local spot = pickSpawn(300, 1.5, away)
			local env = StormEnvironment.at(spot.X, spot.Z)
			local score = StormEnvironment.favor(env, group) * rng:NextNumber(0.6, 1.4)
			if score > bestScore then
				best, bestEnv, bestScore = spot, env, score
			end
		end
		return best, bestEnv
	end

	-- A storm that forms on its own: where the air favors it, and of the kind the air supports
	local function spawnNatural(group: string, opts: any?)
		opts = opts or {}
		local spot, env = chooseSite(group, opts.mature)
		spawnStorm(pickKind(group, env), { mature = opts.mature, center = spot, env = env })
	end

	-- How much room a spot has from players and other storms (negative means it's too close)
	local function clearance(candidate: Vector3, reach: number): number
		local score = math.huge
		for _, point in playerPositions() do
			score = math.min(score, flat(candidate, point) - SPAWN_CLEARANCE - reach)
		end
		for _, other in storms do
			score = math.min(score, flat(candidate, other.center) - STORM_SPACING - (reach + other.radius * math.min(other.stretch, 2)) * 0.9)
		end
		return score
	end

	-- Fronts and drylines start storms along themselves where the air allows it
	local lastInitiation = {}

	local function initiateAlongFronts(force: boolean?)
		if not SEVERE_ENABLED then
			return
		end
		local severeCount = 0
		for _, s in storms do
			if TYPES[s.kind].severe then
				severeCount += 1
			end
		end
		if severeCount >= MAX_SEVERE then
			return
		end

		for _, fr in Fronts.list() do
			local due = force or now - (lastInitiation[fr.id] or -math.huge) >= INIT_COOLDOWN
			if fr.fade > 0.45 and due then
				for _ = 1, 4 do
					local along = rng:NextNumber(-1, 1) * SPAWN_LIMIT
					local spot = fr.normal * (fr.d + FRONT_OFFSET) + fr.tangent * along

					if math.abs(spot.X) <= SPAWN_LIMIT and math.abs(spot.Z) <= SPAWN_LIMIT and clearance(spot, 400) >= 0 then
						local env = StormEnvironment.at(spot.X, spot.Z)
						if force or (env.mucape >= INIT_CAPE and env.cinh <= INIT_CIN) then
							local kind
							if FORCE_TYPE and TYPES[FORCE_TYPE] and TYPES[FORCE_TYPE].group == "severe" then
								kind = FORCE_TYPE
							elseif fr.kind == "cold" and rng:NextNumber() < 0.55 then
								kind = "squall"
							elseif fr.kind == "dry" and rng:NextNumber() < 0.6 then
								kind = "supercell"
							else
								kind = pickKind("severe", env)
							end

							lastInitiation[fr.id] = now
							print(string.format("[Storm] a %s started along the %s", TYPES[kind].name, string.lower(fr.name)))
							spawnStorm(kind, {
								center = spot,
								env = env,
								front = if kind == "squall" and fr.kind == "cold" then { kind = fr.kind, k = fr.k, normal = fr.normal } else nil,
							})
							return
						end
					end
				end
			end
		end
	end

	-- Test hook: from the Server context, game.ReplicatedStorage:SetAttribute("InitiateFronts", true) starts a storm along a boundary now
	ReplicatedStorage:GetAttributeChangedSignal("InitiateFronts"):Connect(function()
		if ReplicatedStorage:GetAttribute("InitiateFronts") then
			initiateAlongFronts(true)
			ReplicatedStorage:SetAttribute("InitiateFronts", nil)
		end
	end)

	-- Test hooks: set one of these attributes (from the Server context) to spawn a storm right now
	ReplicatedStorage:GetAttributeChangedSignal("SpawnStorm"):Connect(function()
		local kind = ReplicatedStorage:GetAttribute("SpawnStorm")
		if type(kind) == "string" and TYPES[kind] then
			spawnStorm(kind)
		end
		ReplicatedStorage:SetAttribute("SpawnStorm", nil)
	end)
	ReplicatedStorage:GetAttributeChangedSignal("SpawnStormNear"):Connect(function()
		local kind = ReplicatedStorage:GetAttribute("SpawnStormNear")
		if type(kind) == "string" and TYPES[kind] then
			spawnStorm(kind, { near = true })
		end
		ReplicatedStorage:SetAttribute("SpawnStormNear", nil)
	end)

	-- The world starts with weather already out there
	if SEVERE_ENABLED then
		for _ = 1, INITIAL_SEVERE do
			spawnNatural("severe", { mature = true })
		end
	end
	if SHOWERS_ENABLED then
		for _ = 1, INITIAL_SHOWERS do
			spawnNatural("shower", { mature = true })
		end
	end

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
				ef = s.ef,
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
		ReplicatedStorage:SetAttribute("TornadoEF", if featured and featured.ef then featured.ef else 0)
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
				spawnNatural("severe")
				nextSevereAt = now + rng:NextNumber(SEVERE_GAP[1], SEVERE_GAP[2]) * TIME_SCALE
			else
				nextSevereAt = now + 10
			end
		end
		if SHOWERS_ENABLED and now >= nextShowerAt then
			if showerCount < MAX_SHOWERS then
				spawnNatural("shower")
				nextShowerAt = now + rng:NextNumber(SHOWER_GAP[1], SHOWER_GAP[2]) * TIME_SCALE
			else
				nextShowerAt = now + 10
			end
		end

		initTimer += dt
		if initTimer >= INIT_EVERY then
			initTimer = 0
			local ok, err = pcall(initiateAlongFronts)
			if not ok then
				warn("[Storm] initiation: " .. tostring(err))
			end
		end

		-- Every storm lives its own life
		for index = #storms, 1, -1 do
			local s = storms[index]
			local info = TYPES[s.kind]

			-- The steering wind carries the storm: it swings toward the wind's direction (plus its own deviation)
			-- and moves faster or slower as the wind does
			local heading = math.atan2(s.direction.Z, s.direction.X)
			if not (s.free or s.front) then
				local want = CFrame.Angles(0, -math.rad(s.dev), 0):VectorToWorldSpace(GlobalWind.direction())
				local diff = (math.atan2(want.Z, want.X) - heading + math.pi) % (math.pi * 2) - math.pi
				heading += math.clamp(diff, -TURN_RATE * dt, TURN_RATE * dt)
			end
			s.direction = Vector3.new(math.cos(heading), 0, math.sin(heading))

			-- A storm that has drifted off the map just fades away
			if math.max(math.abs(s.center.X), math.abs(s.center.Z)) > EXIT_LIMIT and s.phase ~= "fading" then
				s.fadeFrom = s.intensity
				s.phase, s.phaseTime = "fading", 0
				s.fadeLength = math.min(s.fadeLength, 45)
			end

			-- Is the air ahead of the storm still feeding it? A severe storm that runs out of instability dies out.
			s.envTimer = (s.envTimer or 0) - dt
			if s.envTimer <= 0 and info.severe and s.phase == "active" then
				s.envTimer = ENV_CHECK
				local ahead = s.center + s.direction * s.radius * 1.3
				local e = StormEnvironment.at(ahead.X, ahead.Z)
				s.env = e
				if e.mucape < STARVE_CAPE then
					s.starve = (s.starve or 0) + 1
					if s.starve >= STARVE_CHECKS and s.activeLength - s.activeTime > 25 then
						s.activeLength = s.activeTime + 25
						print(string.format("[Storm] %s %d is running out of fuel (MUCAPE %d) and will die out", info.name, s.id, e.mucape))
					end
				else
					s.starve = 0
				end
			end

			s.phaseTime += dt
			-- A squall line that started on a cold front rides along just ahead of it
			local ride = if s.front then Fronts.find(s.front.kind, s.front.k) else nil
			if s.front and not ride then
				s.front = nil
			end
			if ride then
				s.direction = ride.normal
				local side = Fronts.signed(ride, s.center.X, s.center.Z)
				s.center += ride.normal * (ride.speed + math.clamp((RIDE_AHEAD - side) * 0.03, -3, 3)) * dt
			else
				s.center += s.direction * info.speed * (if s.free then 1 else GlobalWind.factor()) * dt
			end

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
				s.intensity = (s.fadeFrom or 1) * (1 - progress)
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

			-- The tornado is rated once it has lifted, like a real damage survey
			if s.tornadoStrength > 0 then
				s.touched = true
			elseif s.touched then
				s.touched = false
				print(string.format("[Storm] tornado lifted: rated EF%d (peak winds %d mph)", s.ef or 0, math.floor((s.peakMph or 0) + 0.5)))
				Storm.Rated:Fire(s)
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

	-- Players caught by a tornado: swept up, hurt for as long as they're held, and flung when a rover comes apart
	local carried = {} -- players on foot who have been swept up

	RunService.Heartbeat:Connect(function(dt)
		local tornado = StormInfo.tornado()
		local center = tornado.position
		local ef = EFScale.get(tornado.ef)
		local groundY = World.heightAt(center.X, center.Z)

		for _, player in Players:GetPlayers() do
			local character = player.Character
			local humanoid = character and character:FindFirstChildOfClass("Humanoid")
			local root = character and character:FindFirstChild("HumanoidRootPart")

			if not (humanoid and root) or humanoid.Health <= 0 then
				flung[player] = nil
				carried[player] = nil
				continue
			end

			-- Bleeding from being flung (this goes straight to health, so spawn shields don't stop it)
			local f = flung[player]
			if f then
				humanoid.Health -= FLING_DPS * dt
				f.bleed -= dt
				f.limp -= dt
				if f.limp <= 0 and humanoid.PlatformStand then
					humanoid.PlatformStand = false
					pcall(function()
						root:SetNetworkOwnershipAuto()
					end)
				end
				if f.bleed <= 0 then
					flung[player] = nil
				end
			end

			local seat = humanoid.SeatPart
			local rover = seat and seat:IsA("VehicleSeat") and seat.Parent

			if rover and rover:GetAttribute("Captured") then
				-- Riding in a caught rover: constant damage for as long as it's held
				humanoid.Health -= ef.riderDps * dt
			else
				-- On foot: swept up when too close to a formed tornado
				local state = carried[player]
				local distance = Vector2.new(root.Position.X - center.X, root.Position.Z - center.Z).Magnitude

				if not state and not seat and tornado.strength >= CAPTURE_MIN_STRENGTH and distance < ef.foot then
					state = { extra = rng:NextNumber(0, 4) }
					carried[player] = state
					humanoid.PlatformStand = true
					pcall(function()
						root:SetNetworkOwner(nil)
					end)
				end

				if state then
					if tornado.strength < RELEASE_BELOW then
						carried[player] = nil
						humanoid.PlatformStand = false
						pcall(function()
							root:SetNetworkOwnershipAuto()
						end)
					else
						local target = spiral(
							root.Position,
							center,
							groundY,
							ef.radius * 1.2,
							ef.top / 200,
							state.extra,
							RIDE_ORBIT_SPEED * (0.75 + 0.25 * ef.power),
							ef.climb,
							ef.ceiling
						)
						root.AssemblyLinearVelocity = root.AssemblyLinearVelocity:Lerp(target, math.min(dt * 4, 1))
							+ Vector3.new(0, workspace.Gravity * dt, 0)
						root.AssemblyAngularVelocity = Vector3.new(3, 5, 2)
						humanoid.Health -= ef.footDps * dt
					end
				end
			end
		end
	end)

	publish(nil)
end

-- Makes a rover feel the weather: rain reduces grip, severe storms push it around, and a tornado
-- drags it in, picks it up and carries it up the funnel.
function Storm.affect(rover: Model)
	local chassis = rover.PrimaryPart
	local seat = rover:FindFirstChildOfClass("VehicleSeat")
	if not chassis or not seat then
		return
	end
	local rng = Random.new()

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

	-- Everything in the rover that moves on its own: the body (with its driver), the wheel hubs and the wheels
	local roots = {}
	local function findRoots()
		table.clear(roots)
		local seen = {}
		for _, part in rover:GetDescendants() do
			if part:IsA("BasePart") then
				local root = part.AssemblyRootPart
				if root and not seen[root] then
					seen[root] = true
					table.insert(roots, root)
				end
			end
		end
	end
	findRoots()
	local rootTimer = 0

	local ride = nil -- set while a tornado is carrying this rover
	local rideHumanoid = nil -- whoever was driving it

	local connection = RunService.Heartbeat:Connect(function(dt)
		rootTimer += dt
		if rootTimer >= 1 then
			rootTimer = 0
			findRoots()
		end

		local position = chassis.Position
		local tornado = StormInfo.tornado()
		local center = tornado.position
		local ef = EFScale.get(tornado.ef)
		local distance = Vector2.new(position.X - center.X, position.Z - center.Z).Magnitude

		-- Close enough to a tornado that's properly formed? It grabs the rover.
		if not ride and tornado.strength >= CAPTURE_MIN_STRENGTH and distance < ef.capture then
			findRoots()
			ride = {
				age = 0,
				ef = ef,
				extra = rng:NextNumber(0, 4),
				spin = Vector3.new(
					rng:NextNumber(-0.9, 0.9) * ef.power,
					RIDE_TURN * ef.power,
					rng:NextNumber(-0.9, 0.9) * ef.power
				),
				out = Vector3.new(0, FLING_UP * ef.power, 0),
			}
			rover:SetAttribute("Captured", true)
			pcall(function()
				chassis:SetNetworkOwner(nil) -- from here the server steers it
			end)
		end

		-- Caught: the server carries the rover round and up the funnel
		if ride then
			ride.age += dt
			local occupant = seat.Occupant
			if occupant then
				rideHumanoid = occupant
			end

			local weak = tornado.strength < RELEASE_BELOW
			if weak or ride.age > RIDE_MAX then
				-- Let go. A rover that was carried too long is thrown clear, and one that's lost its tornado just drops.
				if not weak then
					for _, root in roots do
						if root.Parent then
							root.AssemblyLinearVelocity = ride.out
						end
					end
				end
				ride = nil
				rover:SetAttribute("Captured", nil)
				rover:SetAttribute("TornadoGrab", 0)
				wind.Force = Vector3.zero
				pcall(function()
					chassis:SetNetworkOwnershipAuto()
				end)
				return
			end

			local rideEf = ride.ef
			local groundY = World.heightAt(center.X, center.Z)
			local target, radial, tangent = spiral(
				position,
				center,
				groundY,
				rideEf.radius * 1.2,
				rideEf.top / 200,
				ride.extra,
				RIDE_ORBIT_SPEED * (0.75 + 0.25 * rideEf.power),
				rideEf.climb,
				rideEf.ceiling
			)
			ride.out = (tangent * FLING_SPEED + radial * FLING_OUT + Vector3.new(0, FLING_UP, 0)) * rideEf.power

			-- Spin up over the first moments, and move every piece together so the suspension isn't torn apart
			local spin = ride.spin * math.min(ride.age / 1.5, 1)
			local blend = math.min(dt * 4, 1)
			local antiGravity = Vector3.new(0, workspace.Gravity * dt, 0) -- gives back what gravity takes each frame
			for _, root in roots do
				if root.Parent then
					local wanted = target + spin:Cross(root.Position - position)
					root.AssemblyLinearVelocity = root.AssemblyLinearVelocity:Lerp(wanted, blend) + antiGravity
					root.AssemblyAngularVelocity = spin
				end
			end

			wind.Force = Vector3.zero
			rover:SetAttribute("TornadoGrab", 1) -- switches off the slope traction downforce too
			return
		end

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

		-- Biome weather: dust storms shove you around, and snow, ice and frozen puddles make the ground slippery
		local biomeTime = Climate.time()
		local dust = Climate.dustAt(position, biomeTime)
		if dust > 0.02 then
			local w = Fronts.surfaceWind(position.X, position.Z)
			if w.Magnitude > 0.1 then
				push += w.Unit * dust * DUST_PUSH
			end
		end
		local snow = Climate.snowAt(position, rain, biomeTime)
		local ice = Climate.groundSnow(position)
		local slick = Puddles.iceAt(position)

		-- Wind comes in gusts that rise and fall
		local gust = math.clamp(0.7 + math.noise(os.clock() * 0.4, 3.7) * 1.2, 0.2, 1.3)
		local acceleration = push * WIND_ACCEL * gust

		-- A tornado's pull starts well before it can grab you, so there's time to drive away
		local grab = 0
		if tornado.strength > 0.05 and distance < ef.pull and distance > 0.5 then
			local inward = Vector3.new(center.X - position.X, 0, center.Z - position.Z) / distance
			local spin = Vector3.new(-inward.Z, 0, inward.X)
			grab = math.clamp((1 - distance / ef.pull) * 2, 0, 1) * tornado.strength
			acceleration += (inward * TORNADO_PULL + spin * TORNADO_SWIRL) * ef.power * grab
		end
		rover:SetAttribute("TornadoGrab", grab)

		wind.Force = acceleration * chassis.AssemblyMass

		-- Rain makes the wheels slippery, a heavy core much more so, and a tornado's pull takes the grip away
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

		-- Torn apart while it was holding someone: throw them clear
		if ride and rideHumanoid and rideHumanoid.Parent and rideHumanoid.Health > 0 then
			fling(rideHumanoid.Parent, ride.out)
		end
	end)
end

return Storm