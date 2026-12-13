local HttpService = game:GetService("HttpService")
local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Climate = require(script.Parent.Climate)
local Fronts = require(script.Parent.Fronts)
local StormInfo = require(script.Parent.StormInfo)

local Sky = {}

Sky.GENERA = { "cirrus", "cirrostratus", "altocumulus", "altostratus", "stratus", "stratocumulus", "humilis", "congestus", "towering" }

-- What each cloud says about the weather. tone: fair (green), change (yellow), watch (orange), danger (red)
Sky.GUIDE = {
	humilis = { name = "CUMULUS HUMILIS", tone = "fair", text = "Small, flat-based puffs. Fair weather and stable air." },
	congestus = { name = "CUMULUS CONGESTUS", tone = "watch", text = "Heaped, cauliflower tops. The air is turning unstable, so showers are possible." },
	towering = { name = "TOWERING CUMULUS", tone = "danger", text = "Tall columns with flat caps. Storms are developing nearby. Check the radar." },
	cirrus = { name = "CIRRUS", tone = "change", text = "High, wispy streaks. A change in the weather is coming within an hour or two." },
	cirrostratus = { name = "CIRROSTRATUS", tone = "change", text = "A thin, milky veil. A front is approaching, and rain is likely within hours." },
	altocumulus = { name = "ALTOCUMULUS", tone = "watch", text = "Rows of mid-level puffs. The air aloft is unsettled, and thunderstorms can follow." },
	altostratus = { name = "ALTOSTRATUS", tone = "watch", text = "A dull gray sheet that dims the sun. Steady rain is likely soon." },
	stratus = { name = "STRATUS", tone = "fair", text = "A low gray blanket. Fog or drizzle, but nothing severe." },
	stratocumulus = { name = "STRATOCUMULUS", tone = "fair", text = "A lumpy gray layer. Cool and dry, though overcast." },
}

-- How much each cloud counts when picking the one to name (towering cumulus is the one you most want noticed)
local PRIORITY = {
	towering = 1.35, congestus = 1.05, altostratus = 1.2, cirrostratus = 1.1, altocumulus = 0.9,
	cirrus = 0.8, stratus = 0.9, stratocumulus = 0.7, humilis = 0.85,
}

local function smooth(t: number): number
	t = math.clamp(t, 0, 1)
	return t * t * (3 - 2 * t)
end

local function bell(value: number, center: number, width: number): number
	return math.exp(-((value - center) / width) ^ 2)
end

local function bump(clock: number, center: number, halfWidth: number): number
	local d = math.abs((clock - center + 12) % 24 - 12)
	return smooth(1 - d / halfWidth)
end

-- The convective outlook the server publishes, used as the day's instability (0 = stable, 5 = dangerous)
local grid = { raw = nil, n = 0, e = 0, v = {} }

local function readGrid()
	local raw = ReplicatedStorage:GetAttribute("OutlookGrid")
	if raw == grid.raw then
		return
	end
	grid.raw, grid.n = raw, 0
	if type(raw) == "string" and raw ~= "" then
		local ok, data = pcall(function()
			return HttpService:JSONDecode(raw)
		end)
		if ok and type(data) == "table" and type(data.i) == "table" and type(data.n) == "number" then
			grid.n, grid.e, grid.v = data.n, data.e, data.i
		end
	end
end

local function outlookAt(x: number, z: number): number?
	readGrid()
	local n = grid.n
	if n < 2 then
		return nil
	end
	local step = 2 * grid.e / (n - 1)
	local fa = math.clamp((x + grid.e) / step, 0, n - 1.001)
	local fb = math.clamp((z + grid.e) / step, 0, n - 1.001)
	local a, b = math.floor(fa), math.floor(fb)
	local u, v = fa - a, fb - b
	local function at(i: number, j: number): number
		return (grid.v[i * n + j + 1] or 0) / 10
	end
	return (at(a, b) * (1 - u) + at(a + 1, b) * u) * (1 - v) + (at(a, b + 1) * (1 - u) + at(a + 1, b + 1) * u) * v
end

-- How much of each kind of cloud the sky should hold over a spot (0 to 1 each)
function Sky.regimeAt(x: number, z: number, t: number, clock: number)
	local sun = math.clamp(math.sin((clock - 6) / 12 * math.pi), 0, 1)
	local heat = 0.3 + 0.7 * sun ^ 0.6
	local _, biome = Climate.ground(x, z)
	local info = Climate.INFO[biome]
	local humid = if info then info.humid else 0.2

	-- Slow weather moods: cloudier or clearer days, and moister or drier air
	local mood = math.clamp(math.noise(x / 3200 + 0.4, z / 3200 + 0.9, t * 0.0004 + 3.3) * 1.6, -1, 1)
	local mood2 = math.clamp(math.noise(x / 1800 + 7.1, z / 1800 + 2.3, t * 0.0007 + 8.8) * 1.6, -1, 1)

	local fr = Fronts.effects(x, z)
	local idx = outlookAt(x, z)
	local instab = if idx then math.clamp(idx / 3.5, 0, 1) else math.clamp(0.3 + 0.45 * mood2, 0, 1)
	instab = math.clamp(instab + fr.instab * 1.2, 0, 1)
	local moist = math.clamp(0.4 + 0.5 * humid + 0.3 * mood2 + fr.moist, 0, 1)

	local r = {
		cirrus = math.clamp(0.12 + 0.3 * mood, 0, 1),
		cirrostratus = 0,
		altocumulus = math.clamp(0.06 + 0.3 * mood2, 0, 1),
		altostratus = 0,
		stratus = humid * bump(clock, 6.5, 3.5) * 0.9 + humid * 0.2 * math.max(-mood2, 0),
		stratocumulus = math.clamp((0.05 + 0.45 * math.max(mood, 0)) * (1 - 0.5 * sun) * (1 - 0.6 * instab) + 0.15 * moist * math.max(mood, 0), 0, 1),
		humilis = sun * math.clamp(1.2 - 1.8 * instab, 0, 1) * (0.25 + 0.75 * moist) * (0.7 + 0.3 * mood),
		congestus = heat * bell(instab, 0.45, 0.28) * moist,
		towering = heat * smooth((instab - 0.55) / 0.3) * (0.4 + 0.6 * moist),
	}

	-- Fronts: the classic sequence ahead of a cold front, and a line of towers along it
	for _, f in Fronts.list() do
		if f.fade > 0.2 then
			local s = Fronts.signed(f, x, z) -- positive means the front hasn't reached you yet
			local w = f.fade * f.strength
			local conv = math.exp(-((s - 60) / 220) ^ 2)
			if f.kind == "cold" then
				if s > 0 then
					r.cirrus += w * smooth(1 - s / 2800)
					r.cirrostratus += w * smooth(1 - s / 1900) * 0.9
					r.altostratus += w * smooth(1 - s / 1100) * 0.85
					r.altocumulus += w * bell(s, 700, 450) * 0.8
				else
					r.stratocumulus += w * smooth(-s / 300) * 0.7 * (1 - smooth((-s - 1800) / 1200))
					r.humilis += w * smooth(-s / 500) * sun * 0.3
					r.cirrus *= 1 - 0.6 * w * smooth(-s / 400)
				end
				r.towering += w * conv * (0.35 + 0.65 * instab)
				r.congestus += w * bell(s, 250, 300) * 0.6
			else
				if s < 0 then
					-- The dry side of a dryline is clear
					local dry = w * smooth(-s / 220) * 0.7
					r.humilis *= 1 - dry
					r.congestus *= 1 - dry
					r.stratus *= 1 - dry
					r.stratocumulus *= 1 - dry
				end
				r.towering += w * conv * instab * 0.8
				r.congestus += w * conv * 0.7
			end
		end
	end

	-- Storms: anvil cirrus streams downwind, towers ring the ones that are building, and nothing small grows underneath
	local pos = Vector3.new(x, 0, z)
	local under = 0
	for _, s in StormInfo.list() do
		if s.intensity > 0.12 then
			local info2 = StormInfo.TYPES[s.kind]
			local dx, dz = x - s.center.X, z - s.center.Z
			local fx, fz = s.direction.X, s.direction.Z
			local along = dx * fx + dz * fz
			local cross = -dx * fz + dz * fx

			if info2.severe and along > 0 and along < 3600 then
				local spread = s.radius * (1.2 + along / 2500)
				local band = s.intensity * math.exp(-(cross / spread) ^ 2)
				r.cirrus += band * smooth(1 - along / 3600) * 1.1
				r.cirrostratus += band * smooth(1 - along / 2400) * 0.5
			end

			local inside = StormInfo.intensityAt(pos, s)
			under = math.max(under, inside)

			local edge = StormInfo.edgeDistance(pos, s)
			if edge > 0 and edge < 1600 then
				if info2.severe then
					local forming = if s.phase == "forming" then 1 else 0.55
					r.towering += s.intensity * forming * bell(edge, 520, 360)
					r.congestus += s.intensity * bell(edge, 900, 450) * 0.7
					r.altostratus += s.intensity * bell(edge, 250, 300) * 0.6
				else
					r.altostratus += s.intensity * bell(edge, 200, 350) * 0.7
					r.stratocumulus += s.intensity * bell(edge, 500, 450) * 0.5
				end
			end
		end
	end
	local clearUnder = 1 - math.clamp(under * 1.6, 0, 1)
	for _, key in { "humilis", "congestus", "towering", "stratocumulus", "altocumulus", "stratus" } do
		r[key] *= clearUnder
	end

	for _, key in Sky.GENERA do
		r[key] = math.clamp(r[key], 0, 1)
	end
	return r
end

-- The cloud type that stands out most in a regime (nil under clear skies)
function Sky.dominant(r): string?
	local best, score = nil, 0.28
	for key, weight in PRIORITY do
		local s = (r[key] or 0) * weight
		if s > score then
			best, score = key, s
		end
	end
	return best
end

return Sky