local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local StormInfo = require(ReplicatedStorage.Shared.StormInfo)
local WarningInfo = require(ReplicatedStorage.Shared.WarningInfo)
local Storm = require(script.Parent.Storm)

local Warnings = {}

local TICK = 1 -- seconds between checks

-- When alerts go out
local TORNADO_LEAD = 45 -- a Tornado Warning goes out this many seconds before touchdown
local TORNADO_RENEW = 25 -- ...and is renewed when this little time is left
local SPS_AT = 0.35 -- storm strength for a Special Weather Statement
local SVR_AT = 0.7 -- storm strength for a Severe Thunderstorm Warning
local FLOOD_WETNESS = 0.55 -- ground wetness (0 to 1) before a Flash Flood Warning is considered
local RENEW_BEFORE = 20 -- other warnings are renewed when this little time is left
local CANCEL_AFTER = 12 -- seconds with no tornado before its warning is cancelled

local rng = Random.new()

local active = {}
local nextId = 1
local dirty = true
local lastSeed = nil
local flags = {}
local tornadoGone = 0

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

local function remove(kind: string)
	for i = #active, 1, -1 do
		if active[i].kind == kind then
			table.remove(active, i)
			dirty = true
		end
	end
end

-- Puts out an alert. A new one of the same kind replaces the old.
local function issue(kind: string, storm, points: { number })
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
	})
	nextId += 1
	dirty = true

	print("[Warnings] " .. info.name .. " issued")
end

local function publish()
	ReplicatedStorage:SetAttribute("Warnings", HttpService:JSONEncode(active))
end

local function tick()
	local now = workspace:GetServerTimeNow()

	-- Alerts that have run out
	for i = #active, 1, -1 do
		if active[i].expires <= now then
			table.remove(active, i)
			dirty = true
		end
	end

	local storm = StormInfo.get()
	local info = StormInfo.TYPES[storm.kind]

	-- A new storm starts with a clean slate
	if storm.seed ~= lastSeed then
		lastSeed = storm.seed
		flags = {}
		tornadoGone = 0
	end

	-- When the sky is calm again, everything is cancelled
	if storm.phase == "calm" then
		if #active > 0 then
			table.clear(active)
			dirty = true
		end
		return
	end
	if not info or storm.intensity <= 0.03 then
		return
	end

	local speed = info.speed
	local R, S = storm.radius, storm.stretch
	local L = R * S

	-- Watch: a huge box over the storm's whole path, issued as soon as it starts to form
	if storm.phase == "forming" and not flags.watch then
		flags.watch = true
		local kind = if info.tornado >= 0.3 then "tornadoWatch" else "svrWatch"
		local duration = WarningInfo.TYPES[kind].duration
		local wide = L * 1.4 + 150
		issue(kind, storm, polygon(storm, -wide, wide, -wide * 1.15, wide * 1.15, -R * 1.3, speed * duration * 0.8 + R))
	end

	-- Special Weather Statement: the storm is strengthening, but isn't severe yet
	if storm.phase == "forming" and storm.intensity >= SPS_AT and not flags.sps and not flags.svr then
		flags.sps = true
		local duration = WarningInfo.TYPES.sps.duration
		issue("sps", storm, polygon(storm, -L * 1.15, L * 1.15, -L * 1.25, L * 1.25, -R * 1.15, speed * duration + R * 1.15))
	end

	-- Severe Thunderstorm Warning: out while the storm is strong, and renewed as long as it stays so
	local svr = find("svr")
	local wantSvr = storm.intensity >= SVR_AT or (svr ~= nil and storm.intensity >= 0.3)
	if wantSvr and (not svr or WarningInfo.remaining(svr) < RENEW_BEFORE) then
		flags.svr = true
		remove("sps")
		local duration = WarningInfo.TYPES.svr.duration
		issue("svr", storm, polygon(storm, -L * 1.05, L * 1.05, -L * 1.2, L * 1.2, -R * 1.05, speed * duration * 0.9 + R * 1.05))
	end

	-- Flash Flood Warning: heavy rain falling on ground that's already soaked
	local wetness = ReplicatedStorage:GetAttribute("GroundWetness") or 0
	local ffw = find("ffw")
	local wantFfw = (storm.phase == "active" or storm.phase == "fading") and storm.intensity >= 0.4 and wetness >= FLOOD_WETNESS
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

	-- Tornado Warning: goes out ahead of touchdown, and follows the tornado while it's on the ground
	local tornado = StormInfo.tornado()
	local dropIn = Storm.info.dropIn
	local pending = dropIn ~= nil and dropIn <= TORNADO_LEAD
	local onGround = tornado.strength > 0.05

	if pending or onGround then
		tornadoGone = 0
		local existing = find("tornado")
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
			issue("tornado", storm, polygon(storm, r0 - 130, r0 + 130, r0 - 240, r0 + 240, f0 - 140, f0 + speed * duration))
		end
	else
		tornadoGone += TICK
		if tornadoGone >= CANCEL_AFTER and find("tornado") then
			remove("tornado")
		end
	end
end

-- Starts the warning system. Call once, after Storm.start().
function Warnings.start()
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