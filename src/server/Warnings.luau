local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local StormInfo = require(ReplicatedStorage.Shared.StormInfo)
local WarningInfo = require(ReplicatedStorage.Shared.WarningInfo)
local Detection = require(ReplicatedStorage.Shared.Detection)
local Storm = require(script.Parent.Storm)
local GlobalWind = require(ReplicatedStorage.Shared.GlobalWind)

local Warnings = {}

local TYPES = StormInfo.TYPES
local TICK = 1 -- seconds between checks

local TORNADO_RENEW = 25 -- a Tornado Warning is renewed when this little time is left
local SPS_AT = 0.35 -- storm strength for a Special Weather Statement
local SVR_AT = 0.7 -- storm strength for a Severe Thunderstorm Warning
local FLOOD_WETNESS = 0.55 -- ground wetness (0 to 1) before a Flash Flood Warning is considered
local RENEW_BEFORE = 20 -- other warnings are renewed when this little time is left
local CANCEL_AFTER = 12 -- seconds with nothing to warn about before a Tornado Warning is cancelled
local FADE_KEEP = 11 -- seconds an ended alert stays on the list, so the map can fade it out

local NOTICE_RANGE = 1500 -- players farther than this from an alert's area aren't sent pop-ups about it

local DEFAULT_SCENARIO = { warned = true, svrDelay = 0, tornado = "normal", lead = 45, lateBy = 10 }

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
local ended = {}
local states = {}
local nextId = 1
local dirty = true
local noticeEvent: RemoteEvent? = nil

local function round(value: number): number
	return math.floor(value * 10 + 0.5) / 10
end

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

local function find(kind: string, sid: number)
	for _, warning in active do
		if warning.kind == kind and warning.sid == sid then
			return warning
		end
	end
	return nil
end

-- Takes an alert off the list without telling anyone (used when a new one replaces it)
local function replace(kind: string, sid: number)
	for i = #active, 1, -1 do
		if active[i].kind == kind and active[i].sid == sid then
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
		local near = root ~= nil and WarningInfo.distanceTo(warning, root.Position.X, root.Position.Z) < NOTICE_RANGE
		local emergency = action == "upgraded" and (warning.threat or 0) >= 3
		if not (covered or near or emergency) then
			continue
		end
		noticeEvent:FireClient(player, {
			kind = warning.kind,
			action = action,
			text = text,
			covered = covered or (action == "upgraded" and (warning.threat or 0) >= 3),
			threat = warning.threat,
			tag = warning.tag,
		})
	end
end

-- Ends an alert: it leaves the active list, keeps its shape for a few seconds so the map can fade it, and everyone is told
local function close(warning, action: string, text: string)
	local index = table.find(active, warning)
	if index then
		table.remove(active, index)
	end
	warning.ended = round(workspace:GetServerTimeNow())
	warning.how = action
	table.insert(ended, warning)
	dirty = true
	notify(warning, action, text)
end

local function finish(kind: string, sid: number, action: string, text: string)
	local warning = find(kind, sid)
	if warning then
		close(warning, action, text)
	end
end

-- Puts out an alert. A new one of the same kind for the same storm replaces the old, quietly.
-- tag is "radar" or "confirmed" for tornado warnings.
local function issue(kind: string, storm, points: { number }, tag: string?, extra: any?)
	replace(kind, storm.id)

	local info = WarningInfo.TYPES[kind]
	local now = workspace:GetServerTimeNow()
	local fx, fz = unit(storm)

	table.insert(active, {
		id = nextId,
		sid = storm.id,
		kind = kind,
		issued = round(now),
		expires = round(now + info.duration),
		points = points,
		dx = math.floor(fx * 1000 + 0.5) / 1000,
		dz = math.floor(fz * 1000 + 0.5) / 1000,
		tag = tag,
		threat = extra and extra.threat or 0,
		vrot = extra and extra.vrot,
	})
	nextId += 1
	dirty = true

	print("[Warnings] " .. info.name .. (if tag then " (" .. tag .. ")" else "") .. " issued")
end

local function publish()
	local all = table.clone(active)
	for _, warning in ended do
		table.insert(all, warning)
	end
	ReplicatedStorage:SetAttribute("Warnings", HttpService:JSONEncode(all))
end

-- Works out what alerts one storm needs
local function handle(s)
	local info = TYPES[s.kind]
	local st = states[s.id]
	if not st then
		st = { flags = {}, tornadoGone = 0, onGroundTime = 0, svrWait = 0 }
		states[s.id] = st
	end
	-- Watches and statements end as soon as the storm is past its peak (this has to come before the early return)
	if s.phase == "fading" or s.intensity <= 0.03 then
		for _, kind in { "tornadoWatch", "svrWatch", "sps" } do
			finish(kind, s.id, "cancelled", WHY.weakening)
		end
	end
	if s.intensity <= 0.03 then
		return
	end

	local speed = info.speed * GlobalWind.factor()
	local R, S = s.radius, s.stretch
	local L = R * S

	if info.severe then
		local scenario = s.scenario or DEFAULT_SCENARIO

		-- Watch: a huge box over the storm's whole path. A storm that catches the forecast off guard doesn't get one.
		if s.phase == "forming" and not st.flags.watch then
			st.flags.watch = true
			if scenario.warned then
				local kind = if info.tornado >= 0.3 then "tornadoWatch" else "svrWatch"
				local duration = WarningInfo.TYPES[kind].duration
				local wide = L * 1.4 + 150
				issue(kind, s, polygon(s, -wide, wide, -wide * 1.15, wide * 1.15, -R * 1.3, speed * duration * 0.8 + R))
			end
		end

		-- Special Weather Statement: the storm is strengthening, but isn't severe yet
		if s.phase == "forming" and s.intensity >= SPS_AT and not st.flags.sps and not st.flags.svr then
			st.flags.sps = true
			if scenario.warned then
				local duration = WarningInfo.TYPES.sps.duration
				issue("sps", s, polygon(s, -L * 1.15, L * 1.15, -L * 1.25, L * 1.25, -R * 1.15, speed * duration + R * 1.15))
			end
		end

		-- Severe Thunderstorm Warning. On a missed storm it comes late or never. It's cancelled early once the storm weakens.
		if s.intensity >= SVR_AT then
			st.svrWait += TICK
		end
		local svr = find("svr", s.id)
		local wantSvr = s.intensity >= SVR_AT or (svr ~= nil and s.intensity >= 0.3)
		if svr and not wantSvr then
			finish("svr", s.id, "cancelled", WHY.svr)
			svr = nil
		end
		local ready = svr ~= nil or st.svrWait >= scenario.svrDelay
		if wantSvr and ready and (not svr or WarningInfo.remaining(svr) < RENEW_BEFORE) then
			st.flags.svr = true
			finish("sps", s.id, "cancelled", WHY.svr)
			local duration = WarningInfo.TYPES.svr.duration
			issue("svr", s, polygon(s, -L * 1.05, L * 1.05, -L * 1.2, L * 1.2, -R * 1.05, speed * duration * 0.9 + R * 1.05))
		end

		-- Tornado Warning. Whether and when it goes out depends on how the forecast treats this storm.
		local onGround = s.tornadoStrength > 0.05
		st.onGroundTime = if onGround then st.onGroundTime + TICK else 0

		local mode = scenario.tornado
		local alarm = scenario.falseAlarm
		local want, tag = false, "radar"
		if onGround then
			tag = "confirmed"
			if mode == "late" then
				want = st.onGroundTime >= scenario.lateBy
			else
				want = mode ~= "none"
			end
		elseif s.dropIn ~= nil and (mode == "normal" or mode == "short") and s.dropIn <= scenario.lead then
			want = true
		elseif alarm ~= nil and scenario.warned and s.phase == "active" and s.activeTime >= alarm.warnAt and s.rotation > 0.05 then
			want = true
		end

		if want then
			st.tornadoGone = 0
			local existing = find("tornado", s.id)

			-- What radar says about the rotation right now (the same reading the TVS marker shows)
			local vrot = Detection.rotationNear(s)
			local level = WarningInfo.threatFor(vrot)

			-- Touchdown confirms a warning that was issued on radar rotation
			if existing and tag == "confirmed" and existing.tag ~= "confirmed" then
				existing.tag = "confirmed"
				dirty = true
				notify(existing, "confirmed", WHY.confirmed)
			end

			local outside = existing ~= nil and onGround and not WarningInfo.contains(existing, s.rotPos.X, s.rotPos.Z)

			if not existing or WarningInfo.remaining(existing) < TORNADO_RENEW or outside then
				local r0, f0
				if onGround then
					r0, f0 = toFrame(s, s.rotPos.X, s.rotPos.Z)
				else
					local wall = StormInfo.layout(s).wall
					r0, f0 = wall.r, wall.f
				end
				local duration = WarningInfo.TYPES.tornado.duration
				issue(
					"tornado",
					s,
					polygon(s, r0 - 130, r0 + 130, r0 - 240, r0 + 240, f0 - 140, f0 + speed * duration),
					tag,
					{ threat = existing and existing.threat or 0, vrot = vrot }
				)
			end

			-- Keep the rotation reading current, and upgrade the wording as the tornado shows itself to be stronger
			local current = find("tornado", s.id)
			if current then
				local rounded = math.floor(vrot + 0.5)
				if current.vrot ~= rounded then
					current.vrot = rounded
					dirty = true
				end

				if level > (current.threat or 0) then
					issue("tornado", s, current.points, current.tag, { threat = level, vrot = rounded })
					local upgraded = find("tornado", s.id)
					if upgraded then
						notify(upgraded, "upgraded", WarningInfo.THREAT[level].text)
					end
				end
			end
		else
			st.tornadoGone += TICK
			local existing = find("tornado", s.id)
			if st.tornadoGone >= CANCEL_AFTER and existing then
				finish("tornado", s.id, "cancelled", if existing.tag == "confirmed" then WHY.lifted else WHY.falseAlarm)
			end
		end
	end

	-- Flash Flood Warning: heavy rain falling on ground that's already soaked (showers can cause one too)
	local wetness = math.clamp((s.activeTime or 0) / 90, 0, 1) -- how long this storm has been dumping rain
	local ffw = find("ffw", s.id)
	local layout = StormInfo.layout(s)
	local wantFfw = (s.phase == "active" or s.phase == "fading") and s.intensity >= 0.4 and wetness >= FLOOD_WETNESS and #layout.rain > 0
	local keepFfw = ffw ~= nil and s.intensity >= 0.2 and wetness >= FLOOD_WETNESS - 0.15
	if ffw and not (wantFfw or keepFfw) then
		finish("ffw", s.id, "cancelled", WHY.ffw)
		ffw = nil
	end
	if wantFfw and (not ffw or WarningInfo.remaining(ffw) < RENEW_BEFORE) then
		local rMin, rMax, fMin, fMax = math.huge, -math.huge, math.huge, -math.huge
		for _, core in layout.rain do
			rMin = math.min(rMin, core.r - core.rad)
			rMax = math.max(rMax, core.r + core.rad)
			fMin = math.min(fMin, core.f - core.rad)
			fMax = math.max(fMax, core.f + core.rad)
		end
		issue("ffw", s, polygon(s, rMin - 30, rMax + 30, rMin - 60, rMax + 60, fMin - 30, fMax + speed * 60))
	end
end

local function tick()
	local now = workspace:GetServerTimeNow()

	-- Alerts that have run out
	for i = #active, 1, -1 do
		local warning = active[i]
		if warning.expires <= now then
			close(warning, "expired", WHY.expired)
		end
	end

	-- Ended alerts only stay around long enough to fade out on the map
	for i = #ended, 1, -1 do
		if now - ended[i].ended > FADE_KEEP then
			table.remove(ended, i)
			dirty = true
		end
	end

	-- A storm that's gone takes all of its alerts with it
	local present = {}
	for _, s in Storm.storms do
		present[s.id] = true
	end
	for i = #active, 1, -1 do
		local warning = active[i]
		if not present[warning.sid] then
			close(warning, "cancelled", WHY.dissipated)
		end
	end
	for id in states do
		if not present[id] then
			states[id] = nil
		end
	end

	for _, s in Storm.storms do
		local ok, err = pcall(handle, s)
		if not ok then
			warn("[Warnings] storm " .. s.id .. ": " .. tostring(err))
		end
	end
end

-- Starts the warning system. Call once, after Storm.start().
function Warnings.start()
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