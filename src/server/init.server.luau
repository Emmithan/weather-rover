local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Lighting = game:GetService("Lighting")

local World = require(script.World)
local Rover = require(script.Rover)
local Sites = require(script.Sites)
local Storm = require(script.Storm)
local Hull = require(script.Hull)
local Recovery = require(script.Recovery)

-- Channel the server uses to tell players about new readings
local readingEvent = Instance.new("RemoteEvent")
readingEvent.Name = "ReadingCollected"
readingEvent.Parent = ReplicatedStorage

-- Day/night cycle: a full day takes 8 minutes
Lighting.ClockTime = 9
RunService.Heartbeat:Connect(function(dt)
	Lighting.ClockTime = (Lighting.ClockTime + dt * 0.05) % 24
end)

World.generate()
Sites.create()
Sites.start(readingEvent)
Storm.start()

-- Builds a rover at the start point. If it's destroyed, a new one (and the driver) respawn.
local function spawnRover()
	local x, z = 0, -10
	local rover = Rover.spawn(CFrame.new(x, World.heightAt(x, z) + 6, z))
	Storm.affect(rover)
    Recovery.attach(rover)

	Hull.attach(rover, function(driver)
		task.delay(Hull.RESPAWN_DELAY, function()
			spawnRover()
			if driver and driver.Parent then
				driver:LoadCharacter()
			end
		end)
	end)
end

spawnRover()