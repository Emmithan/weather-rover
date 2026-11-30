local Lighting = game:GetService("Lighting")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local StormInfo = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("StormInfo"))

local StormVisuals = {}

-- How the world looks at full storm strength
local STORM_DENSITY = 1.0
local STORM_HAZE = 2.5
local STORM_COLOR = Color3.fromRGB(120, 126, 138)
local STORM_DECAY = Color3.fromRGB(55, 60, 70)
local DARKEN = -0.50
local DESATURATE = -0.50
local RAIN_RATE = 2100
local RAIN_SLANT = 70
local MAX_SHAKE = 0.08
local CALM_WIND = 4 -- gentle breeze strength when the sky is clear
local STORM_WIND = 40 -- grass-thrashing strength at the heart of the storm

local function lerp(a: number, b: number, t: number): number
	return a + (b - a) * t
end

function StormVisuals.start()
	local camera = workspace.CurrentCamera

	-- Fog: use the world's atmosphere if there is one, otherwise make a clear one
	local atmosphere = Lighting:FindFirstChildOfClass("Atmosphere")
	if not atmosphere then
		atmosphere = Instance.new("Atmosphere")
		atmosphere.Density = 0.25
		atmosphere.Offset = 0.1
		atmosphere.Glare = 0
		atmosphere.Haze = 0
		atmosphere.Color = Color3.fromRGB(190, 200, 215)
		atmosphere.Decay = Color3.fromRGB(110, 120, 135)
		atmosphere.Parent = Lighting
	end
	local base = {
		Density = atmosphere.Density,
		Haze = atmosphere.Haze,
		Color = atmosphere.Color,
		Decay = atmosphere.Decay,
	}

	-- Darker, grayer look
	local correction = Instance.new("ColorCorrectionEffect")
	correction.Parent = Lighting

	-- Rain: an invisible emitter that follows the camera
	local rainPart = Instance.new("Part")
	rainPart.Name = "RainEmitter"
	rainPart.Anchored = true
	rainPart.CanCollide = false
	rainPart.CanQuery = false
	rainPart.CanTouch = false
	rainPart.Transparency = 1
	rainPart.Size = Vector3.new(90, 1, 90)
	rainPart.Parent = camera

	local rain = Instance.new("ParticleEmitter")
	rain.Color = ColorSequence.new(Color3.fromRGB(190, 210, 235))
	rain.Size = NumberSequence.new(0.18)
	rain.Transparency = NumberSequence.new(0.35)
	rain.Lifetime = NumberRange.new(0.5, 0.7)
	rain.Speed = NumberRange.new(90, 110)
	rain.EmissionDirection = Enum.NormalId.Bottom
	rain.SpreadAngle = Vector2.new(2, 2)
	rain.Rate = 0
	rain.Enabled = false
	rain.Parent = rainPart

	local exposure = 0

	RunService:BindToRenderStep("StormVisuals", Enum.RenderPriority.Camera.Value + 1, function(dt)
		local storm = StormInfo.get()
		local target = StormInfo.intensityAt(camera.CFrame.Position, storm)
		exposure = lerp(exposure, target, math.min(dt * 2, 1))

		-- Fog closes in
		atmosphere.Density = lerp(base.Density, STORM_DENSITY, exposure)
		atmosphere.Haze = lerp(base.Haze, STORM_HAZE, exposure)
		atmosphere.Color = base.Color:Lerp(STORM_COLOR, exposure)
		atmosphere.Decay = base.Decay:Lerp(STORM_DECAY, exposure)

        -- Grass and clouds sway with the wind, in gusts
		local gust = math.clamp(0.8 + math.noise(os.clock() * 0.35, 8.2) * 0.9, 0.4, 1.3)
		local windStrength = (CALM_WIND + (STORM_WIND - CALM_WIND) * exposure) * gust
		workspace.GlobalWind = storm.direction * windStrength

		-- World gets darker and grayer, starting well before you reach the storm
		local wide = { center = storm.center, intensity = storm.intensity, radius = storm.radius * 2.5 }
		local nearby = StormInfo.intensityAt(camera.CFrame.Position, wide)
		correction.Brightness = DARKEN * exposure - 0.06 * nearby
		correction.Saturation = DESATURATE * exposure - 0.15 * nearby

		-- Rain, slanted by the wind
		rain.Enabled = exposure > 0.05
		rain.Rate = RAIN_RATE * exposure
		rain.Acceleration = storm.direction * RAIN_SLANT * exposure
		rainPart.CFrame = CFrame.new(camera.CFrame.Position + Vector3.new(0, 45, 0))

		-- Camera rattles in strong wind
		if exposure > 0.1 then
			local t = os.clock()
			local amount = MAX_SHAKE * exposure * exposure
			camera.CFrame = camera.CFrame
				* CFrame.Angles(
					math.noise(t * 9, 1.3) * amount,
					math.noise(t * 9, 5.7) * amount,
					math.noise(t * 7, 9.1) * amount
				)
		end
	end)
end

return StormVisuals