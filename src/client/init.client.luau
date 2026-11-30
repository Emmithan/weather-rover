local HUD = require(script.HUD)
local StormWarning = require(script.StormWarning)
local StormVisuals = require(script.StormVisuals)

-- Storm modules first: HUD.start() waits for the world to finish building
StormWarning.start()
StormVisuals.start()
HUD.start()