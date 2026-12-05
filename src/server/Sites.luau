local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Lighting = game:GetService("Lighting")

local World = require(script.Parent.World)
local Weather = require(ReplicatedStorage.Shared.Weather)
local StormInfo = require(ReplicatedStorage.Shared.StormInfo)
local Upgrades = require(ReplicatedStorage.Shared.Upgrades)
local Progress = require(script.Parent.Progress)
local WorldGen = require(ReplicatedStorage.Shared.WorldGen)

local Sites = {}

-- Takes a full set of instrument readings at a spot on the map
local function measure(position: Vector3, player: Player)
	local storm = StormInfo.get()
	local exposure = StormInfo.intensityAt(position, storm)
	local level = player:GetAttribute("BarometerLevel") or 0
	local wide = { center = storm.center, intensity = storm.intensity, radius = storm.radius * Upgrades.barometerRange(level) }
	local nearby = StormInfo.intensityAt(position, wide)
	local brewing = ReplicatedStorage:GetAttribute("StormBrewing") or 0

	local conditions = "settled"
	if exposure > 0.25 then
		conditions = "storm"
	elseif nearby > 0.1 or brewing > 0.3 then
		conditions = "unsettled"
	end

	return {
		temperature = Weather.temperatureAt(position.Y, Lighting.ClockTime),
		pressure = Weather.pressure(brewing, nearby),
		wind = Weather.windSpeed(position.Y, exposure),
		altitude = position.Y,
		conditions = conditions,
		clock = Lighting.ClockTime,
	}
end

local SITE_COUNT = 40 --original = 12
local COLLECT_RADIUS = 14 -- how close the rover must be, in studs
local MIN_SPACING = 260 -- minimum distance between sites --original = 70
local MAP_LIMIT = 1750 -- keep sites away from the map edge --original = 210 for a 512 map size
local SEED = 42 -- change for a different site layout --original seed = 42

local sites = {}

-- Builds the beacons. Call this once after the world exists.
function Sites.create()
	local rng = Random.new(SEED)
	local folder = Instance.new("Folder")
	folder.Name = "Sites"

	local attempts = 0
	while #sites < SITE_COUNT and attempts < 5000 do
		attempts += 1
		local x = rng:NextNumber(-MAP_LIMIT, MAP_LIMIT)
		local z = rng:NextNumber(-MAP_LIMIT, MAP_LIMIT)

		-- Stay away from the rover's starting point at (0, -10)
		local ok = Vector2.new(x, z + 10).Magnitude > 50 and WorldGen.slopeAt(x, z) < 0.45

		-- Stay away from other sites
		for _, site in sites do
			if (Vector2.new(x, z) - Vector2.new(site.position.X, site.position.Z)).Magnitude < MIN_SPACING then
				ok = false
				break
			end
		end

		if ok then
			local ground = World.heightAt(x, z)
			local id = #sites + 1

			local beacon = Instance.new("Part")
			beacon.Name = "Site_" .. id
			beacon.Size = Vector3.new(1, 360, 1) --original size = (3,60,3)
			beacon.Position = Vector3.new(x, ground + 150, z) --original ground +%& = +25
			beacon.Anchored = true
			beacon.CanCollide = false
			beacon.Material = Enum.Material.Neon
			beacon.Color = Color3.fromRGB(0, 220, 255)
			beacon.Parent = folder

			local glow = Instance.new("PointLight")
			glow.Range = 30
			glow.Color = beacon.Color
			glow.Parent = beacon

			table.insert(sites, { id = id, position = Vector3.new(x, ground, z) })
		end
	end

	folder:SetAttribute("Total", #sites)
	folder.Parent = workspace
end

-- Watches for rovers near sites and logs readings.
function Sites.start(readingEvent: RemoteEvent)
	local collected = {}

	Players.PlayerRemoving:Connect(function(player)
		collected[player] = nil
	end)

	task.spawn(function()
		while true do
			task.wait(0.25)

			for _, player in Players:GetPlayers() do
				local character = player.Character
				local humanoid = character and character:FindFirstChildOfClass("Humanoid")
				local seat = humanoid and humanoid.SeatPart

				if seat and seat:IsA("VehicleSeat") then
					local data = collected[player]
					if not data then
						data = { count = 0, ids = {} }
						collected[player] = data
					end

					for _, site in sites do
						if not data.ids[site.id] and (seat.Position - site.position).Magnitude <= COLLECT_RADIUS then
							data.ids[site.id] = true
							data.count += 1

							local reading = measure(site.position, player)
							reading.siteId = site.id
							reading.collected = data.count
							reading.total = #sites
							reading.points = Progress.award(player, reading)
							Progress.record(player, reading)
							readingEvent:FireClient(player, reading)
						end
					end
				end
			end
		end
	end)
end

return Sites