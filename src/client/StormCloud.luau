local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local StormInfo = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("StormInfo"))

local StormCloud = {}

-- Soft smoke puff that ships with Roblox
local SMOKE = "rbxasset://textures/particles/smoke_main.dds"

-- Each layer is a flat patch of the sky that emits big, slow cloud puffs
local LAYERS = {
	{ -- upper cloud mass
		height = 185,
		width = 1.6,
		rate = 10,
		lifetime = { 14, 18 },
		size = { 80, 100 },
		color = Color3.fromRGB(78, 82, 92),
		transparency = 0.35,
		speed = { 0.5, 2 },
		direction = Enum.NormalId.Top,
	},
	{ -- darker underbelly
		height = 150,
		width = 1.5,
		rate = 8,
		lifetime = { 14, 18 },
		size = { 65, 85 },
		color = Color3.fromRGB(42, 46, 55),
		transparency = 0.4,
		speed = { 0.5, 2 },
		direction = Enum.NormalId.Top,
	},
	{ -- rain curtains falling from the cloud base
		height = 140,
		width = 1.2,
		rate = 14,
		lifetime = { 3.2, 3.8 },
		size = { 26, 38 },
		color = Color3.fromRGB(140, 150, 165),
		transparency = 0.82,
		speed = { 38, 44 },
		direction = Enum.NormalId.Bottom,
	},
}

function StormCloud.start()
	local radius = StormInfo.get().radius

	local folder = Instance.new("Folder")
	folder.Name = "StormCloud"
	folder.Parent = workspace

	local layers = {}

	for _, config in LAYERS do
		local part = Instance.new("Part")
		part.Anchored = true
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.CastShadow = false
		part.Transparency = 1
		part.Size = Vector3.new(radius * config.width, 4, radius * config.width)
		part.Parent = folder

		local emitter = Instance.new("ParticleEmitter")
		emitter.Texture = SMOKE
		emitter.Color = ColorSequence.new(config.color)
		emitter.LockedToPart = true
		emitter.LightInfluence = 0.5
		emitter.Lifetime = NumberRange.new(config.lifetime[1], config.lifetime[2])
		emitter.Speed = NumberRange.new(config.speed[1], config.speed[2])
		emitter.EmissionDirection = config.direction
		emitter.SpreadAngle = Vector2.new(5, 5)
		emitter.Rotation = NumberRange.new(0, 360)
		emitter.RotSpeed = NumberRange.new(-6, 6)
		emitter.Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, config.size[1], 20),
			NumberSequenceKeypoint.new(1, config.size[2], 25),
		})
		emitter.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.2, config.transparency),
			NumberSequenceKeypoint.new(0.8, config.transparency),
			NumberSequenceKeypoint.new(1, 1),
		})
		emitter.Rate = 0
		emitter.Enabled = false
		emitter.Parent = part

		table.insert(layers, { part = part, emitter = emitter, height = config.height, rate = config.rate })
	end

	local current: Vector3? = nil

	RunService.RenderStepped:Connect(function(dt)
		local storm = StormInfo.get()
		local target = Vector3.new(storm.center.X, 0, storm.center.Z)

		-- Glide toward the storm's published position (it updates 10 times a second)
		if not current or storm.intensity <= 0.01 then
			current = target
		else
			current = current:Lerp(target, math.min(dt * 3, 1))
		end

		for _, layer in layers do
			layer.part.CFrame = CFrame.new(current.X, layer.height, current.Z)
			layer.emitter.Rate = layer.rate * storm.intensity
			layer.emitter.Enabled = storm.intensity > 0.02
		end
	end)
end

return StormCloud