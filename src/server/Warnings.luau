local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local StormInfo = require(ReplicatedStorage.Shared.StormInfo)
local WarningInfo = require(ReplicatedStorage.Shared.WarningInfo)
local Storm = require(script.Parent.Storm)

local Warnings = {}

local TICK = 1 -- seconds between checks

-- When alerts go out
local TORNADO_RENEW = 25 -- a Tornado Warning is renewed when this little time is left
local SPS_AT = 0.35 -- storm strength for a Special Weather Statement
local SVR_AT = 0.7 -- storm strength for a Severe Thunderstorm Warning
local FLOOD_WETNESS = 0.55 -- ground wetness (0 to 1) before a Flash Flood Warning is considered
local RENEW_BEFORE = 20 -- other warnings are renewed when this little time is left
local CANCEL_AFTER = 12 -- seconds with nothing to warn about before a Tornado Warning is cancelled

-- Used if a storm somehow has no forecast outcome yet
local DEFAULT_SCENARIO = { warned = true, svrDelay = 0, tornado = "normal", lead = 45, lateBy = 10 }

-- Why an alert ended, in plain words (these show up in the notices players see)
local WHY = {
	falseAlarm = "Rotation has weakened and no tornado was confirmed.",
	lifted = "The tornado has lifted and the threat has passed.",
	svr = "The storm has weakened below severe limits.",
	ffw = "Heavy rain has eased.",
	weakening = "The storm is weakening.",
	dissipated = "The storm has dissipated.",
	expired = "This alert has run its course.",
	confirmed = "A tornado is on the ground.",
}

local rng = Random.new()

local active = {}
local nextId = 1
local dirty = true
local lastSeed = nil
local flags = {}
local tornadoGone = 0
local onGroundTime = 0
local svrWait = 0
local noticeEvent: RemoteEvent? = nil

local function round(value: number): number
	return math.floor(value * 10 + 0.5) / 10
end

-- The way the storm is travelling, as a unit vector
local function unit(storm): (number, number)
	local fx, fz = storm.direction.X, storm.direction.Z
	local length = math.sqrt(fx * fx + fz * fz)
	if length < 0.001 then
		return 0, -1
	end
	return fx / length, fz / length
end

-- A world position in the storm's own frame (r to its right, f along its path)
local function toFrame(storm, x: number, z: number): (number, number)
	local fx, fz = unit(storm)
	local ox, oz = x - storm.center.X, z - storm.center.Z
	return ox * -fz + oz * fx, ox * fx + oz * fz
end

-- A polygon in the storm's frame at this moment. It stays put in the world once it's issued.
local function polygon(storm, rBackMin, rBackMax, rFrontMin, rFrontMax, fBack, fFront): { number }
	local points = {}
	local function add(r: number, f: number)
		local world = StormInfo.toWorld(storm, r, f)
		table.insert(points, round(world.X))
		table.insert(points, round(world.Z))
	end

	-- Slightly bulging sides, so it looks hand-drawn instead of a perfect trapezoid
	local width = ((rBackMax - rBackMin) + (rFrontMax - rFrontMin)) / 2
	local bulge = width * rng:NextNumber(0, 0.05)
	local midF = (fBack + fFront) / 2

	add(rBackMin, fBack)
	add(rBackMax, fBack)
	add((rBackMax + rFrontMax) / 2 + bulge, midF)
	add(rFrontMax, fFront)
	add(rFrontMin, fFront)
	add((rBackMin + rFrontMin) / 2 - bulge, midF)
	return points
end

local function find(kind: string)
	for _, warning in active do
		if warning.kind == kind then
			return warning
		end
	end
	return nil
end

-- Takes an alert off the list without telling anyone (used when one alert replaces another)
local function remove(kind: string)
	for i = #active, 1, -1 do
		if active[i].kind == kind then
			table.remove(active, i)
			dirty = true
		end
	end
end

-- Tells every player an alert has ended (or changed), and whether it covered where they are
local function notify(warning, action: string, text: string)
	local info = WarningInfo.TYPES[warning.kind]
	print(string.format("[Warnings] %s %s: %s", info.name, action, text))

	if not noticeEvent then
		return
	end
	for _, player in Players:GetPlayers() do
		local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
		local covered = root ~= nil and WarningInfo.contains(warning, root.Position.X, root.Position.Z)
		noticeEvent:FireClient(player, {
			kind = warning.kind,
			action = action,
			text = text,
			covered = covered,
			tag = warning.tag,
		})
	end
end

-- Ends an alert early and announces it
local function finish(kind: string, action: string, text: string)
	for i = #active, 1, -1 do
		local warning = active[i]
		if warning.kind == kind then
			table.remove(active, i)
			dirty = true
			notify(warning, action, text)
		end
	end
end

-- Puts out an alert. A new one of the same kind replaces the old, quietly.
-- tag is "radar" or "confirmed" for tornado warnings.
local function issue(kind: string, storm, points: { number }, tag: string?)
	remove(kind)

	local info = WarningInfo.TYPES[kind]
	local now = workspace:GetServerTimeNow()
	local fx, fz = unit(storm)

	table.insert(active, {
		id = nextId,
		kind = kind,
		issued = round(now),
		expires = round(now + info.duration),
		points = points,
		dx = math.floor(fx * 1000 + 0.5) / 1000,
		dz = math.floor(fz * 1000 + 0.5) / 1000,
		tag = tag,
	})
	nextId += 1
	dirty = true

	print("[Warnings] " .. info.name .. (if tag then " (" .. tag .. ")" else "") .. " issued")
end

local function publish()
	ReplicatedStorage:SetAttribute("Warnings", HttpService:JSONEncode(active))
end

local function tick()
	local now = workspace:GetServerTimeNow()

	-- Alerts that have run out
	for i = #active, 1, -1 do
		local warning = active[i]
		if warning.expires <= now then
			table.remove(active, i)
			dirty = true
			notify(warning, "expired", WHY.expired)
		end
	end

	local storm = StormInfo.get()
	local info = StormInfo.TYPES[storm.kind]
	local scenario = Storm.info.scenario or DEFAULT_SCENARIO

	-- A new storm starts with a clean slate
	if storm.seed ~= lastSeed then
		lastSeed = storm.seed
		flags = {}
		tornadoGone = 0
		onGroundTime = 0
		svrWait = 0
	end

	-- When the sky is calm again, everything still open is cancelled
	if storm.phase == "calm" then
		for _, warning in active do
			notify(warning, "cancelled", WHY.dissipated)
		end
		if #active > 0 then
			table.clear(active)
			dirty = true
		end
		return
	end
	if not info or storm.intensity <= 0.03 then
		return
	end

	-- Watches and statements are cancelled once the storm starts to fade
	if storm.phase == "fading" then
		for _, kind in { "tornadoWatch", "svrWatch", "sps" } do
			finish(kind, "cancelled", WHY.weakening)
		end
	end

	local speed = info.speed
	local R, S = storm.radius, storm.stretch
	local L = R * S

	-- Watch: a huge box over the storm's whole path. A storm that catches the forecast off guard doesn't get one.
	if storm.phase == "forming" and not flags.watch then
		flags.watch = true
		if scenario.warned then
			local kind = if info.tornado >= 0.3 then "tornadoWatch" else "svrWatch"
			local duration = WarningInfo.TYPES[kind].duration
			local wide = L * 1.4 + 150
			issue(kind, storm, polygon(storm, -wide, wide, -wide * 1.15, wide * 1.15, -R * 1.3, speed * duration * 0.8 + R))
		end
	end

	-- Special Weather Statement: the storm is strengthening, but isn't severe yet
	if storm.phase == "forming" and storm.intensity >= SPS_AT and not flags.sps and not flags.svr then
		flags.sps = true
		if scenario.warned then
			local duration = WarningInfo.TYPES.sps.duration
			issue("sps", storm, polygon(storm, -L * 1.15, L * 1.15, -L * 1.25, L * 1.25, -R * 1.15, speed * duration + R * 1.15))
		end
	end

	-- Severe Thunderstorm Warning: out while the storm is strong, and renewed as long as it stays so.
	-- On a missed storm it comes late (svrDelay seconds after the storm turns severe) or never.
	-- It's cancelled early once the storm weakens.
	if storm.intensity >= SVR_AT then
		svrWait += TICK
	end
	local svr = find("svr")
	local wantSvr = storm.intensity >= SVR_AT or (svr ~= nil and storm.intensity >= 0.3)
	if svr and not wantSvr then
		finish("svr", "cancelled", WHY.svr)
		svr = nil
	end
	local ready = svr ~= nil or svrWait >= scenario.svrDelay
	if wantSvr and ready and (not svr or WarningInfo.remaining(svr) < RENEW_BEFORE) then
		flags.svr = true
		remove("sps")
		local duration = WarningInfo.TYPES.svr.duration
		issue("svr", storm, polygon(storm, -L * 1.05, L * 1.05, -L * 1.2, L * 1.2, -R * 1.05, speed * duration * 0.9 + R * 1.05))
	end

	-- Flash Flood Warning: heavy rain falling on ground that's already soaked. It's cancelled when the rain eases.
	local wetness = ReplicatedStorage:GetAttribute("GroundWetness") or 0
	local ffw = find("ffw")
	local wantFfw = (storm.phase == "active" or storm.phase == "fading") and storm.intensity >= 0.4 and wetness >= FLOOD_WETNESS
	local keepFfw = ffw ~= nil and storm.intensity >= 0.2 and wetness >= FLOOD_WETNESS - 0.15
	if ffw and not (wantFfw or keepFfw) then
		finish("ffw", "cancelled", WHY.ffw)
		ffw = nil
	end
	if wantFfw and (not ffw or WarningInfo.remaining(ffw) < RENEW_BEFORE) then
		local layout = StormInfo.layout(storm)
		local rMin, rMax, fMin, fMax = math.huge, -math.huge, math.huge, -math.huge
		for _, core in layout.rain do
			rMin = math.min(rMin, core.r - core.rad)
			rMax = math.max(rMax, core.r + core.rad)
			fMin = math.min(fMin, core.f - core.rad)
			fMax = math.max(fMax, core.f + core.rad)
		end
		if rMin < math.huge then
			issue("ffw", storm, polygon(storm, rMin - 30, rMax + 30, rMin - 60, rMax + 60, fMin - 30, fMax + speed * 60))
		end
	end

	-- Tornado Warning. Whether and when it goes out depends on how the forecast treats this storm:
	--   a real tornado is warned ahead of time ("normal", "short"), only after touchdown ("late"), or never ("none")
	--   a false alarm gets a warning for rotation that never becomes a tornado
	local tornado = StormInfo.tornado()
	local onGround = tornado.strength > 0.05
	onGroundTime = if onGround then onGroundTime + TICK else 0

	local mode = scenario.tornado
	local dropIn = Storm.info.dropIn
	local alarm = scenario.falseAlarm

	local want, tag = false, "radar"
	if onGround then
		tag = "confirmed"
		if mode == "late" then
			want = onGroundTime >= scenario.lateBy
		else
			want = mode ~= "none"
		end
	elseif dropIn ~= nil and (mode == "normal" or mode == "short") and dropIn <= scenario.lead then
		want = true
	elseif
		alarm ~= nil
		and scenario.warned
		and storm.phase == "active"
		and Storm.info.activeTime >= alarm.warnAt
		and tornado.rotation > 0.05
	then
		want = true
	end

	if want then
		tornadoGone = 0
		local existing = find("tornado")

		-- Touchdown confirms a warning that was issued on radar rotation
		if existing and tag == "confirmed" and existing.tag ~= "confirmed" then
			existing.tag = "confirmed"
			dirty = true
			notify(existing, "confirmed", WHY.confirmed)
		end

		local outside = existing ~= nil
			and onGround
			and not WarningInfo.contains(existing, tornado.position.X, tornado.position.Z)

		if not existing or WarningInfo.remaining(existing) < TORNADO_RENEW or outside then
			local r0, f0
			if onGround then
				r0, f0 = toFrame(storm, tornado.position.X, tornado.position.Z)
			else
				local wall = StormInfo.layout(storm).wall
				r0, f0 = wall.r, wall.f
			end
			local duration = WarningInfo.TYPES.tornado.duration
			issue("tornado", storm, polygon(storm, r0 - 130, r0 + 130, r0 - 240, r0 + 240, f0 - 140, f0 + speed * duration), tag)
		end
	else
		tornadoGone += TICK
		local existing = find("tornado")
		if tornadoGone >= CANCEL_AFTER and existing then
			finish("tornado", "cancelled", if existing.tag == "confirmed" then WHY.lifted else WHY.falseAlarm)
		end
	end
end

-- Starts the warning system. Call once, after Storm.start().
function Warnings.start()
	-- The channel that tells players an alert has ended
	local event = Instance.new("RemoteEvent")
	event.Name = "WarningNotice"
	event.Parent = ReplicatedStorage
	noticeEvent = event

	publish()

	task.spawn(function()
		while true do
			task.wait(TICK)

			local ok, err = pcall(tick)
			if not ok then
				warn("[Warnings] " .. tostring(err))
			end

			if dirty then
				dirty = false
				publish()
			end
		end
	end)
end

return Warnings