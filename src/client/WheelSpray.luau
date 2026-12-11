local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Ripples = require(script.Parent.Ripples)
local PuddleView = require(script.Parent.PuddleView)
local Wetness = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Wetness"))

local WheelSpray = {}

local WHEEL_NAMES = { "FrontLeft", "MidLeft", "BackLeft", "FrontRight", "MidRight", "BackRight" }

local RANGE = 120 -- only rovers this close to the camera throw spray
local SCAN_EVERY = 0.5 -- how often to look for new rovers
local CHECK_EVERY = 0.1 -- how often each wheel checks what's under it
local MIN_SPEED = 2 -- below this speed there's no spray (studs per second)
local FULL_SPEED = 20 -- the speed at which spray reaches full strength

local SPLASH_RATE = 140 -- droplets per second from a wheel in a puddle at full speed
local MIST_RATE = 36 -- mist puffs per second in a puddle at full speed
local MUD_RATE = 50 -- mud droplets per second on soaked ground at full speed
local WET_START = 0.2 -- ground wetness at which wheels start kicking up mud
local BURST = 30 -- extra droplets when a wheel first hits the water at speed
local WAKE_EVERY = 0.14 -- seconds between wake rings behind a wheel in a puddle

-- A soft round dot, used for droplets and mist. Swap in your own texture if you like.
local DROP_TEXTURE = "rbxasset://textures/particles/smoke_main.dds"

local WATER_COLOR = Color3.fromRGB(205, 220, 235)
local MIST_COLOR = Color3.fromRGB(215, 225, 235)
local MUD_DEFAULT = Color3.fromRGB(84, 70, 52)
local MUD_COLORS = {
	[Enum.Material.Sand] = Color3.fromRGB(160, 140, 100),
	[Enum.Material.Rock] = Color3.fromRGB(110, 108, 106),
	[Enum.Material.Grass] = Color3.fromRGB(84, 70, 52),
	[Enum.Material.Snow] = Color3.fromRGB(238, 242, 247),
}

local started = false

local function keys(...: NumberSequenceKeypoint): NumberSequence
	return NumberSequence.new({ ... })
end

local function makeSplash(parent: Instance): ParticleEmitter
	local emitter = Instance.new("ParticleEmitter")
	emitter.Texture = DROP_TEXTURE
	emitter.Color = ColorSequence.new(WATER_COLOR)
	emitter.LightInfluence = 0.8
	emitter.LockedToPart = false
	emitter.EmissionDirection = Enum.NormalId.Front
	emitter.SpreadAngle = Vector2.new(28, 28)
	emitter.Lifetime = NumberRange.new(0.45, 0.85)
	emitter.Speed = NumberRange.new(10, 20)
	emitter.Acceleration = Vector3.new(0, -70, 0)
	emitter.Size = keys(NumberSequenceKeypoint.new(0, 0.5), NumberSequenceKeypoint.new(1, 0.15))
	emitter.Transparency = keys(
		NumberSequenceKeypoint.new(0, 0.15),
		NumberSequenceKeypoint.new(0.7, 0.4),
		NumberSequenceKeypoint.new(1, 1)
	)
	emitter.Rate = 0
	emitter.Parent = parent
	return emitter
end

local function makeMist(parent: Instance): ParticleEmitter
	local emitter = Instance.new("ParticleEmitter")
	emitter.Texture = DROP_TEXTURE
	emitter.Color = ColorSequence.new(MIST_COLOR)
	emitter.LightInfluence = 0.9
	emitter.LockedToPart = false
	emitter.EmissionDirection = Enum.NormalId.Front
	emitter.SpreadAngle = Vector2.new(50, 50)
	emitter.Lifetime = NumberRange.new(0.8, 1.4)
	emitter.Speed = NumberRange.new(3, 7)
	emitter.Acceleration = Vector3.new(0, 3, 0)
	emitter.Rotation = NumberRange.new(0, 360)
	emitter.RotSpeed = NumberRange.new(-40, 40)
	emitter.Size = keys(NumberSequenceKeypoint.new(0, 1.6), NumberSequenceKeypoint.new(1, 4.5))
	emitter.Transparency = keys(
		NumberSequenceKeypoint.new(0, 0.8),
		NumberSequenceKeypoint.new(0.3, 0.75),
		NumberSequenceKeypoint.new(1, 1)
	)
	emitter.Rate = 0
	emitter.Parent = parent
	return emitter
end

local function makeMud(parent: Instance): ParticleEmitter
	local emitter = Instance.new("ParticleEmitter")
	emitter.Texture = DROP_TEXTURE
	emitter.Color = ColorSequence.new(MUD_DEFAULT)
	emitter.LightInfluence = 1
	emitter.LockedToPart = false
	emitter.EmissionDirection = Enum.NormalId.Front
	emitter.SpreadAngle = Vector2.new(25, 25)
	emitter.Lifetime = NumberRange.new(0.4, 0.8)
	emitter.Speed = NumberRange.new(8, 16)
	emitter.Acceleration = Vector3.new(0, -65, 0)
	emitter.Size = keys(NumberSequenceKeypoint.new(0, 0.45), NumberSequenceKeypoint.new(1, 0.15))
	emitter.Transparency = keys(NumberSequenceKeypoint.new(0, 0.1), NumberSequenceKeypoint.new(1, 1))
	emitter.Rate = 0
	emitter.Parent = parent
	return emitter
end

function WheelSpray.start()
	if started then
		return
	end
	started = true
	PuddleView.start()
	Ripples.start()

	local folder = Instance.new("Folder")
	folder.Name = "WheelSpray"
	folder.Parent = workspace

	-- Only the terrain counts as ground when checking what's under a wheel
	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Include
	rayParams.FilterDescendantsInstances = { workspace.Terrain }

	local tracked = {}

	-- Gives a wheel an invisible helper that follows its contact patch and holds the emitters
	local function track(wheel: BasePart, chassis: BasePart)
		local helper = Instance.new("Part")
		helper.Name = "SprayPoint"
		helper.Anchored = true
		helper.CanCollide = false
		helper.CanQuery = false
		helper.CanTouch = false
		helper.CastShadow = false
		helper.Transparency = 1
		helper.Size = Vector3.new(0.5, 0.5, 0.5)
		helper.Position = wheel.Position
		helper.Parent = folder

		tracked[wheel] = {
			chassis = chassis,
			helper = helper,
			splash = makeSplash(helper),
			mist = makeMist(helper),
			mud = makeMud(helper),
			timer = math.random() * CHECK_EVERY, -- spreads the ground checks out so they don't all land on one frame
			grounded = false,
			material = nil,
			colorMaterial = nil,
			puddle = nil,
			inWater = false,
			nextWake = 0,
		}
	end

	local function untrack(wheel: BasePart)
		local data = tracked[wheel]
		if data then
			data.helper:Destroy()
			tracked[wheel] = nil
		end
	end

	local scanTimer = SCAN_EVERY

	RunService.RenderStepped:Connect(function(dt)
		-- Look for rovers (and any wheels we aren't following yet)
		scanTimer += dt
		if scanTimer >= SCAN_EVERY then
			scanTimer = 0
			for _, rover in workspace:GetChildren() do
				if rover.Name == "Rover" and rover:IsA("Model") and rover.PrimaryPart then
					for _, name in WHEEL_NAMES do
						local wheel = rover:FindFirstChild(name)
						if wheel and wheel:IsA("BasePart") and not tracked[wheel] then
							track(wheel, rover.PrimaryPart)
						end
					end
				end
			end
		end

		local cameraPosition = workspace.CurrentCamera.CFrame.Position
		local wetness = Wetness.get()
		local mudAmount = math.clamp((wetness - WET_START) / (1 - WET_START), 0, 1)
		local now = os.clock()

		for wheel, data in tracked do
			if not wheel:IsDescendantOf(workspace) or not data.chassis:IsDescendantOf(workspace) then
				untrack(wheel)
				continue
			end

			local position = wheel.Position
			if (position - cameraPosition).Magnitude > RANGE then
				data.splash.Rate = 0
				data.mist.Rate = 0
				data.mud.Rate = 0
				data.inWater = false
				continue
			end

			local radius = wheel.Size.Y / 2
			local bottom = position - Vector3.new(0, radius, 0)

			-- What's under the wheel? (checked 10 times a second)
			data.timer += dt
			if data.timer >= CHECK_EVERY then
				data.timer = 0
				local hit = workspace:Raycast(position, Vector3.new(0, -(radius + 1.2), 0), rayParams)
				data.grounded = hit ~= nil
				data.material = if hit then hit.Material else nil
				data.puddle = nil

				if hit then
					for _, puddle in PuddleView.list do
						if
							PuddleView.level(puddle) > 0.08
							and (puddle.Position - bottom).Magnitude < 14
							and PuddleView.contains(puddle, bottom, 1.2)
						then
							data.puddle = puddle
							break
						end
					end
				end
			end

			-- Spray strength follows the rover's speed over the ground
			local velocity = data.chassis.AssemblyLinearVelocity
			local flat = Vector3.new(velocity.X, 0, velocity.Z)
			local speed = flat.Magnitude
			local factor = math.clamp((speed - MIN_SPEED) / (FULL_SPEED - MIN_SPEED), 0, 1)

			-- Aim the spray up and back, away from the direction of travel
			local origin = bottom + Vector3.new(0, 0.3, 0)
			if speed > 1 then
				local direction = (-flat.Unit * 0.7 + Vector3.yAxis * 0.9).Unit
				data.helper.CFrame = CFrame.lookAt(origin, origin + direction)
			else
				data.helper.Position = origin
			end

			local puddle = data.puddle
			local inWater = puddle ~= nil and data.grounded

			if inWater then
				local level = PuddleView.level(puddle)
				data.splash.Rate = SPLASH_RATE * factor * (0.5 + 0.5 * level)
				data.splash.Speed = NumberRange.new(5 + 8 * factor, 10 + 14 * factor)
				data.mist.Rate = MIST_RATE * factor
				data.mud.Rate = 0

				local surface = Vector3.new(bottom.X, puddle.Position.Y + 0.14, bottom.Z)

				-- A big splash and ring the moment the wheel hits the water
				if not data.inWater and factor > 0.15 then
					data.splash:Emit(math.floor(BURST * factor))
					Ripples.spawn(surface, 4.5, 1.1)
				end

				-- A trail of rings behind the wheel
				if factor > 0.1 and now >= data.nextWake then
					data.nextWake = now + WAKE_EVERY
					Ripples.spawn(surface, 2 + 2 * factor, 0.9)
				end
			else
				data.splash.Rate = 0
				data.mist.Rate = 0
				local powder = data.material == Enum.Material.Snow
				data.mud.Rate = if data.grounded then MUD_RATE * factor * (if powder then 1.4 else mudAmount) else 0

				if data.material ~= data.colorMaterial then
					data.colorMaterial = data.material
					data.mud.Color = ColorSequence.new(MUD_COLORS[data.material] or MUD_DEFAULT)
				end
			end

			data.inWater = inWater
		end
	end)
end

return WheelSpray