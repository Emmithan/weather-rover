local StormInfo = require(script.Parent.StormInfo)

local Detection = {}

-- What the scan has found, by storm id: { meso = {...} or nil, tvs = {...} or nil }
--   meso: { x, z, vrot, rank (1 to 3), diameter }    tvs: { x, z, vrot }
Detection.byStorm = {}
Detection.RANK_SHORT = { "WEAK", "MOD", "STRONG" }

local TYPES = StormInfo.TYPES

-- Scanning
local COARSE_MIN_SPACING = 30 -- studs between points in the first, wide scan
local COARSE_MAX_CELLS = 30 -- most points per side in that scan (big storms use a wider spacing instead)
local COARSE_SEEK = 12 -- a rotation of at least this many mph is worth a closer look
local FINE_SPACING = 8 -- studs between points in the close-up scan
local TVS_BASELINE = 16 -- the TVS test measures rotation across this distance (a multiple of FINE_SPACING)
local REPORT_BASELINES = { 16, 24, 32, 40, 48 } -- a found TVS is then measured across these, and the best reading is reported
local SCAN_EVERY = 0.35 -- seconds between one storm's scan finishing and the next storm's starting
local MIN_INTENSITY = 0.25 -- weaker storms aren't scanned
local KEEP_MISSES = 2 -- a detection survives this many scans without being found again
local BUDGET = 0.0015 -- seconds of scanning per frame

-- What counts as what: rotational velocity in mph
local MESO_MIN = 22 -- a mesocyclone (weak)
local MESO_MODERATE = 36
local MESO_STRONG = 48
local TVS_MIN = 50 -- a tornadic vortex signature (a real tornado, with its loft of debris, is well above this)

local frameStart = 0

-- Pauses the scan when this frame's time budget is used up (it carries on next frame)
local function checkpoint()
	if os.clock() - frameStart > BUDGET then
		coroutine.yield()
	end
end

local function rankOf(vrot: number): number
	if vrot >= MESO_STRONG then
		return 3
	elseif vrot >= MESO_MODERATE then
		return 2
	end
	return 1
end

local function windAt(s, x: number, z: number): Vector3
	return StormInfo.rotationWindAt(Vector3.new(x, 0, z), s)
end

-- Rotational velocity at a spot, measured across a baseline. It's half the jump between the wind
-- on one side and the other: (change of the southward wind east to west, minus change of the eastward wind south to north) / 4.
local function rotationAt(s, x: number, z: number, baseline: number): number
	local dW = windAt(s, x + baseline, z).Z - windAt(s, x - baseline, z).Z
	local dU = windAt(s, x, z + baseline).X - windAt(s, x, z - baseline).X
	return (dW - dU) / 4
end

-- Scans one storm. Returns its mesocyclone (or nil) and its tornadic vortex signature (or nil).
local function scanStorm(s)
	-- Pass 1: a wide, coarse look over the whole storm
	local reach = s.radius * math.max(s.stretch, 1) * 1.05
	local spacing = math.max(COARSE_MIN_SPACING, 2 * reach / COARSE_MAX_CELLS)
	local cells = math.ceil(reach / spacing)
	local n = cells * 2 + 1
	local cx, cz = s.center.X, s.center.Z

	local U, W = table.create(n * n, 0), table.create(n * n, 0)
	for a = 0, n - 1 do
		for b = 0, n - 1 do
			local wind = windAt(s, cx + (a - cells) * spacing, cz + (b - cells) * spacing)
			U[a * n + b + 1] = wind.X
			W[a * n + b + 1] = wind.Z
		end
		checkpoint()
	end

	local V = table.create(n * n, 0)
	for a = 1, n - 2 do
		for b = 1, n - 2 do
			local dW = W[(a + 1) * n + b + 1] - W[(a - 1) * n + b + 1]
			local dU = U[a * n + b + 2] - U[a * n + b]
			V[a * n + b + 1] = (dW - dU) / 4
		end
	end

	-- The spots where rotation peaks
	local candidates = {}
	for a = 2, n - 3 do
		for b = 2, n - 3 do
			local v = V[a * n + b + 1]
			if v >= COARSE_SEEK then
				local peak = true
				for da = -1, 1 do
					for db = -1, 1 do
						if (da ~= 0 or db ~= 0) and V[(a + da) * n + b + db + 1] > v then
							peak = false
						end
					end
				end
				if peak then
					table.insert(candidates, { x = cx + (a - cells) * spacing, z = cz + (b - cells) * spacing, v = v })
				end
			end
		end
	end
	checkpoint()

	table.sort(candidates, function(p, q)
		return p.v > q.v
	end)

	-- Keep the two strongest that aren't on top of each other
	local picked = {}
	for _, c in candidates do
		local apart = true
		for _, p in picked do
			if (c.x - p.x) ^ 2 + (c.z - p.z) ^ 2 < (2 * spacing) ^ 2 then
				apart = false
				break
			end
		end
		if apart then
			table.insert(picked, c)
			if #picked == 2 then
				break
			end
		end
	end
	if #picked == 0 then
		return nil, nil
	end

	-- The strongest broad rotation is the mesocyclone
	local meso = nil
	local best = picked[1]
	if best.v >= MESO_MIN then
		meso = { x = best.x, z = best.z, vrot = best.v, rank = rankOf(best.v), diameter = spacing * 2 }
	end

	-- Pass 2: look closely around each strong spot for a tight, fast vortex
	local half = FINE_SPACING * math.ceil(math.clamp(spacing * 1.3, 56, 80) / FINE_SPACING)
	local m = half / FINE_SPACING
	local fn = m * 2 + 1
	local step = TVS_BASELINE / FINE_SPACING
	local tvs = nil

	for _, c in picked do
		local FU, FW = table.create(fn * fn, 0), table.create(fn * fn, 0)
		for a = 0, fn - 1 do
			for b = 0, fn - 1 do
				local wind = windAt(s, c.x + (a - m) * FINE_SPACING, c.z + (b - m) * FINE_SPACING)
				FU[a * fn + b + 1] = wind.X
				FW[a * fn + b + 1] = wind.Z
			end
			checkpoint()
		end

		for a = step, fn - 1 - step do
			for b = step, fn - 1 - step do
				local dW = FW[(a + step) * fn + b + 1] - FW[(a - step) * fn + b + 1]
				local dU = FU[a * fn + (b + step) + 1] - FU[a * fn + (b - step) + 1]
				local v = (dW - dU) / 4
				if v >= TVS_MIN and (not tvs or v > tvs.vrot) then
					tvs = { x = c.x + (a - m) * FINE_SPACING, z = c.z + (b - m) * FINE_SPACING, vrot = v }
				end
			end
		end
	end

	-- A big tornado's peak winds are further from its middle, so measure the one we found across a few baselines
	if tvs then
		local strongest = tvs.vrot
		for _, baseline in REPORT_BASELINES do
			strongest = math.max(strongest, rotationAt(s, tvs.x, tvs.z, baseline))
		end
		tvs.vrot = strongest
	end

	return meso, tvs
end

-- A detection that wasn't found this time survives a couple of scans, so markers don't flicker
local function merge(old, new)
	if new then
		new.lost = 0
		return new
	end
	if old then
		old.lost += 1
		if old.lost > KEEP_MISSES then
			return nil
		end
		return old
	end
	return nil
end

local function finish(id: number, meso, tvs)
	local record = Detection.byStorm[id] or {}
	record.meso = merge(record.meso, meso)
	record.tvs = merge(record.tvs, tvs)

	if record.meso or record.tvs then
		Detection.byStorm[id] = record
	else
		Detection.byStorm[id] = nil
	end
end

local job = nil -- the scan in progress: { co, id, storm }
local timer = 0
local cursor = 0

-- Call this every frame. It scans one storm at a time, a little each frame.
function Detection.update(dt: number)
	if not job then
		timer += dt
		if timer < SCAN_EVERY then
			return
		end
		timer = 0

		-- Which storms need watching? Severe ones that are strong enough. Anything else loses its markers.
		local severe, active = {}, {}
		for _, s in StormInfo.list() do
			if TYPES[s.kind].severe and s.intensity >= MIN_INTENSITY then
				table.insert(severe, s)
				active[s.id] = true
			end
		end
		for id in Detection.byStorm do
			if not active[id] then
				Detection.byStorm[id] = nil
			end
		end
		if #severe == 0 then
			return
		end

		cursor = cursor % #severe + 1
		local s = severe[cursor]
		job = { co = coroutine.create(scanStorm), id = s.id, storm = s }
	end

	frameStart = os.clock()
	local ok, meso, tvs = coroutine.resume(job.co, job.storm)
	if not ok then
		warn("[Detection] " .. tostring(meso))
		job = nil
	elseif coroutine.status(job.co) == "dead" then
		finish(job.id, meso, tvs)
		job = nil
	end
end

-- Rotation measured right at a storm's known rotation center, the same reading the TVS marker reports.
-- (The warning system on the server uses this, since it doesn't run the scan.)
function Detection.rotationNear(s): number
	local pos = s.rotPos
	if not pos or math.max(s.tornadoStrength or 0, s.rotation or 0) < 0.05 then
		return 0
	end

	local strongest = 0
	for _, baseline in REPORT_BASELINES do
		strongest = math.max(strongest, rotationAt(s, pos.X, pos.Z, baseline))
	end
	return strongest
end

return Detection