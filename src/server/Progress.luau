local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Upgrades = require(ReplicatedStorage.Shared.Upgrades)
local Crafting = require(ReplicatedStorage.Shared.Crafting)

local Progress = {}

local STORE_NAME = "RoverProgress_v1"
local AUTOSAVE_EVERY = 90 -- seconds
local MAX_JOURNAL = 150 -- readings kept per player (oldest are dropped first)
local MAX_SURVEYS = 60 -- completed damage surveys kept per player
local MAX_SOUNDINGS = 12 -- balloon soundings kept in full (the whole profile)
local MAX_RECENT = 6 -- this session's flights held in memory so they can still be saved

-- Survey payouts
local BASE_POINTS = 10
local ALTITUDE_STEP = 5 -- one bonus point per this many studs of altitude
local CONDITION_MULTIPLIER = { settled = 1, unsettled = 1.5, storm = 3 }

local SAVED_KEYS = { "credits", "hull", "suspension", "barometer", "speed", "radar", "parts", "kits", "armored" }
local LEVEL_KEYS = { "hull", "suspension", "barometer", "speed", "radar" }
local COUNT_KEYS = { "parts", "kits", "armored" }

local store = DataStoreService:GetDataStore(STORE_NAME)
local profiles = {}

local function round1(value: number): number
	return math.floor(value * 10 + 0.5) / 10
end

local function round2(value: number): number
	return math.floor(value * 100 + 0.5) / 100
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
		fld = if entry.fld == true then true else nil,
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

-- A saved balloon sounding: the summary of what it found, and the whole profile
local SUMMARY_NUMBERS = { "top", "fraction", "surfaceTemp", "topTemp", "surfacePres", "topPres", "maxWind", "maxWindH", "maxWindDir" }
local SUMMARY_OPTIONAL = { "inversionBase", "cloudBase", "cloudTop", "jetWind", "jetH", "shear06" }
local SUMMARY_FLAGS = { "inversion", "jet", "shearFlag", "storm", "complete" }
local PROFILE_KEYS = { "t", "p", "w", "d", "rh" }

local function cleanNumbers(list, maxCount: number)
	if type(list) ~= "table" or #list < 2 or #list > maxCount then
		return nil
	end
	local out = table.create(#list)
	for i, value in list do
		if type(value) ~= "number" then
			return nil
		end
		out[i] = value
	end
	return out
end

local function cleanSounding(entry)
	if type(entry) ~= "table" or type(entry.t) ~= "number" or type(entry.sum) ~= "table" or type(entry.p) ~= "table" then
		return nil
	end

	local heights = cleanNumbers(entry.p.h, 90)
	if not heights then
		return nil
	end
	local profile = { h = heights }
	for _, key in PROFILE_KEYS do
		local list = cleanNumbers(entry.p[key], 90)
		if not list or #list ~= #heights then
			return nil
		end
		profile[key] = list
	end

	local sum = {}
	for _, key in SUMMARY_NUMBERS do
		if type(entry.sum[key]) ~= "number" then
			return nil
		end
		sum[key] = entry.sum[key]
	end
	for _, key in SUMMARY_OPTIONAL do
		if type(entry.sum[key]) == "number" then
			sum[key] = entry.sum[key]
		end
	end
	for _, key in SUMMARY_FLAGS do
		sum[key] = entry.sum[key] == true
	end
	if type(entry.sum.reason) == "string" then
		sum.reason = string.sub(entry.sum.reason, 1, 24)
	end

	return {
		t = entry.t,
		site = if type(entry.site) == "number" then entry.site else 0,
		fld = if entry.fld == true then true else nil,
		sum = sum,
		p = profile,
	}
end

-- Turns this session's flight into the form that gets saved
local function packSounding(r)
	local sum = {}
	for _, key in SUMMARY_NUMBERS do
		sum[key] = round2(r.sum[key] or 0)
	end
	for _, key in SUMMARY_OPTIONAL do
		if r.sum[key] then
			sum[key] = round2(r.sum[key])
		end
	end
	for _, key in SUMMARY_FLAGS do
		sum[key] = r.sum[key] == true
	end
	sum.reason = r.sum.reason

	return { t = r.t, site = r.site or 0, fld = if r.fld then true else nil, sum = sum, p = r.p }
end

-- The few balloon findings that are saved with every journal entry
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

-- Copies a profile onto the player as attributes, so the client and other scripts can read it
local function publish(player: Player, profile)
	player:SetAttribute("Credits", profile.credits)
	player:SetAttribute("HullLevel", profile.hull)
	player:SetAttribute("SuspensionLevel", profile.suspension)
	player:SetAttribute("BarometerLevel", profile.barometer)
	player:SetAttribute("SpeedLevel", profile.speed)
	player:SetAttribute("RadarLevel", profile.radar)
	player:SetAttribute("SondeParts", profile.parts)
	player:SetAttribute("FieldKits", profile.kits)
	player:SetAttribute("ArmoredKits", profile.armored)
end

local function load(player: Player)
	local profile = {
		credits = 0,
		hull = 0,
		suspension = 0,
		barometer = 0,
		speed = 0,
		radar = 0,
		parts = 0,
		kits = 0,
		armored = 0,
		journal = {},
		surveys = {},
		sounds = {},
		recent = {},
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
			for _, key in COUNT_KEYS do
				profile[key] = math.clamp(profile[key], 0, if key == "parts" then 9999 else Crafting.MAX_CARRIED)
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

			if type(saved.sounds) == "table" then
				for _, entry in saved.sounds do
					local clean = cleanSounding(entry)
					if clean then
						table.insert(profile.sounds, clean)
					end
				end
				while #profile.sounds > MAX_SOUNDINGS do
					table.remove(profile.sounds, 1)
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
			parts = profile.parts,
			kits = profile.kits,
			armored = profile.armored,
			journal = profile.journal,
			surveys = profile.surveys,
			sounds = profile.sounds,
		})
	end)

	if ok then
		profile.dirty = false
	else
		warn("[Progress] Save failed: " .. tostring(err))
	end
end

-- Pays out for a survey reading and returns the credits earned. bonus is the balloon's sounding bonus (1 = none).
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

-- Writes a reading into the player's journal, stamps it with a unique time, and keeps a balloon's profile
-- in memory so the player can still save it for a while afterwards.
function Progress.record(player: Player, reading)
	local profile = profiles[player]
	if not profile then
		return
	end

	-- Two readings can land in the same second, so give each one its own time
	local t = os.time()
	for i = #profile.journal, math.max(#profile.journal - 15, 1), -1 do
		if profile.journal[i].t >= t then
			t = profile.journal[i].t + 1
		end
	end
	reading.time = t

	table.insert(profile.journal, {
		t = t,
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
		fld = if reading.field then true else nil,
	})

	while #profile.journal > MAX_JOURNAL do
		table.remove(profile.journal, 1)
	end

	if reading.balloon and reading.profile then
		table.insert(profile.recent, { t = t, site = reading.siteId, fld = reading.field, sum = reading.balloon, p = reading.profile })
		while #profile.recent > MAX_RECENT do
			table.remove(profile.recent, 1)
		end
	end

	profile.dirty = true
end

-- Takes credits from a player. Returns false (and takes nothing) if they don't have enough.
function Progress.spend(player: Player, amount: number): boolean
	local profile = profiles[player]
	if not profile or profile.credits < amount then
		return false
	end

	profile.credits -= amount
	profile.dirty = true
	publish(player, profile)
	return true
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

-- Sonde parts come from balloons that report back from a station, and go into crafting field kits
function Progress.addParts(player: Player, count: number)
	local profile = profiles[player]
	if not profile then
		return
	end

	profile.parts = math.clamp(profile.parts + math.floor(count), 0, 9999)
	profile.dirty = true
	publish(player, profile)
end

-- How many of a kind of kit ("kit" or "armored") a player is carrying
function Progress.kitCount(player: Player, kind: string): number
	local profile = profiles[player]
	local recipe = Crafting.RECIPES[kind]
	if not profile or not recipe then
		return 0
	end
	return profile[recipe.field]
end

-- Uses up one kit. Returns false if there wasn't one.
function Progress.takeKit(player: Player, kind: string): boolean
	local profile = profiles[player]
	local recipe = Crafting.RECIPES[kind]
	if not profile or not recipe or profile[recipe.field] <= 0 then
		return false
	end

	profile[recipe.field] -= 1
	profile.dirty = true
	publish(player, profile)
	return true
end

-- Builds a kit from parts and credits
function Progress.craft(player: Player, kind: string): (boolean, string)
	local profile = profiles[player]
	local recipe = Crafting.RECIPES[kind]
	if not recipe then
		return false, "Unknown recipe"
	end
	if not profile then
		return false, "Still loading your data..."
	end

	if profile[recipe.field] >= Crafting.MAX_CARRIED then
		return false, string.format("You can only carry %d of those", Crafting.MAX_CARRIED)
	end
	if profile.parts < recipe.parts then
		return false, "Not enough sonde parts"
	end
	if profile.credits < recipe.credits then
		return false, "Not enough credits"
	end

	profile.parts -= recipe.parts
	profile.credits -= recipe.credits
	profile[recipe.field] += 1
	profile.dirty = true
	publish(player, profile)
	return true, recipe.name .. " crafted"
end

-- Keeps one of this session's flights (its whole profile) in the player's saved soundings
function Progress.saveSounding(player: Player, t: number): (boolean, string)
	local profile = profiles[player]
	if not profile then
		return false, "Still loading your data..."
	end

	for _, sounding in profile.sounds do
		if sounding.t == t then
			return true, "Already saved"
		end
	end
	if #profile.sounds >= MAX_SOUNDINGS then
		return false, string.format("You can keep %d soundings. Remove one first.", MAX_SOUNDINGS)
	end

	for _, flight in profile.recent do
		if flight.t == t then
			if #flight.p.h < 2 then
				return false, "That balloon was lost before it recorded a profile"
			end
			table.insert(profile.sounds, packSounding(flight))
			profile.dirty = true
			return true, "Saved"
		end
	end
	return false, "That flight is no longer available"
end

function Progress.deleteSounding(player: Player, t: number): boolean
	local profile = profiles[player]
	if not profile then
		return false
	end

	for index, sounding in profile.sounds do
		if sounding.t == t then
			table.remove(profile.sounds, index)
			profile.dirty = true
			return true
		end
	end
	return false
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

	local getSurveys = Instance.new("RemoteFunction")
	getSurveys.Name = "GetSurveys"
	getSurveys.OnServerInvoke = function(player: Player)
		local profile = profiles[player]
		return profile and profile.surveys
	end
	getSurveys.Parent = ReplicatedStorage

	-- Saved balloon soundings (the whole profile of each)
	local getSoundings = Instance.new("RemoteFunction")
	getSoundings.Name = "GetSoundings"
	getSoundings.OnServerInvoke = function(player: Player)
		local profile = profiles[player]
		return profile and profile.sounds
	end
	getSoundings.Parent = ReplicatedStorage

	local saveSounding = Instance.new("RemoteFunction")
	saveSounding.Name = "SaveSounding"
	saveSounding.OnServerInvoke = function(player: Player, t)
		if type(t) ~= "number" then
			return false, "Bad request"
		end
		return Progress.saveSounding(player, t)
	end
	saveSounding.Parent = ReplicatedStorage

	local deleteSounding = Instance.new("RemoteFunction")
	deleteSounding.Name = "DeleteSounding"
	deleteSounding.OnServerInvoke = function(player: Player, t)
		if type(t) ~= "number" then
			return false
		end
		return Progress.deleteSounding(player, t)
	end
	deleteSounding.Parent = ReplicatedStorage

	-- Crafting field balloon kits at the workshop
	local craft = Instance.new("RemoteFunction")
	craft.Name = "Craft"
	craft.OnServerInvoke = function(player: Player, kind)
		if type(kind) ~= "string" then
			return false, "Unknown recipe"
		end
		return Progress.craft(player, kind)
	end
	craft.Parent = ReplicatedStorage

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