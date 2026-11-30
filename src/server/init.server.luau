local World = require(script.World)
local Rover = require(script.Rover)

World.generate()

local roverX, roverZ = 0, -10
Rover.spawn(CFrame.new(roverX, World.heightAt(roverX, roverZ) + 6, roverZ))