local Lighting = game:GetService("Lighting")
local RunService = game:GetService("RunService")

local StormInfo = require(script.Parent.StormInfo)

local Wetness = {}

local WET_TIME = 50 -- seconds of full-strength rain to soak the ground
local DRY_NIGHT = 260 -- seconds for soaked ground to dry at night
local DRY_DAY = 120 -- ...and in full sun
local RAIN_START = 0.15 -- the rain has to be at least this strong to soak anything

local value = 0
local lastUpdate = 0

-- How soaked the ground around you is (0 to 1). It builds while it's raining where you are, and dries slowly afterward.
-- Every script that wants the wetness calls this, and the value is only advanced about 20 times a second.
function Wetness.get(): number
	if not RunService:IsClient() then
		return 0
	end

	local camera = workspace.CurrentCamera
	if not camera then
		return value
	end

	local now = os.clock()
	local dt = now - lastUpdate
	if dt >= 0.05 then
		lastUpdate = now
		dt = math.min(dt, 1)

		local rain = StormInfo.intensityAt(camera.CFrame.Position)
		if rain > RAIN_START then
			value += rain * dt / WET_TIME
		else
			local sun = math.clamp(math.sin((Lighting.ClockTime - 6) / 12 * math.pi), 0, 1)
			value -= dt / (DRY_NIGHT + (DRY_DAY - DRY_NIGHT) * sun)
		end
		value = math.clamp(value, 0, 1)
	end
	return value
end

return Wetness