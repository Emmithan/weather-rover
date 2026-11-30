local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Upgrades = require(ReplicatedStorage.Shared.Upgrades)

local Progress = {}

local STORE_NAME = "RoverProgress_v1"
local AUTOSAVE_EVERY = 90 -- seconds

-- Survey payouts
local BASE_POINTS = 10
local ALTITUDE_STEP = 5 -- one bonus point per this many studs of altitude
local CONDITION_MULTIPLIER = { settled = 1, unsettled = 1.5, storm = 3 }

local SAVED_KEYS = { "credits", "hull", "suspension", "barometer" }
local LEVEL_KEYS = { "hull", "suspension", "barometer" }

local store = DataStoreService:GetDataStore(STORE_NAME)
local profiles = {}

-- Copies a profile onto the player as attributes, so the client and other scripts can read it
local function publish(player: Player, profile)
	player:SetAttribute("Credits", profile.credits)
	player:SetAttribute("HullLevel", profile.hull)
	player:SetAttribute("SuspensionLevel", profile.suspension)
	player:SetAttribute("BarometerLevel", profile.barometer)
end

local function load(player: Player)
	local profile = { credits = 0, hull = 0, suspension = 0, barometer = 0, canSave = false, dirty = false }

	local ok, saved = pcall(function()
		return store:GetAsync(tostring(player.UserId))
	end)

	if ok then
		profile.canSave = true
		if type(saved) == "table" then
			for _, key in SAVED_KEYS do
				if type(saved[key]) == "number" then
					profile[key] = math.floor(saved[key])
				end
			end
			profile.credits = math.max(profile.credits, 0)
			for _, key in LEVEL_KEYS do
				profile[key] = math.clamp(profile[key], 0, Upgrades.maxLevel(key))
			end
		end
	else
		-- Never save over real data when the load failed
		warn("[Progress] Could not load saved data, so progress won't be saved this session: " .. tostring(saved))
	end

	if player.Parent then
		profiles[player] = profile
		publish(player, profile)
	end
end

local function save(player: Player)
	local profile = profiles[player]
	if not profile or not profile.canSave or not profile.dirty then
		return
	end

	local ok, err = pcall(function()
		store:SetAsync(tostring(player.UserId), {
			credits = profile.credits,
			hull = profile.hull,
			suspension = profile.suspension,
			barometer = profile.barometer,
		})
	end)

	if ok then
		profile.dirty = false
	else
		warn("[Progress] Save failed: " .. tostring(err))
	end
end

-- Pays out for a survey reading and returns the credits earned
function Progress.award(player: Player, reading): number
	local profile = profiles[player]
	if not profile then
		return 0
	end

	local altitudeBonus = math.floor(math.max(reading.altitude, 0) / ALTITUDE_STEP)
	local multiplier = CONDITION_MULTIPLIER[reading.conditions] or 1
	local points = math.floor((BASE_POINTS + altitudeBonus) * multiplier)

	profile.credits += points
	profile.dirty = true
	publish(player, profile)
	return points
end

-- Called when a player clicks Buy. The client only names the upgrade; the server checks everything.
local function purchase(player: Player, key): (boolean, string)
	if type(key) ~= "string" or not Upgrades.list[key] then
		return false, "Unknown upgrade"
	end

	local profile = profiles[player]
	if not profile then
		return false, "Still loading your data..."
	end

	local info = Upgrades.list[key]
	local level = profile[key]
	if level >= #info.costs then
		return false, "Already at max level"
	end

	local cost = info.costs[level + 1]
	if profile.credits < cost then
		return false, "Not enough credits"
	end

	profile.credits -= cost
	profile[key] = level + 1
	profile.dirty = true
	publish(player, profile)
	return true, info.name .. " upgraded"
end

function Progress.start()
	local buy = Instance.new("RemoteFunction")
	buy.Name = "BuyUpgrade"
	buy.OnServerInvoke = purchase
	buy.Parent = ReplicatedStorage

	Players.PlayerAdded:Connect(function(player)
		task.spawn(load, player)
	end)
	for _, player in Players:GetPlayers() do
		task.spawn(load, player)
	end

	Players.PlayerRemoving:Connect(function(player)
		save(player)
		profiles[player] = nil
	end)

	game:BindToClose(function()
		for player in profiles do
			save(player)
		end
	end)

	task.spawn(function()
		while true do
			task.wait(AUTOSAVE_EVERY)
			for player in profiles do
				task.spawn(save, player)
			end
		end
	end)
end

return Progress