local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local StormInfo = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("StormInfo"))
local PuddleView = require(script.Parent.PuddleView)

local Ripples = {}

local POOL = 30 -- most rings visible at once (lower this if performance suffers)
local RANGE = 140 -- only puddles this close to the camera get ripples
local RATE = 4 -- ripples per second on a full puddle in heavy rain
local MIN_SIZE = 0.3 -- ring width when it appears
local MAX_SIZE = 3.2 -- widest a rain ripple gets
local MIN_LIFE = 0.8 -- seconds a ripple lasts
local MAX_LIFE = 1.4
local CHECK_EVERY = 0.25 -- how often the rain rate at each puddle is re-checked
local RING_COLOR = Color3.fromRGB(225, 238, 255)

local pool = {}
local started = false

local function newRipple(folder: Folder)
	local part = Instance.new("Part")
	part.Name = "Ripple"
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Transparency = 1
	part.Size = Vector3.new(MIN_SIZE, 0.05, MIN_SIZE)
	part.Parent = folder

	-- The ring is a circle outline drawn on the top face
	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Top
	gui.SizingMode = Enum.SurfaceGuiSizingMode.FixedSize
	gui.CanvasSize = Vector2.new(128, 128)
	gui.Enabled = false
	gui.Parent = part

	local frame = Instance.new("Frame")
	frame.Size = UDim2.fromScale(1, 1)
	frame.BackgroundTransparency = 1
	frame.BorderSizePixel = 0
	frame.Parent = gui

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0.5, 0)
	corner.Parent = frame

	local stroke = Instance.new("UIStroke")
	stroke.Color = RING_COLOR
	stroke.Thickness = 5
	stroke.Transparency = 0.25
	stroke.Parent = frame

	return { part = part, gui = gui, stroke = stroke, active = false, age = 0, life = 1, size = 1 }
end

-- Starts a ring at a position. size is how wide it ends up, life is how many seconds it lasts.
function Ripples.spawn(position: Vector3, size: number, life: number)
	for _, ripple in pool do
		if not ripple.active then
			ripple.active = true
			ripple.age = 0
			ripple.life = life
			ripple.size = size
			ripple.part.Size = Vector3.new(MIN_SIZE, 0.05, MIN_SIZE)
			ripple.part.CFrame = CFrame.new(position)
			ripple.stroke.Transparency = 0.25
			ripple.gui.Enabled = true
			return
		end
	end
end

function Ripples.start()
	if started then
		return
	end
	started = true
	PuddleView.start()

	local folder = Instance.new("Folder")
	folder.Name = "Ripples"
	folder.Parent = workspace

	for _ = 1, POOL do
		table.insert(pool, newRipple(folder))
	end

	local rng = Random.new()
	local rates = {} -- ripples per second at each puddle that's being rained on
	local owed = {} -- fractions of a ripple carried over between frames
	local checkTimer = 0

	RunService.RenderStepped:Connect(function(dt)
		-- Work out how hard it's raining on each nearby puddle
		checkTimer += dt
		if checkTimer >= CHECK_EVERY then
			checkTimer = 0
			table.clear(rates)

			local storm = StormInfo.get()
			if storm.phase ~= "calm" and storm.intensity > 0.05 then
				local cameraPosition = workspace.CurrentCamera.CFrame.Position
				for _, puddle in PuddleView.list do
					local level = PuddleView.level(puddle)
					if level > 0.05 and (puddle.Position - cameraPosition).Magnitude < RANGE then
						local zones = StormInfo.zones(puddle.Position, storm)
						local rain = math.clamp(zones.overall * 1.5 + zones.rain, 0, 2)
						if rain > 0.02 then
							rates[puddle] = RATE * rain * (0.4 + 0.6 * level)
						end
					end
				end
			end
		end

		-- Start new rings at random spots on the puddles
		local spawned = 0
		for puddle, rate in rates do
			local count = (owed[puddle] or 0) + rate * dt
			while count >= 1 and spawned < 4 do
				count -= 1
				spawned += 1

				local a = puddle.Size.Y / 2
				local b = puddle.Size.Z / 2
				local angle = rng:NextNumber(0, math.pi * 2)
				local reach = math.sqrt(rng:NextNumber()) * 0.85
				local position = puddle.CFrame * Vector3.new(0.14, math.cos(angle) * reach * a, math.sin(angle) * reach * b)
				local size = math.min(MAX_SIZE * rng:NextNumber(0.55, 1), math.min(a, b) * 1.6)

				Ripples.spawn(position, size, rng:NextNumber(MIN_LIFE, MAX_LIFE))
			end
			owed[puddle] = math.min(count, 2)
		end

		-- Spread and fade the rings that are showing
		for _, ripple in pool do
			if ripple.active then
				ripple.age += dt
				local t = ripple.age / ripple.life
				if t >= 1 then
					ripple.active = false
					ripple.gui.Enabled = false
				else
					local grow = 1 - (1 - t) ^ 2
					local size = MIN_SIZE + (ripple.size - MIN_SIZE) * grow
					ripple.part.Size = Vector3.new(size, 0.05, size)
					ripple.stroke.Transparency = 0.25 + 0.75 * t ^ 1.5
				end
			end
		end
	end)
end

return Ripples