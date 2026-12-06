local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Lighting = game:GetService("Lighting")

local World = require(script.World)
local Vegetation = require(script.Vegetation)
local Puddles = require(script.Puddles)
local Rover = require(script.Rover)
local Traction = require(script.Traction)
local Storm = require(script.Storm)
local Warnings = require(script.Warnings)
local Hull = require(script.Hull)
local Recovery = require(script.Recovery)
local Sites = require(script.Sites)
local Progress = require(script.Progress)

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

Progress.start()
World.generate()
World.publishMap()
Sites.create()
task.spawn(Vegetation.create)
Vegetation.start()
task.spawn(Puddles.create)
Puddles.start()
Sites.start(readingEvent)
Storm.start()
Warnings.start()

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

		task.delay(Hull.RESPAWN_DELAY, function()
			if driver and driver.Parent then
				driver:LoadCharacter()
			end
			-- Reloading the driver may have already built the rover; otherwise build it now
			if player.Parent and not roverOf[player] then
				spawnRoverFor(player)
			end
		end)
	end)
end

local function setup(player: Player)
	player.CharacterAdded:Connect(function()
		if not roverOf[player] then
			spawnRoverFor(player)
		end
	end)
	if player.Character and not roverOf[player] then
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