local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local StormInfo = require(ReplicatedStorage.Shared.StormInfo)
local Storm = require(script.Parent.Storm)

local Hull = {}

local MAX_HULL = 100

-- Storm damage: starts once you're well inside, and grows toward the core
local STORM_THRESHOLD = 0.3 -- storm exposure where damage begins (0 to 1)
local MAX_STORM_DPS = 4 -- damage per second at the very center, at full strength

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

-- Gives a rover hit points. onDestroyed(driver) runs after it explodes.
function Hull.attach(rover: Model, onDestroyed: (Player?) -> ())
	local chassis = rover.PrimaryPart :: BasePart
	local seat = rover:FindFirstChildOfClass("VehicleSeat") :: VehicleSeat

	local hull = MAX_HULL
	local sinceDamage = 0
	local destroyed = false
	local publishTimer = 0

	-- Clients read these to draw the hull bar
	rover:SetAttribute("MaxHull", MAX_HULL)
	rover:SetAttribute("Hull", MAX_HULL)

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

	-- Storm exposure and repairs
	local connection = RunService.Heartbeat:Connect(function(dt)
		if destroyed then
			return
		end

		local exposure = StormInfo.intensityAt(chassis.Position)
		local stormDamage = MAX_STORM_DPS * math.clamp((exposure - STORM_THRESHOLD) / (1 - STORM_THRESHOLD), 0, 1)

		if stormDamage > 0 then
			damage(stormDamage * dt)
		else
			sinceDamage += dt
			if exposure < 0.05 and sinceDamage > REPAIR_DELAY and hull < MAX_HULL then
				hull = math.min(hull + REPAIR_RATE * dt, MAX_HULL)
			end
		end

		if destroyed then
			return
		end

		-- Smoke when damaged, fire when critical
		smoke.Enabled = hull < 45
		fire.Enabled = hull < 20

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
	end)
end

return Hull