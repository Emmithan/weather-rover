local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local StormInfo = require(ReplicatedStorage.Shared.StormInfo)
local Upgrades = require(ReplicatedStorage.Shared.Upgrades)
local Storm = require(script.Parent.Storm)

local Hull = {}

-- Storm damage: starts once you're well inside, and grows toward the core
-- Storm damage: starts once you're well inside, and grows toward the core
local STORM_THRESHOLD = 0.3 -- storm exposure where damage begins (0 to 1)
local MAX_STORM_DPS = 2 -- damage per second at the very center, at full strength
local HAIL_DPS = 7 -- damage per second at the center of the hail core
local TORNADO_DPS = 260 -- damage per second at the center of the tornado
local TORNADO_KILL_RADIUS = 50 -- studs from the center where it starts to hurt

-- Lightning damage: the closer the strike, the worse it is
local STRIKE_RADIUS = 30 -- studs
local STRIKE_MIN_DAMAGE = 15 -- at the edge of the radius
local STRIKE_MAX_DAMAGE = 40 -- a direct hit

-- Field repairs
local REPAIR_DELAY = 8 -- seconds without damage before repairs begin
local REPAIR_RATE = 1.5 -- hull points per second, only while clear of the storm

local RESPAWN_DELAY = 6 -- how long the player waits for a new rover

-- Tells a player their rover was destroyed
local destroyedEvent = Instance.new("RemoteEvent")
destroyedEvent.Name = "RoverDestroyed"
destroyedEvent.Parent = ReplicatedStorage

Hull.RESPAWN_DELAY = RESPAWN_DELAY

-- Other scripts report impacts here: Hull.Impact:Fire(rover, amount)
Hull.Impact = Instance.new("BindableEvent")

-- Every rover that currently has a hull, so other scripts can find them
Hull.rovers = {}

-- Maximum hull for a rover, based on its owner's Hull Plating level
local function maxHullFor(rover: Model): number
	local userId = rover:GetAttribute("OwnerUserId")
	local owner = userId and Players:GetPlayerByUserId(userId)
	local level = owner and owner:GetAttribute("HullLevel") or 0
	return Upgrades.maxHull(level)
end

-- Gives a rover hit points. onDestroyed(driver) runs after it explodes.
function Hull.attach(rover: Model, onDestroyed: (Player?) -> ())
	local chassis = rover.PrimaryPart :: BasePart
	local seat = rover:FindFirstChildOfClass("VehicleSeat") :: VehicleSeat

	local maxHull = maxHullFor(rover)
	local hull = maxHull
	local sinceDamage = 0
	local destroyed = false
	local publishTimer = 0

	-- Clients read these to draw the hull bar
	rover:SetAttribute("MaxHull", maxHull)
	rover:SetAttribute("Hull", hull)

	-- Damage effects
	local smoke = Instance.new("Smoke")
	smoke.Color = Color3.fromRGB(70, 70, 75)
	smoke.Opacity = 0.6
	smoke.RiseVelocity = 8
	smoke.Size = 5
	smoke.Enabled = false
	smoke.Parent = chassis

	local fire = Instance.new("Fire")
	fire.Size = 7
	fire.Heat = 9
	fire.Enabled = false
	fire.Parent = chassis

	local function destroy()
		destroyed = true
		rover:SetAttribute("Hull", 0)

		-- Remember who was driving so they can respawn
		local driver: Player? = nil
		local occupant = seat.Occupant
		if occupant then
			driver = Players:GetPlayerFromCharacter(occupant.Parent)
		end

		-- Visual-only explosion (no force, no terrain craters)
		local explosion = Instance.new("Explosion")
		explosion.Position = chassis.Position
		explosion.BlastRadius = 14
		explosion.BlastPressure = 0
		explosion.DestroyJointRadiusPercent = 0
		explosion.ExplosionType = Enum.ExplosionType.NoCraters
		explosion.Parent = workspace

		if driver then
			destroyedEvent:FireClient(driver, RESPAWN_DELAY)
		end

		rover:Destroy()
		onDestroyed(driver)
	end

	local function damage(amount: number)
		if destroyed or amount <= 0 then
			return
		end
		hull = math.max(hull - amount, 0)
		sinceDamage = 0
		if hull <= 0 then
			destroy()
		end
	end

	-- Lightning strikes
	local strikeConnection = Storm.Struck.Event:Connect(function(position: Vector3)
		if destroyed then
			return
		end
		local offset = Vector3.new(chassis.Position.X - position.X, 0, chassis.Position.Z - position.Z)
		local distance = offset.Magnitude
		if distance < STRIKE_RADIUS then
			damage(STRIKE_MIN_DAMAGE + (STRIKE_MAX_DAMAGE - STRIKE_MIN_DAMAGE) * (1 - distance / STRIKE_RADIUS))
		end
	end)

	-- Impacts from flying debris
	Hull.rovers[rover] = true
	local impactConnection = Hull.Impact.Event:Connect(function(target: Model, amount: number)
		if target == rover then
			damage(amount)
		end
	end)

	-- Storm exposure, repairs and upgrades
	local connection = RunService.Heartbeat:Connect(function(dt)
		if destroyed then
			return
		end

		-- A hull upgrade raises the maximum and repairs the extra plating
		local newMax = maxHullFor(rover)
		if newMax ~= maxHull then
			hull += math.max(newMax - maxHull, 0)
			maxHull = newMax
			hull = math.min(hull, maxHull)
			rover:SetAttribute("MaxHull", maxHull)
		end

		local exposure = StormInfo.intensityAt(chassis.Position)
		local stormDamage = MAX_STORM_DPS * math.clamp((exposure - STORM_THRESHOLD) / (1 - STORM_THRESHOLD), 0, 1)
		local zones = StormInfo.zones(chassis.Position)
		stormDamage += HAIL_DPS * math.clamp((zones.hail - 0.1) / 0.9, 0, 1)

		local tornado = StormInfo.tornado()
		if tornado.strength > 0.05 then
			local distance = Vector2.new(chassis.Position.X - tornado.position.X, chassis.Position.Z - tornado.position.Z).Magnitude
			if distance < TORNADO_KILL_RADIUS then
				stormDamage += TORNADO_DPS * (1 - distance / TORNADO_KILL_RADIUS) ^ 1.5 * tornado.strength
			end
		end

		if stormDamage > 0 then
			damage(stormDamage * dt)
		else
			sinceDamage += dt
			if exposure < 0.05 and sinceDamage > REPAIR_DELAY and hull < maxHull then
				hull = math.min(hull + REPAIR_RATE * dt, maxHull)
			end
		end

		if destroyed then
			return
		end

		-- Smoke when damaged, fire when critical (as a fraction of max hull)
		local fraction = hull / maxHull
		smoke.Enabled = fraction < 0.45
		fire.Enabled = fraction < 0.2

		-- Share the hull value with the player 10 times per second
		publishTimer += dt
		if publishTimer >= 0.1 then
			publishTimer = 0
			rover:SetAttribute("Hull", math.floor(hull + 0.5))
		end
	end)

	rover.Destroying:Connect(function()
		connection:Disconnect()
		strikeConnection:Disconnect()
		impactConnection:Disconnect()
		Hull.rovers[rover] = nil
	end)
end

return Hull