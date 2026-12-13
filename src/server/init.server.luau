local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Lighting = game:GetService("Lighting")

local World = require(script.World)
local Vegetation = require(script.Vegetation)
local Puddles = require(script.Puddles)
local Rover = require(script.Rover)
local RoverBody = require(script.RoverBody)
local Traction = require(script.Traction)
local Storm = require(script.Storm)
local Forecast = require(script.Forecast)
local Convective = require(script.Convective)
local Warnings = require(script.Warnings)
local TornadoData = require(script.TornadoData)
local DamagePaths = require(script.DamagePaths)
local DamageSurvey = require(script.DamageSurvey)
local Hull = require(script.Hull)
local Recovery = require(script.Recovery)
local Balloons = require(script.Balloons)
local Sites = require(script.Sites)
local FieldLaunch = require(script.FieldLaunch)
local Sirens = require(script.Sirens)
local Progress = require(script.Progress)
local Horn = require(script.Horn)

-- Nobody spawns until the terrain exists, or they'd fall into the void
Players.CharacterAutoLoads = false

-- Channel the server uses to tell players about new readings
local readingEvent = Instance.new("RemoteEvent")
readingEvent.Name = "ReadingCollected"
readingEvent.Parent = ReplicatedStorage

-- Day/night cycle: a full day takes 8 minutes
Lighting.ClockTime = 9
RunService.Heartbeat:Connect(function(dt)
	Lighting.ClockTime = (Lighting.ClockTime + dt * 0.05) % 24
end)

-- PHASE 1: everything the players' screens wait for.
-- None of this needs the finished terrain (the sites, stations, sirens and storms all work from the
-- terrain formula), so it's all created right away, before the slow terrain build starts.
-- That way a client never waits on something that doesn't exist yet.
Progress.start()
Horn.start()
World.publishMap()

Sites.create() -- the survey beacons and their weather stations
Sirens.create()
Puddles.prepare()
Vegetation.start() -- after Sites and Sirens exist, so plants keep clear of them (it only builds near players)
Balloons.start()
Sites.start(readingEvent)
FieldLaunch.start(readingEvent)
Storm.start()
Forecast.start()
Convective.start()
Warnings.start()
TornadoData.start()
DamagePaths.start()
DamageSurvey.start()

-- PHASE 2: the terrain itself (this is the slow part, and the loading screen follows its progress)
World.generate()

-- Puddles need to raycast against the finished terrain
task.spawn(Puddles.create)
Puddles.start()

local roverOf: { [Player]: Model } = {}
local slotOf: { [Player]: number } = {}
local nextSlot = 0

-- Builds a player's rover at their parking spot, replacing any rover they already have
local function spawnRoverFor(player: Player)
	local old = roverOf[player]
	if old then
		old:Destroy()
	end

	-- Each player gets their own parking spot beside the start point
	local slot = slotOf[player]
	if not slot then
		slot = nextSlot
		nextSlot += 1
		slotOf[player] = slot
	end
	local x = (slot % 5 - 2) * 14
	local z = -10 - math.floor(slot / 5) * 14

	local rover = Rover.spawn(CFrame.new(x, World.heightAt(x, z) + 6, z))
	rover:SetAttribute("OwnerUserId", player.UserId)
	rover:SetAttribute("OwnerName", player.DisplayName)
	RoverBody.setName(rover, player.DisplayName)
	roverOf[player] = rover

	Storm.affect(rover)
	Recovery.attach(rover)
	Traction.attach(rover)

	-- Suspension upgrades apply immediately, even while driving
	Rover.setSuspension(rover, player:GetAttribute("SuspensionLevel") or 0)
	local suspensionConnection = player:GetAttributeChangedSignal("SuspensionLevel"):Connect(function()
		Rover.setSuspension(rover, player:GetAttribute("SuspensionLevel") or 0)
	end)
	rover.Destroying:Connect(function()
		suspensionConnection:Disconnect()
	end)

	Hull.attach(rover, function(driver)
		if roverOf[player] == rover then
			roverOf[player] = nil
		end

		local character = driver and driver.Character
		task.delay(Hull.RESPAWN_DELAY, function()
			-- If the driver already respawned on their own, reloading would reset them twice
			if driver and driver.Parent and driver.Character == character then
				driver:LoadCharacter()
			end
			if player.Parent and not roverOf[player] then
				spawnRoverFor(player)
			end
		end)
	end)
end

local function setup(player: Player)
	player.CharacterAdded:Connect(function()
		spawnRoverFor(player)
	end)
	if player.Character then
		spawnRoverFor(player)
	end
end

Players.PlayerAdded:Connect(setup)
for _, player in Players:GetPlayers() do
	setup(player)
end

Players.PlayerRemoving:Connect(function(player)
	local rover = roverOf[player]
	if rover then
		rover:Destroy()
	end
	roverOf[player] = nil
	slotOf[player] = nil
end)

-- Everything is built: open the doors
ReplicatedStorage:SetAttribute("WorldReady", true)
Players.CharacterAutoLoads = true
for _, player in Players:GetPlayers() do
	task.spawn(function()
		player:LoadCharacter()
	end)
end

-- Falling out of the world: if a rover or a player drops into the void or gets thrown off the map, reset them
local WorldGen = require(ReplicatedStorage.Shared.WorldGen)
local VOID_Y = WorldGen.FLOOR - 40 -- the terrain bottoms out at FLOOR
local EDGE = WorldGen.SIZE / 2 + 250 -- how far past the map edge counts as off the map

local function outOfBounds(position: Vector3): boolean
	return position.Y < VOID_Y or math.abs(position.X) > EDGE or math.abs(position.Z) > EDGE
end

task.spawn(function()
	local busy = {}
	while true do
		task.wait(0.5)
		for _, player in Players:GetPlayers() do
			if busy[player] then
				continue
			end

			local lost = false

			local rover = roverOf[player]
			if rover then
				local chassis = rover.PrimaryPart
				if not rover.Parent or not chassis or not chassis.Parent or outOfBounds(chassis.Position) then
					lost = true
				end
			end

			local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
			if root and outOfBounds(root.Position) then
				lost = true
			end

			if lost then
				busy[player] = true
				task.spawn(function()
					if roverOf[player] then
						roverOf[player]:Destroy()
					end
					player:LoadCharacter() -- the new character comes with a fresh rover
					task.wait(2)
					busy[player] = nil
				end)
			end
		end
	end
end)