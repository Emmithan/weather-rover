local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Crafting = require(ReplicatedStorage.Shared.Crafting)
local Sounding = require(ReplicatedStorage.Shared.Sounding)
local Balloons = require(script.Parent.Balloons)
local Progress = require(script.Parent.Progress)
local Sites = require(script.Parent.Sites)
local World = require(script.Parent.World)

local FieldLaunch = {}

local COOLDOWN = 4 -- seconds between launches for one player

-- Where a field balloon goes up: from the rover's roof, or just above a player on foot
local function launchPoint(player: Player): (Vector3?, string?)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not (humanoid and root) or humanoid.Health <= 0 then
		return nil, "You can't launch right now"
	end

	local seat = humanoid.SeatPart
	local rover = seat and seat:IsA("VehicleSeat") and seat.Parent
	local body = rover and rover:IsA("Model") and rover.PrimaryPart
	if body then
		return body.Position + Vector3.new(0, 8, 0), nil
	end
	return root.Position + Vector3.new(0, 3, 0), nil
end

function FieldLaunch.start(readingEvent: RemoteEvent)
	local remote = Instance.new("RemoteFunction")
	remote.Name = "LaunchBalloon"
	remote.Parent = ReplicatedStorage

	local last = {}
	Players.PlayerRemoving:Connect(function(player)
		last[player] = nil
	end)

	-- The balloon has burst: log the reading and pay out
	local function deliver(player: Player, reading, result)
		if not player.Parent then
			return
		end

		local summary = result.summary
		reading.siteId = 0
		reading.field = true
		reading.balloon = summary
		reading.profile = result.profile

		-- A balloon that samples a storm earns storm money, wherever it was launched from
		if summary.storm then
			reading.conditions = "storm"
		end

		local bonus = Sounding.bonus(summary)
		reading.balloonBonus = bonus
		reading.points = Progress.award(player, reading, bonus)
		Progress.record(player, reading)
		readingEvent:FireClient(player, reading)
	end

	remote.OnServerInvoke = function(player: Player, kind)
		if kind ~= "kit" and kind ~= "armored" then
			return false, "Unknown kit"
		end
		local recipe = Crafting.RECIPES[kind]

		if Progress.kitCount(player, kind) <= 0 then
			return false, "No " .. recipe.name .. "s left. Press C to craft one."
		end
		if os.clock() - (last[player] or -10) < COOLDOWN then
			return false, "Hold on, the last launch is still clearing"
		end

		local position, why = launchPoint(player)
		if not position then
			return false, why or "You can't launch right now"
		end

		-- The reading at the launch point, taken before the balloon goes up
		local ok, reading = pcall(Sites.measure, position, player)
		if not ok then
			warn("[FieldLaunch] " .. tostring(reading))
			return false, "The instruments aren't responding"
		end

		local ground = World.heightAt(position.X, position.Z)
		local launched, message = Balloons.launchField(player, kind == "armored", position, ground, function(result)
			local delivered, err = pcall(deliver, player, reading, result)
			if not delivered then
				warn("[FieldLaunch] " .. tostring(err))
			end
		end)
		if not launched then
			return false, message or "Couldn't launch"
		end

		Progress.takeKit(player, kind)
		last[player] = os.clock()
		return true, recipe.short .. " balloon launched"
	end
end

return FieldLaunch