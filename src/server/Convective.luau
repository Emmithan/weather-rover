local HttpService = game:GetService("HttpService")
local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Analysis = require(ReplicatedStorage.Shared.SoundingAnalysis)
local Fronts = require(ReplicatedStorage.Shared.Fronts)
local GlobalWind = require(ReplicatedStorage.Shared.GlobalWind)
local Outlook = require(ReplicatedStorage.Shared.Outlook)
local Sounding = require(ReplicatedStorage.Shared.Sounding)
local StormInfo = require(ReplicatedStorage.Shared.StormInfo)
local Storm = require(script.Parent.Storm)
local StormEnvironment = require(script.Parent.StormEnvironment)
local World = require(script.Parent.World)
local Watches = require(script.Parent.Watches)
local Verify = require(script.Parent.Verify)

local Convective = {}

local N, E = Outlook.GRID, Outlook.EXTENT
local STEP = 2 * E / (N - 1)
local CELL_EVERY = 0.25 -- seconds between one cell's sounding and the next
local REFRESH_EVERY = 15 -- how often the discussion is rewritten
local PASS_PAUSE = 45 -- seconds between full passes of the grid

local COMPASS = { "north", "northeast", "east", "southeast", "south", "southwest", "west", "northwest" }
local TYPES = StormInfo.TYPES

local DEAD_AIR = { mucape = 0, cape = 0, cinh = 200, shearKt = 0, srh1 = 0, srh3 = 0, stp = 0, scp = 0, lcl = 3000 }

local cells = {} -- flat list: (a - 1) * N + b, with a going west to east and b going north to south
local ready = false
Convective.cells = cells

local function compass(x: number, z: number): string
	local bearing = math.deg(math.atan2(x, -z)) % 360
	return COMPASS[math.floor(bearing / 45 + 0.5) % 8 + 1]
end

local function place(x: number, z: number): string
	if math.sqrt(x * x + z * z) < 450 then
		return "the central part of the map"
	end
	return "the " .. compass(x, z) .. " part of the map"
end

local function clockText(): string
	local c = Lighting.ClockTime
	return string.format("%02d:%02d", math.floor(c) % 24, math.floor((c % 1) * 60))
end

local function join(items): string
	if #items <= 1 then
		return items[1] or ""
	end
	return table.concat(items, ", ", 1, #items - 1) .. " and " .. items[#items]
end

-- Works out the air at one grid point, with storms left out so the outlook shows the day's potential
local function computeCell(a: number, b: number)
	local x, z = -E + (a - 1) * STEP, -E + (b - 1) * STEP
	local ground = World.heightAt(x, z)
	local profile = Sounding.forecastAt(Vector3.new(x, ground, z), ground, Lighting.ClockTime, 0, false)
	local analysis = Analysis.run(profile)
	local env = if analysis then StormEnvironment.summarize(analysis) else DEAD_AIR
	local index = Outlook.index(env)
	cells[(a - 1) * N + b] = { x = x, z = z, env = env, idx = index, level = Outlook.levelOf(index) }
end

-- Which parts of the map have cells at or above a risk level
local function sectors(minLevel: number)
	local seen, out = {}, {}
	for _, c in cells do
		if c.level >= minLevel then
			local name = if math.sqrt(c.x * c.x + c.z * c.z) < 450 then "central" else compass(c.x, c.z)
			if not seen[name] then
				seen[name] = true
				table.insert(out, name)
			end
		end
	end
	return out
end

local function frontLine(f): string
	local cx, cz = f.normal.X * f.d, f.normal.Z * f.d
	local where
	if math.abs(f.d) < 350 then
		where = "crossing the middle of the map"
	else
		where = string.format("about %d studs %s of the middle of the map", math.floor(math.abs(f.d) / 50 + 0.5) * 50, compass(cx, cz))
	end

	local line = string.format(
		"A %s is %s, moving %s at about %d studs per minute.",
		string.lower(f.name),
		where,
		compass(f.normal.X, f.normal.Z),
		math.floor(f.speed * 60 / 10 + 0.5) * 10
	)
	if f.d < -350 then
		line ..= string.format(" It should reach the middle of the map in about %d minutes.", math.max(math.floor(-f.d / f.speed / 60 + 0.5), 1))
	end
	if f.kind == "cold" then
		line ..= " Cooler, drier air with a veered wind follows it, and storms tend to start along its leading edge."
	else
		line ..= " Moist air lies ahead of it and hot, dry air behind, and supercells favor the moist side."
	end
	return line
end

local function build()
	local st = { n = 0, counts = {}, maxCape = 0, capeCell = nil, maxStp = 0, hailWind = 0, bestLevel = 0, bestCell = nil }
	for level = 0, 5 do
		st.counts[level] = 0
	end
	local shearSum, shearN, cinSum, cinN, lclSum, lclN = 0, 0, 0, 0, 0, 0

	for _, c in cells do
		local env = c.env
		st.n += 1
		st.counts[c.level] += 1
		if env.mucape > st.maxCape then
			st.maxCape, st.capeCell = env.mucape, c
		end
		st.maxStp = math.max(st.maxStp, env.stp)
		st.hailWind = math.max(st.hailWind, Outlook.hailWindPercent(env))
		if c.idx > (st.bestCell and st.bestCell.idx or -1) then
			st.bestCell = c
		end
		if env.mucape > 500 then
			shearSum, shearN = shearSum + env.shearKt, shearN + 1
			lclSum, lclN = lclSum + env.lcl, lclN + 1
		end
		if env.mucape > 1000 then
			cinSum, cinN = cinSum + env.cinh, cinN + 1
		end
		st.bestLevel = math.max(st.bestLevel, c.level)
	end
	local tornado = Outlook.tornadoPercent(st.maxStp)
	local level = st.bestLevel
	local info = Outlook.LEVELS[level]

	-- Headline
	local headline
	if level == 0 then
		headline = "QUIET DAY - NO ORGANIZED SEVERE THREAT"
	else
		headline = info.name .. " RISK OF SEVERE STORMS"
		if tornado >= 5 then
			headline ..= " - TORNADOES POSSIBLE"
		end
	end

	local sections = {}

	-- Synopsis: the flow and the boundaries
	local wind = GlobalWind.describe()
	local flow = COMPASS[math.floor(wind.bearing / 45 + 0.5) % 8 + 1]
	local synopsis = {
		string.format(
			"Steering winds are carrying storms toward the %s at about %d mph, %s.",
			flow,
			math.floor(wind.mph + 0.5),
			if math.abs(wind.shift) < 0.5 then "holding steady" else string.format("%s about %d degrees per minute", if wind.shift > 0 then "veering" else "backing", math.floor(math.abs(wind.shift) + 0.5))
		),
	}
	local anyFront = false
	for _, f in Fronts.list() do
		if f.fade > 0.3 then
			anyFront = true
			table.insert(synopsis, frontLine(f))
		end
	end
	if not anyFront then
		table.insert(synopsis, "No fronts or drylines are active, so any storms will have to form on their own over heated ground.")
	end
	table.insert(sections, { t = "SYNOPSIS", b = table.concat(synopsis, "\n\n") })

	-- The air mass
	local air = {}
	if st.maxCape < 100 then
		table.insert(air, "The air is stable. There is almost no instability anywhere on the map.")
	else
		local c = st.capeCell
		table.insert(air, string.format("The most unstable air is over %s, with MUCAPE near %d J/kg.", place(c.x, c.z), math.floor(st.maxCape / 50 + 0.5) * 50))
		if shearN > 0 then
			local shear = shearSum / shearN
			table.insert(air, string.format("Where there is instability, 0-6 km shear averages about %d kt, which is %s.", math.floor(shear + 0.5), if shear >= 40 then "strong enough for long-lived supercells" elseif shear >= 28 then "enough to organize storms" else "weak, so storms will be disorganized"))
		end
		if cinN > 0 then
			local cin = cinSum / cinN
			table.insert(air, if cin > 100 then "A strong cap is in place, so storms will struggle to start away from a front or dryline." elseif cin < 40 then "The cap is weak, so storms can start almost anywhere." else "A moderate cap holds most storms back.")
		end
		if lclN > 0 and lclSum / lclN < 1100 then
			table.insert(air, "Cloud bases are low, which favors tornadoes.")
		end
	end
	table.insert(sections, { t = "THE AIR MASS", b = table.concat(air, " ") })
	local watchLines = {}
	for _, w in Watches.list() do
		table.insert(watchLines, string.format("%s over %s, %d min left.", w.name, place((w.x1 + w.x2) / 2, (w.z1 + w.z2) / 2), math.max(math.ceil(w.left / 60), 1)))
	end
	table.insert(sections, { t = "WATCHES", b = if #watchLines > 0 then table.concat(watchLines, "\n\n") else "No watches are in effect." })

	-- Severe threat
	local threat
	if level == 0 then
		threat = "No organized severe weather is expected. Ordinary showers and a lone thunderstorm are still possible."
	else
		local zones = sectors(2)
		threat = string.format("The highest risk is %s", info.name)
		local highZones = sectors(level)
		threat ..= string.format(", over %s.", if #highZones > 0 then join(highZones) .. " parts of the map" else "the map")
		if #zones > 0 and level > 2 then
			threat ..= " A SLIGHT risk or higher covers the " .. join(zones) .. " parts."
		end
		threat ..= string.format(
			"\n\nTornado chance: %s.  Damaging hail or wind: %s.",
			Outlook.percentText(tornado),
			Outlook.percentText(st.hailWind)
		)
		if st.maxStp >= 4 then
			threat ..= " Violent tornadoes cannot be ruled out."
		end
	end
	table.insert(sections, { t = "SEVERE THREAT", b = threat })

	-- Storms right now
	local lines = {}
	for _, s in Storm.storms do
		if #lines >= 6 then
			break
		end
		if s.intensity > 0.2 then
			local kind = TYPES[s.kind]
			local line = string.format(
				"%s over %s, moving %s%s.",
				kind.name,
				place(s.center.X, s.center.Z),
				compass(s.direction.X, s.direction.Z),
				if s.phase == "forming" then " and still building" elseif s.phase == "fading" then " and weakening" else ""
			)
			if s.tornadoStrength > 0 then
				line ..= " A TORNADO IS ON THE GROUND."
			elseif s.rotation > 0.55 then
				line ..= " Radar shows strong rotation."
			end
			table.insert(lines, line)
		end
	end
	table.insert(sections, { t = "ACTIVE STORMS", b = if #lines > 0 then table.concat(lines, "\n\n") else "No storms are active right now." })

	-- Trends
	local nowSpeed, laterSpeed = GlobalWind.speed() * 2.23694, GlobalWind.speed(GlobalWind.now() + 600) * 2.23694
	local nowVeer, laterVeer = GlobalWind.veer(), GlobalWind.veer(GlobalWind.now() + 600)
	local trend = string.format(
		"Over the next ten minutes the steering flow should %s (about %d mph to %d mph) and the winds should %s with height.",
		if laterSpeed > nowSpeed + 2 then "strengthen" elseif laterSpeed < nowSpeed - 2 then "weaken" else "hold steady",
		math.floor(nowSpeed + 0.5),
		math.floor(laterSpeed + 0.5),
		if laterVeer > nowVeer + 4 then "turn more" elseif laterVeer < nowVeer - 4 then "turn less" else "keep their turn"
	)
	if laterSpeed > nowSpeed + 2 or laterVeer > nowVeer + 4 then
		trend ..= " That means more shear and helicity, so tornado chances should rise."
	elseif laterSpeed < nowSpeed - 2 or laterVeer < nowVeer - 4 then
		trend ..= " That means less shear, so storms should become less organized."
	end
	table.insert(sections, { t = "TRENDS", b = trend })

	-- Notes for chasers
	local notes
	if level >= 3 then
		notes = "Plan an escape route before you commit. In this air a supercell can drop a strong tornado quickly, so stay on the inflow side and watch the wall cloud and the radar rotation. Press F to run a forecast sounding in the inflow before you move in."
	elseif level >= 1 then
		notes = "Storms that form on a boundary are your best bet. Check the front and dryline positions on the minimap, and launch a balloon ahead of the storm to see what it will be feeding on."
	else
		notes = "A good day to survey sites, or to launch balloons and build up sonde parts for later."
	end
	table.insert(sections, { t = "CHASER NOTES", b = notes })

	return {
		issued = "ISSUED " .. clockText() .. " GAME TIME",
		headline = headline,
		risk = { level = level, tor = tornado, hw = st.hailWind },
		sections = sections,
	}, st
end

local function publishGrid()
	local values = table.create(N * N, 0)
	for i = 1, N * N do
		local c = cells[i]
		values[i] = if c then math.floor(c.idx * 10 + 0.5) else 0
	end
	ReplicatedStorage:SetAttribute("OutlookGrid", HttpService:JSONEncode({ n = N, e = E, v = clockText(), i = values }))
end

local function publishDiscussion()
	local ok, doc, st = pcall(build)
	if not ok then
		warn("[Convective] " .. tostring(doc))
		return
	end
	ReplicatedStorage:SetAttribute("ForecastDiscussion", HttpService:JSONEncode(doc))
	return st
end

function Convective.start()
	Watches.start()
	Verify.start()
	task.spawn(function()
		while true do
			for a = 1, N do
				for b = 1, N do
					task.wait(CELL_EVERY)
					local ok, err = pcall(computeCell, a, b)
					if not ok then
						warn("[Convective] " .. tostring(err))
					end
				end
			end

			ready = true
			publishGrid()
			local st = publishDiscussion()
			if st then
				print(string.format(
					"[Convective] outlook updated: none %d, marginal %d, slight %d, enhanced %d, moderate %d, high %d | max MUCAPE %d, max STP %.1f",
					st.counts[0], st.counts[1], st.counts[2], st.counts[3], st.counts[4], st.counts[5], st.maxCape, st.maxStp
				))

				local ok, err = pcall(function()
					Watches.update(cells, N, STEP)
					Verify.snapshot(cells, N, E)
				end)
				if not ok then
					warn("[Convective] watches: " .. tostring(err))
				end

			end

			local waited = 0
			while waited < PASS_PAUSE do
				task.wait(REFRESH_EVERY)
				waited += REFRESH_EVERY
				publishDiscussion()
			end
		end
	end)
end

return Convective