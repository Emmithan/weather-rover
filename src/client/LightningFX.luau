local Debris = game:GetService("Debris")
local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")

local LightningFX = {}

-- Paste a thunder sound ID here (see the notes below the code). Leave it empty for silent lightning.
local THUNDER_SOUND_ID = "rbxassetid://1079408535"

local BOLT_TOP = 155 -- bolts start at the cloud base
local SOUND_SPEED = 300 -- studs per second, so thunder trails the flash
local SEGMENTS = 14
local JAGGED = 14 -- how far the bolt wanders sideways
local BOLT_COLOR = Color3.fromRGB(210, 225, 255)

local rng = Random.new()
local flash: ColorCorrectionEffect

-- Using a table of sound effects to choose thunder sound
local THUNDER_SOUND_EFFECTS = {
	"rbxassetid://6422152479",
    "rbxassetid://6347127781",
    "rbxassetid://6347124455",
    "rbxassetid://6347123351",
    "rbxassetid://6347116473"
}

-- Using a table of sound effects to choose lightning strike sound
local LIGHTNING_SOUND_EFFECTS = {
	"rbxassetid://137673547776909",
    "rbxassetid://93403424380357",
    "rbxassetid://111768657135706",
    "rbxassetid://18650085033",
    "rbxassetid://75529454962130",
	"rbxassetid://97372816926607"
}

local function addSegment(parent: Instance, a: Vector3, b: Vector3, thickness: number)
	local length = (b - a).Magnitude
	if length < 0.1 then
		return
	end

	local part = Instance.new("Part")
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Material = Enum.Material.Neon
	part.Color = BOLT_COLOR
	part.Size = Vector3.new(thickness, thickness, length)
	part.CFrame = CFrame.lookAt((a + b) / 2, b)
	part.Parent = parent
end

-- A jagged line of segments from a to b; returns the points so branches can start from them
local function addBolt(parent: Instance, a: Vector3, b: Vector3, segments: number, thickness: number, jag: number)
	local points = { a }
	for i = 1, segments - 1 do
		local point = a:Lerp(b, i / segments)
		point += Vector3.new(rng:NextNumber(-jag, jag), 0, rng:NextNumber(-jag, jag))
		table.insert(points, point)
	end
	table.insert(points, b)

	for i = 1, #points - 1 do
		addSegment(parent, points[i], points[i + 1], thickness)
	end
	return points
end

local function makeLight(parent: Instance, position: Vector3, range: number, brightness: number): PointLight
	local anchor = Instance.new("Part")
	anchor.Anchored = true
	anchor.CanCollide = false
	anchor.CanQuery = false
	anchor.CanTouch = false
	anchor.Transparency = 1
	anchor.Size = Vector3.one
	anchor.Position = position
	anchor.Parent = parent

	local light = Instance.new("PointLight")
	light.Color = BOLT_COLOR
	light.Range = range
	light.Brightness = brightness
	light.Shadows = false
	light.Parent = anchor
	return light
end

-- Draws one strike at a ground position
function LightningFX.strike(ground: Vector3)
	local camera = workspace.CurrentCamera
	local distance = (camera.CFrame.Position - ground).Magnitude

	local top = Vector3.new(ground.X + rng:NextNumber(-30, 30), BOLT_TOP, ground.Z + rng:NextNumber(-30, 30))

	-- The bolt and its branches
	local bolt = Instance.new("Model")
	bolt.Name = "LightningBolt"
	bolt.Parent = workspace

	local points = addBolt(bolt, top, ground, SEGMENTS, 1.4, JAGGED)
	for _ = 1, 2 do
		local from = points[rng:NextInteger(3, #points - 3)]
		local to = from + Vector3.new(rng:NextNumber(-45, 45), -rng:NextNumber(30, 70), rng:NextNumber(-45, 45))
		addBolt(bolt, from, to, 5, 0.7, 7)
	end

	-- Lights up the cloud and the ground
	local cloudLight = makeLight(bolt, top, 140, 8)
	local groundLight = makeLight(bolt, ground + Vector3.new(0, 6, 0), 90, 6)

	-- Fade everything out quickly
	local fade = TweenInfo.new(0.35)
	for _, part in bolt:GetChildren() do
		if part:IsA("BasePart") and part.Material == Enum.Material.Neon then
			TweenService:Create(part, fade, { Transparency = 1 }):Play()
		end
	end
	TweenService:Create(cloudLight, fade, { Brightness = 0 }):Play()
	TweenService:Create(groundLight, fade, { Brightness = 0 }):Play()
	Debris:AddItem(bolt, 0.6)

	-- Screen flash, stronger when the bolt is close, with a quick double flicker
	local strength = math.clamp(0.6 * (1 - distance / 700), 0.05, 0.6)
	task.spawn(function()
		flash.Brightness = strength
		task.wait(0.06)
		flash.Brightness = strength * 0.2
		task.wait(0.05)
		flash.Brightness = strength * 0.8
		TweenService:Create(flash, TweenInfo.new(0.4), { Brightness = 0 }):Play()
	end)

	-- Select a random lightning strike sound effect and play it
	local RANDOM_LIGHTNING_STRIKE_SOUND = LIGHTNING_SOUND_EFFECTS[math.random(1, #LIGHTNING_SOUND_EFFECTS)]
	if RANDOM_LIGHTNING_STRIKE_SOUND then
			task.delay(distance / SOUND_SPEED, function()
			local sound = Instance.new("Sound")
			sound.SoundId = RANDOM_LIGHTNING_STRIKE_SOUND
			sound.Volume = math.clamp(3 - distance / 200, 0.3, 3)
			sound.PlaybackSpeed = rng:NextNumber(0.85, 1.1)
			sound.Parent = SoundService
			sound:Play()
			Debris:AddItem(sound, 15)
			print(RANDOM_LIGHTNING_STRIKE_SOUND)
		end)
	end

	-- Select a random thunder sound effect and play it
	local RANDOM_THUNDER_SOUND = THUNDER_SOUND_EFFECTS[math.random(1, #THUNDER_SOUND_EFFECTS)]
	if RANDOM_THUNDER_SOUND then
			task.delay(distance / SOUND_SPEED, function()
			local sound = Instance.new("Sound")
			sound.SoundId = RANDOM_THUNDER_SOUND
			sound.Volume = math.clamp(5 - distance / 200, 0.3, 3)
			sound.PlaybackSpeed = rng:NextNumber(0.85, 1.1)
			sound.Parent = SoundService
			sound:Play()
			Debris:AddItem(sound, 15)
		end)
	end
end

function LightningFX.start()
	flash = Instance.new("ColorCorrectionEffect")
	flash.Name = "LightningFlash"
	flash.Brightness = 0
	flash.Parent = Lighting

	-- The server creates this event once the storm system starts
	task.spawn(function()
		local strikeEvent = ReplicatedStorage:WaitForChild("LightningStrike")
		strikeEvent.OnClientEvent:Connect(LightningFX.strike)
	end)
end

return LightningFX