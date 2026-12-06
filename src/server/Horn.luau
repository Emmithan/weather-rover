local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Horn = {}

-- Paste a horn asset id between the quotes ("rbxassetid://117432567790726"). Blank = silent.
local HORN_SOUND_ID = "rbxassetid://117432567790726"

local VOLUME = 1.2
local HEARING = 450 -- studs: how far away the horn can be heard
local COOLDOWN = 0.35 -- seconds between honks for one player
local MAX_SECONDS = 2.5 -- a long clip is cut off after this long

local lastHonk = {}

function Horn.start()
	if HORN_SOUND_ID == "" then
		warn("[Horn] No horn sound set. Paste an asset id into HORN_SOUND_ID in Horn.luau")
	end

	local honk = Instance.new("RemoteEvent")
	honk.Name = "HonkHorn"
	honk.Parent = ReplicatedStorage

	Players.PlayerRemoving:Connect(function(player)
		lastHonk[player] = nil
	end)

	honk.OnServerEvent:Connect(function(player: Player)
		if HORN_SOUND_ID == "" then
			return
		end

		-- Only players sitting in a rover's driver seat can honk
		local humanoid = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
		local seat = humanoid and humanoid.SeatPart
		if not (seat and seat:IsA("VehicleSeat")) then
			return
		end
		local rover = seat.Parent
		local chassis = rover and rover:IsA("Model") and rover.PrimaryPart
		if not chassis then
			return
		end

		local now = os.clock()
		if now - (lastHonk[player] or -10) < COOLDOWN then
			return
		end
		lastHonk[player] = now

		-- Each rover has one horn sound, restarted every time it's pressed
		local sound = chassis:FindFirstChild("Horn")
		if not sound then
			sound = Instance.new("Sound")
			sound.Name = "Horn"
			sound.SoundId = HORN_SOUND_ID
			sound.Volume = VOLUME
			sound.RollOffMode = Enum.RollOffMode.InverseTapered
			sound.RollOffMinDistance = 25
			sound.RollOffMaxDistance = HEARING
			sound.Parent = chassis
		end
		sound.TimePosition = 0
		sound:Play()

		local token = (rover:GetAttribute("HonkId") or 0) + 1
		rover:SetAttribute("HonkId", token)
		task.delay(MAX_SECONDS, function()
			if rover:GetAttribute("HonkId") == token then
				sound:Stop()
			end
		end)
	end)
end

return Horn