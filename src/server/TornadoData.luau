local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local EFScale = require(ReplicatedStorage.Shared.EFScale)
local Storm = require(script.Parent.Storm)
local Sites = require(script.Parent.Sites)
local Progress = require(script.Parent.Progress)

local TornadoData = {}

local TICK = 0.1
local MIN_WIND = 35 -- mph: below this the rover's instruments aren't recording
local CLEAR_TIME = 3 -- seconds out of the strong wind before the data is transmitted
local LOST_FRACTION = 0.4 -- share of the payout recovered if the rover is destroyed before it can transmit

-- The rover a player owns
local function ownedRover(player: Player): Model?
	for _, child in workspace:GetChildren() do
		if child.Name == "Rover" and child:IsA("Model") and child:GetAttribute("OwnerUserId") == player.UserId then
			return child
		end
	end
	return nil
end

function TornadoData.start()
	-- Tells players how their data turned out, and when a tornado has been rated
	local report = Instance.new("RemoteEvent")
	report.Name = "TornadoReport"
	report.Parent = ReplicatedStorage

	local encounters = {}

	local function clear(player: Player)
		encounters[player] = nil
		player:SetAttribute("TornadoWind", nil)
		player:SetAttribute("TornadoPeak", nil)
	end

	-- Pays out an encounter. survived = false means the rover was lost, so only the telemetry is recovered.
	local function finish(player: Player, enc, survived: boolean)
		clear(player)

		local credits, confirmed = EFScale.payout(enc.peak, enc.mph)
		if not survived then
			credits = math.floor(credits * LOST_FRACTION + 0.5)
		end
		if credits <= 0 then
			return
		end

		-- The reading goes into the journal with the weather where it was taken
		local ok, reading = pcall(Sites.measure, enc.position, player)
		if not ok then
			reading = { temperature = 0, pressure = 1000, wind = 0, altitude = enc.position.Y, conditions = "storm", clock = Lighting.ClockTime }
		end
		reading.siteId = 0
		reading.wind = enc.peak * 0.44704 -- the journal keeps m/s
		reading.conditions = "storm"
		reading.ef = enc.ef
		reading.mph = enc.peak
		Progress.record(player, reading)
		Progress.grant(player, credits)

		report:FireClient(player, {
			kind = if survived then "transmitted" else "recovered",
			ef = enc.ef,
			measured = EFScale.ratingFromMph(enc.peak),
			peak = enc.peak,
			credits = credits,
			confirmed = confirmed,
			temp = reading.temperature,
			pres = reading.pressure,
			alt = reading.altitude,
			clock = reading.clock,
		})
		print(string.format("[TornadoData] %s recorded %d mph near an EF%d tornado (+%d credits%s)", player.Name, math.floor(enc.peak), enc.ef, credits, if confirmed then ", rating confirmed" else ""))
	end

	local function step(player: Player, ts)
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local alive = humanoid ~= nil and humanoid.Health > 0
		local rover = ownedRover(player)
		local chassis = rover and rover.PrimaryPart
		local enc = encounters[player]

		-- The rover was destroyed (or the driver died) before the data could be sent
		if enc and (not chassis or not alive or enc.rover ~= rover) then
			finish(player, enc, false)
			return
		end
		if not chassis or not alive then
			return
		end

		-- How hard is the wind at the rover?
		local wind = 0
		if ts and ts.tornadoStrength > 0.05 then
			local distance = Vector2.new(chassis.Position.X - ts.rotPos.X, chassis.Position.Z - ts.rotPos.Z).Magnitude
			local gust = math.clamp(0.5 + math.noise(os.clock() * 1.3, (player.UserId % 97) * 0.1, 4.2), 0, 1)
			wind = EFScale.windAt(ts.ef or 0, ts.peakMph or 70, distance, ts.tornadoStrength, gust)
		end

		-- A different tornado? Send the first one's data, then start fresh.
		if enc and ts and ts.id ~= enc.stormId and wind >= MIN_WIND then
			finish(player, enc, true)
			enc = nil
		end

		if wind >= MIN_WIND then
			if not enc then
				enc = { peak = 0, ef = ts.ef or 0, mph = ts.peakMph or 70, stormId = ts.id, clear = 0, rover = rover, position = chassis.Position }
				encounters[player] = enc
			end
			enc.peak = math.max(enc.peak, wind)
			enc.clear = 0
			enc.position = chassis.Position
		elseif enc then
			enc.clear += TICK
			enc.position = chassis.Position
			if enc.clear >= CLEAR_TIME then
				finish(player, enc, true)
				return
			end
		end

		-- What the player's instrument panel shows
		enc = encounters[player]
		if enc then
			player:SetAttribute("TornadoWind", math.floor(wind + 0.5))
			player:SetAttribute("TornadoPeak", math.floor(enc.peak + 0.5))
		end
	end

	-- Everyone hears when a tornado has been rated
	Storm.Rated.Event:Connect(function(storm)
		report:FireAllClients({ kind = "rated", ef = storm.ef or 0, mph = math.floor((storm.peakMph or 0) + 0.5) })
	end)

	Players.PlayerRemoving:Connect(function(player)
		encounters[player] = nil
	end)

	task.spawn(function()
		while true do
			task.wait(TICK)
			local ts = Storm.tornadoStorm()
			for _, player in Players:GetPlayers() do
				local ok, err = pcall(step, player, ts)
				if not ok then
					warn("[TornadoData] " .. player.Name .. ": " .. tostring(err))
				end
			end
		end
	end)
end

return TornadoData