local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Upgrades = require(ReplicatedStorage.Shared.Upgrades)

local Progress = {}

local STORE_NAME = "RoverProgress_v1"
local AUTOSAVE_EVERY = 90 -- seconds
local MAX_JOURNAL = 150 -- readings kept per player (oldest are dropped first)
local MAX_SURVEYS = 60 -- completed surveys kept per player (oldest are dropped first)

-- Survey payouts
local BASE_POINTS = 10
local ALTITUDE_STEP = 5 -- one bonus point per this many studs of altitude
local CONDITION_MULTIPLIER = { settled = 1, unsettled = 1.5, storm = 3 }

local SAVED_KEYS = { "credits", "hull", "suspension", "barometer", "speed", "radar" }
local LEVEL_KEYS = { "hull", "suspension", "barometer", "speed", "radar" }

local store = DataStoreService:GetDataStore(STORE_NAME)
local profiles = {}

local function round1(value: number): number
	return math.floor(value * 10 + 0.5) / 10
end

-- Checks one saved journal entry and returns a clean copy, or nil if it's damaged
local function cleanEntry(entry)
	if type(entry) ~= "table" then
		return nil
	end
	if
		type(entry.temp) ~= "number"
		or type(entry.pres) ~= "number"
		or type(entry.wind) ~= "number"
		or type(entry.alt) ~= "number"
	then
		return nil
	end

	local cond = entry.cond
	if cond ~= "settled" and cond ~= "unsettled" and cond ~= "storm" then
		cond = "settled"
	end

	return {
		t = if type(entry.t) == "number" then entry.t else 0,
		site = if type(entry.site) == "number" then entry.site else 0,
		temp = entry.temp,
		pres = entry.pres,
		wind = entry.wind,
		alt = entry.alt,
		cond = cond,
		clock = if type(entry.clock) == "number" then entry.clock else 0,
		ef = if type(entry.ef) == "number" then entry.ef else nil,
		mph = if type(entry.mph) == "number" then entry.mph else nil,
		bal = if type(entry.bal) == "table" and type(entry.bal.top) == "number" then entry.bal else nil,
	}
end

-- Checks one saved survey entry and returns a clean copy, or nil if it's damaged
local function cleanSurvey(entry)
	if type(entry) ~= "table" or type(entry.ef) ~= "number" or type(entry.len) ~= "number" then
		return nil
	end

	return {
		t = if type(entry.t) == "number" then entry.t else 0,
		ef = math.clamp(math.floor(entry.ef), 0, 5),
		len = math.max(math.floor(entry.len), 0),
		w = if type(entry.w) == "number" then math.max(math.floor(entry.w), 0) else 0,
		mph = if type(entry.mph) == "number" then entry.mph else nil,
		pay = if type(entry.pay) == "number" then math.floor(entry.pay) else 0,
	}
end

-- Copies a profile onto the player as attributes, so the client and other scripts can read it
local function publish(player: Player, profile)
	player:SetAttribute("Credits", profile.credits)
	player:SetAttribute("HullLevel", profile.hull)
	player:SetAttribute("SuspensionLevel", profile.suspension)
	player:SetAttribute("BarometerLevel", profile.barometer)
	player:SetAttribute("SpeedLevel", profile.speed)
	player:SetAttribute("RadarLevel", profile.radar)
end

local function load(player: Player)
	local profile = {
		credits = 0,
		hull = 0,
		suspension = 0,
		barometer = 0,
		speed = 0,
		radar = 0,
		journal = {},
		surveys = {},
		canSave = false,
		dirty = false,
	}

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

			if type(saved.journal) == "table" then
				for _, entry in saved.journal do
					local clean = cleanEntry(entry)
					if clean then
						table.insert(profile.journal, clean)
					end
				end
				while #profile.journal > MAX_JOURNAL do
					table.remove(profile.journal, 1)
				end
			end
			
			if type(saved.surveys) == "table" then
				for _, entry in saved.surveys do
					local clean = cleanSurvey(entry)
					if clean then
						table.insert(profile.surveys, clean)
					end
				end
				while #profile.surveys > MAX_SURVEYS do
					table.remove(profile.surveys, 1)
				end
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
			speed = profile.speed,
			radar = profile.radar,
			journal = profile.journal,
			surveys = profile.surveys,
		})
	end)

	if ok then
		profile.dirty = false
	else
		warn("[Progress] Save failed: " .. tostring(err))
	end
end

-- Pays out for a survey reading and returns the credits earned
function Progress.award(player: Player, reading, bonus: number?): number
	local profile = profiles[player]
	if not profile then
		return 0
	end

	local altitudeBonus = math.floor(math.max(reading.altitude, 0) / ALTITUDE_STEP)
	local multiplier = CONDITION_MULTIPLIER[reading.conditions] or 1
	local points = math.floor((BASE_POINTS + altitudeBonus) * multiplier * (bonus or 1))

	profile.credits += points
	profile.dirty = true
	publish(player, profile)
	return points
end

-- Saves a completed damage survey, and returns the entry that was stored
function Progress.recordSurvey(player: Player, ef: number, length: number, width: number, mph: number?, credits: number)
	local profile = profiles[player]
	if not profile then
		return nil
	end

	local entry = {
		t = os.time(),
		ef = math.clamp(math.floor(ef), 0, 5),
		len = math.floor(length),
		w = math.floor(width),
		mph = if mph then round1(mph) else nil,
		pay = math.floor(credits),
	}
	table.insert(profile.surveys, entry)
	while #profile.surveys > MAX_SURVEYS do
		table.remove(profile.surveys, 1)
	end
	profile.dirty = true
	return entry
end

-- Adds credits straight to a player (tornado data is paid this way)
function Progress.grant(player: Player, points: number)
	local profile = profiles[player]
	if not profile then
		return
	end

	profile.credits += math.max(math.floor(points), 0)
	profile.dirty = true
	publish(player, profile)
end

-- The few balloon findings that are saved with a journal entry
local function packBalloon(b)
	if not b then
		return nil
	end
	return {
		top = math.floor(b.top + 0.5),
		tt = round1(b.topTemp),
		mw = round1(b.maxWind),
		mwh = math.floor(b.maxWindH + 0.5),
		inv = b.inversion,
		cb = if b.cloudBase then math.floor(b.cloudBase + 0.5) else nil,
		jet = b.jet,
		st = b.storm,
		ok = b.complete,
	}
end

-- Writes a reading into the player's journal. Also stamps the reading with the current time.
function Progress.record(player: Player, reading)
	local profile = profiles[player]
	if not profile then
		return
	end

	reading.time = os.time()

	table.insert(profile.journal, {
		t = reading.time,
		site = reading.siteId,
		temp = round1(reading.temperature),
		pres = round1(reading.pressure),
		wind = round1(reading.wind),
		alt = math.floor(reading.altitude + 0.5),
		cond = reading.conditions,
		clock = round1(reading.clock or 0),
		ef = reading.ef,
		mph = if reading.mph then round1(reading.mph) else nil,
		bal = packBalloon(reading.balloon),
	})

	while #profile.journal > MAX_JOURNAL do
		table.remove(profile.journal, 1)
	end
	profile.dirty = true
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

	-- The journal asks for the saved log when it opens (returns nil until the data has loaded)
	local getJournal = Instance.new("RemoteFunction")
	getJournal.Name = "GetJournal"
	getJournal.OnServerInvoke = function(player: Player)
		local profile = profiles[player]
		return profile and profile.journal
	end
	getJournal.Parent = ReplicatedStorage
	
	-- The Journal asks for the saved surveys when it opens (nothing comes back until the player's data has loaded)
	local getSurveys = Instance.new("RemoteFunction")
	getSurveys.Name = "GetSurveys"
	getSurveys.OnServerInvoke = function(player: Player)
		local profile = profiles[player]
		return profile and profile.surveys
	end
	getSurveys.Parent = ReplicatedStorage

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