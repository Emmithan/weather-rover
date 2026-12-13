local HttpService = game:GetService("HttpService")
local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Outlook = require(ReplicatedStorage.Shared.Outlook)
local StormInfo = require(ReplicatedStorage.Shared.StormInfo)
local Storm = require(script.Parent.Storm)

local Verify = {}

local TYPES = StormInfo.TYPES
local KEEP = 12 -- days of history kept
local SEVERE_EVERY = 90 -- seconds between severe-storm events from one storm
local NEAR = 2.5 -- an elevated cell with an event within this many cells isn't a false alarm

local grid = nil -- { n, e, step }
local dayMax = {} -- the highest risk level each cell had during the day
local events = {}
local history = {}
local day = 0

function Verify.snapshot(cells, n: number, e: number)
	grid = { n = n, e = e, step = 2 * e / (n - 1) }
	for i = 1, n * n do
		local c = cells[i]
		if c then
			dayMax[i] = math.max(dayMax[i] or 0, c.level)
		end
	end
end

local function cellOf(x: number, z: number): number?
	if not grid then
		return nil
	end
	local a = math.clamp(math.floor((x + grid.e) / grid.step + 0.5), 0, grid.n - 1)
	local b = math.clamp(math.floor((z + grid.e) / grid.step + 0.5), 0, grid.n - 1)
	return a * grid.n + b + 1
end

local function grade(score: number): string
	return if score >= 90 then "A" elseif score >= 78 then "B" elseif score >= 65 then "C" elseif score >= 50 then "D" else "F"
end

local function closeDay()
	day += 1
	local hits, tors, maxEF = 0, 0, -1
	for _, ev in events do
		local ok = if ev.tor then ev.level >= 2 else ev.level >= 1
		hits += if ok then 1 else 0
		if ev.tor then
			tors += 1
			maxEF = math.max(maxEF, ev.ef)
		end
	end

	-- Elevated areas (SLIGHT or higher) where nothing happened nearby are false alarms
	local elevated, false_ = 0, 0
	if grid then
		for i, level in dayMax do
			if level >= 3 then
				elevated += 1
				local a, b = (i - 1) // grid.n, (i - 1) % grid.n
				local hit = false
				for _, ev in events do
					local ea, eb = (cellOf(ev.x, ev.z) - 1) // grid.n, (cellOf(ev.x, ev.z) - 1) % grid.n
					if (ea - a) ^ 2 + (eb - b) ^ 2 <= NEAR * NEAR then
						hit = true
						break
					end
				end
				if not hit then
					false_ += 1
				end
			end
		end
	end

	local pod = if #events > 0 then hits / #events else 1
	local far = if elevated > 0 then false_ / elevated else 0
	local score = math.floor(100 * (0.7 * pod + 0.3 * (1 - far)) + 0.5)
	if #events == 0 and elevated == 0 then
		score = 100
	end

	table.insert(history, {
		day = day,
		score = score,
		grade = grade(score),
		events = #events,
		tornadoes = tors,
		maxEF = if maxEF >= 0 then maxEF else nil,
		pod = math.floor(pod * 100 + 0.5),
		far = math.floor(far * 100 + 0.5),
		elevated = elevated,
	})
	while #history > KEEP do
		table.remove(history, 1)
	end
	ReplicatedStorage:SetAttribute("ForecastVerification", HttpService:JSONEncode(history))
	print(string.format("[Verify] day %d: score %d (%s), %d events, hit rate %d%%, false alarms %d%%", day, score, grade(score), #events, pod * 100, far * 100))

	table.clear(events)
	table.clear(dayMax)
end

function Verify.start()
	ReplicatedStorage:SetAttribute("ForecastVerification", "[]")

	task.spawn(function()
		local previous = Lighting.ClockTime
		while true do
			task.wait(2)
			local now = Lighting.ClockTime

			for _, s in Storm.storms do
				local info = TYPES[s.kind]
				local c = cellOf(s.center.X, s.center.Z)
				if c then
					if s.tornadoStrength > 0.5 and not s.vTor then
						s.vTor = true
						local t = cellOf(s.rotPos.X, s.rotPos.Z) or c
						table.insert(events, { tor = true, ef = s.ef or 0, x = s.rotPos.X, z = s.rotPos.Z, level = math.max(dayMax[t] or 0, 0) })
					elseif info.severe and s.phase == "active" and os.clock() >= (s.vNext or 0) then
						s.vNext = os.clock() + SEVERE_EVERY
						table.insert(events, { tor = false, x = s.center.X, z = s.center.Z, level = dayMax[c] or 0 })
					end
				end
			end

			if previous < 6 and now >= 6 then -- the day rolls over at 6:00
				local ok, err = pcall(closeDay)
				if not ok then
					warn("[Verify] " .. tostring(err))
				end
			end
			previous = now
		end
	end)
end

return Verify