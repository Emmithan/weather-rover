local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Lighting = game:GetService("Lighting")
local HttpService = game:GetService("HttpService")

local World = require(script.Parent.World)
local Weather = require(ReplicatedStorage.Shared.Weather)
local StormInfo = require(ReplicatedStorage.Shared.StormInfo)
local Upgrades = require(ReplicatedStorage.Shared.Upgrades)
local Progress = require(script.Parent.Progress)
local WorldGen = require(ReplicatedStorage.Shared.WorldGen)
local Climate = require(ReplicatedStorage.Shared.Climate)
local Sounding = require(ReplicatedStorage.Shared.Sounding)
local Stations = require(script.Parent.Stations)
local Balloons = require(script.Parent.Balloons)
local Fronts = require(ReplicatedStorage.Shared.Fronts)

local Sites = {}

-- Takes a full set of instrument readings at a spot on the map
local function measure(position: Vector3, player: Player)
	local storm = StormInfo.get()
	local exposure = StormInfo.severeAt(position)
	local level = player:GetAttribute("BarometerLevel") or 0
	local wide = StormInfo.widen(storm, Upgrades.barometerRange(level))
	local nearby = StormInfo.intensityAt(position, wide)
	local brewing = ReplicatedStorage:GetAttribute("StormBrewing") or 0
	local front = Fronts.effects(position.X, position.Z)

	local conditions = "settled"
	if exposure > 0.25 then
		conditions = "storm"
	elseif nearby > 0.1 or brewing > 0.3 then
		conditions = "unsettled"
	end

	-- Dust storms and snow squalls count as unsettled weather too (so readings in them pay the bonus)
	if conditions == "settled" and math.max(Climate.dustAt(position), Climate.squallAt(position)) > 0.3 then
		conditions = "unsettled"
		if conditions == "settled" and Fronts.proximity(position.X, position.Z) > 0.5 then
			conditions = "unsettled"
		end
	end

	return {
		temperature = Climate.temperatureAt(position.X, position.Z, position.Y, Lighting.ClockTime),
		pressure = Weather.pressure(brewing, nearby) + Fronts.pressureOffset(position.X, position.Z),
		wind = Weather.windSpeed(position.Y, exposure) * front.boost,
		altitude = position.Y,
		conditions = conditions,
		clock = Lighting.ClockTime,
	}
end

local SITE_COUNT = 20 --original = 12
local COLLECT_RADIUS = 14 -- how close the rover must be, in studs
local COLLECT_HEIGHT = 40 -- how far above or below a beacon's base still counts
local MIN_SPACING = 500 -- minimum distance between sites --original = 70
local MAP_LIMIT = 1750 -- keep sites away from the map edge --original = 210 for a 512 map size
local SEED = 42 -- change for a different site layout --original seed = 42

local sites = {}

-- Builds the beacons and their weather stations. Call this once after the world exists.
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
			beacon.CastShadow = false
			beacon.Material = Enum.Material.Neon
			beacon.Color = Color3.fromRGB(0, 195, 255)
			beacon.Parent = folder

			local glow = Instance.new("PointLight")
			glow.Range = 30
			glow.Color = beacon.Color
			glow.Parent = beacon

			table.insert(sites, { id = id, position = Vector3.new(x, ground, z) })

			-- Every site gets a weather station beside it
			Stations.build(id, Vector3.new(x, ground, z))
		end
	end

	folder:SetAttribute("Total", #sites)
	-- The positions go out as one value, so a player's minimap and compass never depend on 40 beacons all arriving
	local data = table.create(#sites)
	for _, site in sites do
		table.insert(data, { site.id, math.floor(site.position.X + 0.5), math.floor(site.position.Z + 0.5) })
	end
	ReplicatedStorage:SetAttribute("SiteData", HttpService:JSONEncode(data))
	folder.Parent = workspace
	print(string.format("[Sites] %d survey sites placed", #sites))
end

-- Other scripts (tornado data) take readings the same way
Sites.measure = measure

-- Watches for rovers near sites and launches balloons from their stations.
function Sites.start(readingEvent: RemoteEvent)
	local collected = {}

	Players.PlayerRemoving:Connect(function(player)
		collected[player] = nil
	end)

	-- A balloon has finished its flight (or the site had no station): log the reading and pay out
	local function complete(player: Player, site, reading, result)
		local data = collected[player]
		if not data or not player.Parent then
			return
		end

		local ok, err = pcall(function()
			data.count += 1
			reading.siteId = site.id
			reading.collected = data.count
			reading.total = #sites

			local bonus = 1
			if result then
				reading.balloon = result.summary
				reading.profile = result.profile
				bonus = Sounding.bonus(result.summary)
				reading.balloonBonus = bonus
				-- Every sounding that comes home supplies sonde parts for crafting field balloon kits
				reading.parts = if result.summary.complete then 2 else 1
				Progress.addParts(player, reading.parts)
			end

			reading.points = Progress.award(player, reading, bonus)
			Progress.record(player, reading)
			readingEvent:FireClient(player, reading)
		end)

		if ok then
			print(string.format("[Sites] %s surveyed site %d (%d of %d)", player.Name, site.id, data.count, #sites))
		else
			-- Give the site back, so one bad reading can't lock it away
			data.count = math.max(data.count - 1, 0)
			data.ids[site.id] = nil
			data.retryAt = os.clock() + 3
			warn(string.format("[Sites] reading failed for %s at site %d: %s", player.Name, site.id, tostring(err)))
		end
	end

	-- Checks one player. Anything that goes wrong here stays here, so it can never stop the check for everyone else.
	local function check(player: Player)
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local seat = humanoid and humanoid.SeatPart
		if not (seat and seat:IsA("VehicleSeat")) then
			return
		end

		local data = collected[player]
		if not data then
			data = { count = 0, ids = {}, retryAt = 0 }
			collected[player] = data
		end
		if os.clock() < data.retryAt then
			return
		end

		-- Measure from the rover's body, and ignore small height differences (beacons stand on slopes)
		local rover = seat.Parent
		local body = if rover and rover:IsA("Model") and rover.PrimaryPart then rover.PrimaryPart else seat
		local position = body.Position

		for _, site in sites do
			if not data.ids[site.id] then
				local flat = Vector2.new(position.X - site.position.X, position.Z - site.position.Z).Magnitude
				local height = math.abs(position.Y - site.position.Y)

				if flat <= COLLECT_RADIUS and height <= COLLECT_HEIGHT then
					data.ids[site.id] = true

					-- The reading at the ground when you arrive
					local ok, reading = pcall(measure, site.position, player)
					if not ok then
						data.ids[site.id] = nil
						data.retryAt = os.clock() + 3
						warn(string.format("[Sites] reading failed for %s at site %d: %s", player.Name, site.id, tostring(reading)))
						return
					end

					-- Launch the balloon; the data is delivered when it bursts. With no station to launch from, pay straight away.
					local launched = Balloons.launch(player, site, function(result)
						complete(player, site, reading, result)
					end)
					if launched then
						print(string.format("[Sites] %s launched a balloon from site %d", player.Name, site.id))
					else
						complete(player, site, reading, nil)
					end
				end
			end
		end
	end

	task.spawn(function()
		while true do
			task.wait(0.25)
			for _, player in Players:GetPlayers() do
				local ok, err = pcall(check, player)
				if not ok then
					warn("[Sites] " .. player.Name .. ": " .. tostring(err))
				end
			end
		end
	end)
end

return Sites