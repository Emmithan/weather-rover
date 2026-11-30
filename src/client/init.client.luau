local HUD = require(script.HUD)
local StormWarning = require(script.StormWarning)
local StormVisuals = require(script.StormVisuals)
local StormCloud = require(script.StormCloud)
local LightningFX = require(script.LightningFX)

-- Storm modules first: HUD.start() waits for the world to finish building
StormWarning.start()
StormVisuals.start()
StormCloud.start()
LightningFX.start()
HUD.start()