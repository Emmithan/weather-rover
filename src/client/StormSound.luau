local ContentProvider = game:GetService("ContentProvider")
local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")

local StormInfo = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("StormInfo"))

local StormSound = {}

local MASTER_VOLUME = 1 -- turns the whole storm mix up or down

-- Paste Toolbox asset ids between the quotes ("rbxassetid://6345452980"). Blank = that layer stays off.
-- volume is the loudest that layer ever gets (0 to 1).
local LAYERS = {
	wind = { id = "rbxassetid://93035214379043", volume = 0.6 },
	rainLight = { id = "rbxassetid://1516791621", volume = 0.5 },
	rainHeavy = { id = "rbxassetid://5911952995", volume = 0.8 },
	hail = { id = "rbxassetid://362397322", volume = 0.7 },
	rumble = { id = "rbxassetid://6345452980", volume = 0.6 },
	tornado = { id = "rbxassetid://9139693106", volume = 1.0 },
	siren = { id = "rbxassetid://6343787402", volume = 0.5 },
}

-- One-shot sounds for when the rover is hit. Add as many as you like.
local IMPACT_SOUNDS = {
	"",
}

local TORNADO_HEARING = 300 -- studs: how far away you can hear the tornado roar
local SIREN_HEARING = 600 -- studs: the siren carries much further
local IMPACT_THRESHOLD = 4 -- hull lost in one moment before an impact sound plays

function StormSound.start()
	local player = Players.LocalPlayer
	local camera = workspace.CurrentCamera
	local rng = Random.new()

	-- Everything goes through one group so the whole mix has a master volume
	local group = Instance.new("SoundGroup")
	group.Name = "StormAudio"
	group.Volume = MASTER_VOLUME
	group.Parent = SoundService

	local toLoad = {}

	local layers = {}
	for name, config in LAYERS do
		if config.id ~= "" then
			local sound = Instance.new("Sound")
			sound.Name = name
			sound.SoundId = config.id
			sound.Looped = true
			sound.Volume = 0
			sound.SoundGroup = group
			sound.Parent = SoundService
			layers[name] = { sound = sound, max = config.volume, level = 0 }
			table.insert(toLoad, sound)
		end
	end

	local impacts = {}
	for _, id in IMPACT_SOUNDS do
		if id ~= "" then
			local template = Instance.new("Sound")
			template.Name = "ImpactTemplate"
			template.SoundId = id
			template.Volume = 0
			template.SoundGroup = group
			template.Parent = SoundService
			table.insert(impacts, template)
			table.insert(toLoad, template)
		end
	end

	-- Load everything up front so the first storm doesn't start with silence
	task.spawn(function()
		pcall(function()
			ContentProvider:PreloadAsync(toLoad)
		end)
	end)

	-- Eases a layer toward a target level (0 to 1) and starts or stops it as needed
	local function drive(name: string, target: number, dt: number, rate: number, speed: number?)
		local layer = layers[name]
		if not layer then
			return
		end

		layer.level += (target - layer.level) * math.min(dt * rate, 1)
		layer.sound.Volume = layer.level * layer.max
		if speed then
			layer.sound.PlaybackSpeed = speed
		end

		if layer.level > 0.01 then
			if not layer.sound.Playing then
				layer.sound:Play()
			end
		elseif layer.sound.Playing then
			layer.sound:Stop()
		end
	end

	local function playImpact(strength: number)
		if #impacts == 0 then
			return
		end
		local sound = impacts[rng:NextInteger(1, #impacts)]:Clone()
		sound.Volume = 0.5 + 0.8 * strength
		sound.PlaybackSpeed = rng:NextNumber(0.85, 1.1)
		sound.Parent = SoundService
		sound:Play()
		Debris:AddItem(sound, 6)
	end

	-- The rover the player is currently driving, if any
	local function drivenRover(): Model?
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local seat = humanoid and humanoid.SeatPart
		if seat and seat:IsA("VehicleSeat") then
			return seat.Parent :: Model
		end
		return nil
	end

	local lastHull: number? = nil
	local lastImpact = 0

	RunService.RenderStepped:Connect(function(dt)
		local storm = StormInfo.get()
		local position = camera.CFrame.Position

		local exposure = StormInfo.intensityAt(position, storm)
		local wide = { center = storm.center, intensity = storm.intensity, radius = storm.radius * 3 }
		local approaching = StormInfo.intensityAt(position, wide)
		local zones = StormInfo.zones(position, storm)

		-- Wind: a faint breeze always, building toward the storm and surging at the gust front and updraft
		local wind = math.clamp(0.15 + 0.35 * approaching + 0.5 * exposure + 0.7 * zones.gust + 0.5 * zones.updraft, 0, 1)
		drive("wind", wind, dt, 1.5, 0.85 + 0.4 * wind)

		-- Rain: a steady patter in the storm that gives way to a roar in the heavy core
		local heavy = math.clamp(zones.rain * 1.5, 0, 1)
		local light = math.clamp(exposure * 1.6, 0, 1) * (1 - 0.6 * heavy)
		drive("rainLight", light, dt, 1.5)
		drive("rainHeavy", heavy, dt, 2)

		drive("hail", math.clamp(zones.hail * 1.5, 0, 1), dt, 3)

		-- A low rumble that builds as the storm approaches, well before the rain starts
		drive("rumble", math.clamp(approaching * 1.2, 0, 1), dt, 1)

		-- Tornado: a roar that grows and drops in pitch as you get close, and a siren that carries further
		local tornado = StormInfo.tornado()
		local roar, siren = 0, 0
		local roarSpeed = 1
		if tornado.strength > 0.05 then
			local distance = Vector2.new(position.X - tornado.position.X, position.Z - tornado.position.Z).Magnitude
			local near = math.clamp(1 - distance / TORNADO_HEARING, 0, 1) ^ 1.3
			roar = near * tornado.strength
			roarSpeed = 0.9 - 0.2 * near

			if tornado.phase ~= "roping" then
				local carry = math.clamp(1 - distance / SIREN_HEARING, 0, 1)
				siren = 0.25 + 0.75 * carry
			end
		end
		drive("tornado", roar, dt, 1.5, roarSpeed)
		drive("siren", siren, dt, 1)

		-- A thump whenever the rover takes a hard hit (debris, lightning, the explosion)
		local rover = drivenRover()
		local hull = rover and rover:GetAttribute("Hull")
		if hull then
			if lastHull and hull < lastHull - IMPACT_THRESHOLD and os.clock() - lastImpact > 0.3 then
				lastImpact = os.clock()
				playImpact(math.clamp((lastHull - hull) / 30, 0.3, 1))
			end
			lastHull = hull
		else
			lastHull = nil
		end
	end)
end

return StormSound