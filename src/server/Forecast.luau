local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Sounding = require(ReplicatedStorage.Shared.Sounding)
local Progress = require(script.Parent.Progress)
local World = require(script.Parent.World)

local Forecast = {}

local COST = 12 -- credits per run
local COOLDOWN = 10 -- seconds between runs
local SECONDS_PER_HOUR = 20 -- one hour on the game clock
local LEADS = { [0] = 4, [1] = 7, [3] = 11, [6] = 14 } -- hours ahead -> seconds the model takes to run
local LIMIT = 2000

local rng = Random.new()

-- A forecast is wrong in smooth, believable ways, more so the further ahead it looks
local function degrade(prof, hours: number, seed: number)
	if hours <= 0 then
		return
	end
	local tAmp = 0.4 + 0.4 * hours -- degrees C
	local dirAmp = 4 + 3 * hours -- degrees
	local spdAmp = 0.04 + 0.03 * hours -- fraction
	local rhAmp = 2 + 2 * hours -- percent

	for i = 1, #prof.h do
		local z = prof.h[i] / 220
		prof.t[i] = math.floor((prof.t[i] + 2 * tAmp * math.noise(z, seed, 0.31)) * 10 + 0.5) / 10
		prof.rh[i] = math.floor(math.clamp(prof.rh[i] + 2 * rhAmp * math.noise(z, seed + 3.1, 1.7), 5, 100) + 0.5)
		prof.d[i] = math.floor((prof.d[i] + 2 * dirAmp * math.noise(z * 0.7, seed + 7.7, 2.9)) % 360 + 0.5) % 360
		prof.w[i] = math.floor(math.max(prof.w[i] * (1 + 2 * spdAmp * math.noise(z, seed + 5.3, 4.1)), 0) * 10 + 0.5) / 10
	end
end

local function compute(x: number, z: number, hours: number)
	local ground = World.heightAt(x, z)
	local clock = (Lighting.ClockTime + hours) % 24
	local prof = Sounding.forecastAt(Vector3.new(x, ground, z), ground, clock, hours * SECONDS_PER_HOUR, hours == 0)
	degrade(prof, hours, rng:NextNumber(1, 90))
	return { prof = prof, x = x, z = z, hours = hours, clock = clock }
end

function Forecast.start()
	local remote = Instance.new("RemoteFunction")
	remote.Name = "RequestForecast"
	remote.Parent = ReplicatedStorage

	local last = {}
	Players.PlayerRemoving:Connect(function(player)
		last[player] = nil
	end)

	remote.OnServerInvoke = function(player: Player, x, z, hours)
		if type(x) ~= "number" or type(z) ~= "number" or type(hours) ~= "number" or x ~= x or z ~= z then
			return false, "Bad request"
		end
		local delay = LEADS[hours]
		if not delay then
			return false, "Unknown lead time"
		end
		x, z = math.clamp(x, -LIMIT, LIMIT), math.clamp(z, -LIMIT, LIMIT)

		if os.clock() - (last[player] or -100) < COOLDOWN then
			return false, "The model is still cooling down"
		end
		if not Progress.spend(player, COST) then
			return false, "Not enough credits"
		end
		last[player] = os.clock()

		local ok, result = pcall(compute, x, z, hours)
		if not ok then
			warn("[Forecast] " .. tostring(result))
			Progress.grant(player, COST)
			return false, "The model failed (credits refunded)"
		end

		task.wait(delay) -- the model takes a while to run
		return true, result
	end
end

return Forecast