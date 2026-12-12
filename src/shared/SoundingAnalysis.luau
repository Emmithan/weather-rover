local Atmosphere = require(script.Parent.Atmosphere)

local Analysis = {}

local M_PER_STUD = Atmosphere.M_PER_STUD
local G, KAPPA = Atmosphere.G, Atmosphere.KAPPA
local MS_PER_MPH = 0.44704

Analysis.KT = 1.943844 -- knots in one meter per second

-- Linear interpolation of ys at x (xs must be increasing)
local function interp(xs, ys, x: number): number
	local n = #xs
	if x <= xs[1] then
		return ys[1]
	elseif x >= xs[n] then
		return ys[n]
	end
	for i = 1, n - 1 do
		if x <= xs[i + 1] then
			local span = xs[i + 1] - xs[i]
			local f = if span > 0 then (x - xs[i]) / span else 0
			return ys[i] + (ys[i + 1] - ys[i]) * f
		end
	end
	return ys[n]
end
Analysis.interp = interp

-- The value of ys at a pressure (hPa), interpolated in ln p (nil outside the sounding)
local function atPressure(a, ys, pr: number): number?
	local p = a.p
	if pr > p[1] or pr < p[a.n] then
		return nil
	end
	for i = 1, a.n - 1 do
		if pr >= p[i + 1] then
			local d = math.log(p[i] / p[i + 1])
			local f = if d > 0 then math.log(p[i] / pr) / d else 0
			return ys[i] + (ys[i + 1] - ys[i]) * f
		end
	end
	return ys[a.n]
end

-- The height where a list first falls through a level (the surface, if it starts below it)
local function crossing(a, values, level: number): number?
	if values[1] <= level then
		return a.hm[1]
	end
	for i = 1, a.n - 1 do
		local v1, v2 = values[i] - level, values[i + 1] - level
		if v1 > 0 and v2 <= 0 then
			return a.hm[i] + (a.hm[i + 1] - a.hm[i]) * v1 / (v1 - v2)
		end
	end
	return nil
end

-- Positive and negative area under a straight line from b1 to b2 over a depth d
local function area(b1: number, b2: number, d: number): (number, number)
	if b1 >= 0 and b2 >= 0 then
		return 0.5 * (b1 + b2) * d, 0
	elseif b1 <= 0 and b2 <= 0 then
		return 0, 0.5 * (b1 + b2) * d
	end
	local f = b1 / (b1 - b2)
	if b1 > 0 then
		return 0.5 * b1 * f * d, 0.5 * b2 * (1 - f) * d
	end
	return 0.5 * b2 * (1 - f) * d, 0.5 * b1 * f * d
end

-- Lifts a parcel from level `start` and works out its buoyancy all the way up
local function lift(a, start: number, t0: number, td0: number, p0: number)
	local n = a.n
	local lclP, lclT = Atmosphere.lcl(t0, td0, p0)
	lclP = math.min(lclP, p0)
	local r0 = Atmosphere.mixingRatio(p0, td0)

	local trace, buoy = {}, {}
	local res = {
		start = start,
		lclP = lclP,
		lclH = atPressure(a, a.hm, lclP),
		cape = 0,
		cinh = 0, -- kept positive here
		trace = trace, -- the parcel's temperature at each level
		buoy = buoy, -- and how buoyant it is there (m/s^2)
	}

	local phase = 0 -- 0 looking for the LFC, 1 between the LFC and the EL, 2 past the EL
	local mP, mT = nil, nil
	local prevB, prevZ = nil, nil

	for i = start, n do
		local p = a.p[i]
		local tp, tvp
		if p >= lclP - 0.001 then
			tp = (t0 + 273.15) * (p / p0) ^ KAPPA - 273.15 -- rising dry
			tvp = Atmosphere.virtual(tp, r0)
		else
			if not mP then
				mP, mT = lclP, lclT
			end
			tp = mT + Atmosphere.moistStep(mT, mP, p) -- rising saturated
			mP, mT = p, tp
			tvp = Atmosphere.virtual(tp, Atmosphere.mixingRatio(p, tp))
		end

		local z = a.hm[i]
		local b = G * (tvp - a.tv[i]) / a.tv[i]
		trace[i], buoy[i] = tp, b

		if prevB == nil then
			if b > 0 and p <= lclP + 0.001 then
				phase, res.lfcH, res.lfcIdx = 1, math.max(z, res.lclH or z), i
			end
		else
			local dz = z - prevZ
			local pos, neg = area(prevB, b, dz)
			if phase == 0 then
				res.cinh -= neg
				if b > 0 and p <= lclP then
					local crossZ = if prevB < 0 then prevZ + dz * prevB / (prevB - b) else prevZ
					phase, res.lfcH, res.lfcIdx = 1, math.max(crossZ, res.lclH or crossZ), i
					res.cape += pos
				end
			elseif phase == 1 then
				res.cape += pos
				if b <= 0 then
					res.elH = prevZ + dz * prevB / (prevB - b)
					res.elIdx = i
					phase = 2
				end
			end
		end
		prevB, prevZ = b, z
	end

	if phase == 0 then
		res.cape, res.cinh = 0, 0 -- the parcel never reaches free convection
	elseif phase == 1 then
		res.elH, res.elIdx, res.elOpen = a.hm[n], n, true -- still rising at the top of the sounding
	end

	-- Lifted index: how much colder the surroundings are than the parcel at 500 hPa (positive = stable)
	local envT500 = atPressure(a, a.t, 500)
	if envT500 then
		for i = start, n - 1 do
			if a.p[i] >= 500 and a.p[i + 1] <= 500 then
				local d = math.log(a.p[i] / a.p[i + 1])
				local f = if d > 0 then math.log(a.p[i] / 500) / d else 0
				res.li = envT500 - (trace[i] + (trace[i + 1] - trace[i]) * f)
				break
			end
		end
	end
	return res
end

-- Works out everything there is to know about a sounding. prof is { h (studs), t, p, w (mph), d (from), rh }.
function Analysis.run(prof)
	local n = if prof and prof.h then #prof.h else 0
	if n < 3 then
		return nil
	end

	local a = { n = n, hm = {}, p = prof.p, t = prof.t, rh = prof.rh, td = {}, tv = {}, u = {}, v = {}, wb = {} }
	for i = 1, n do
		a.hm[i] = prof.h[i] * M_PER_STUD
		local td = math.min(Atmosphere.dewpoint(prof.t[i], prof.rh[i]), prof.t[i])
		a.td[i] = td
		a.tv[i] = Atmosphere.virtual(prof.t[i], Atmosphere.mixingRatio(prof.p[i], td))
		local speed = prof.w[i] * MS_PER_MPH
		local from = math.rad(prof.d[i])
		a.u[i] = -speed * math.sin(from) -- eastward
		a.v[i] = -speed * math.cos(from) -- northward
		a.wb[i] = if a.hm[i] <= 6000 then Atmosphere.wetBulb(prof.t[i], prof.rh[i]) else prof.t[i]
	end
	local top = a.hm[n]

	-- Parcels: from the surface, a mix of the lowest 100 hPa, and the most unstable air in the lowest 300 hPa
	local sfc = lift(a, 1, a.t[1], a.td[1], a.p[1])

	local sumTheta, sumR, count = 0, 0, 0
	for i = 1, n do
		if a.p[i] < a.p[1] - 100 then
			break
		end
		sumTheta += (a.t[i] + 273.15) * (1000 / a.p[i]) ^ KAPPA
		sumR += Atmosphere.mixingRatio(a.p[i], a.td[i])
		count += 1
	end
	local mlT = (sumTheta / count) * (a.p[1] / 1000) ^ KAPPA - 273.15
	local mlTd = math.min(Atmosphere.dewpointFromMixing(sumR / count, a.p[1]), mlT)
	local ml = lift(a, 1, mlT, mlTd, a.p[1])

	local bestTe, bestI = -math.huge, 1
	for i = 1, n do
		if a.p[i] < a.p[1] - 300 then
			break
		end
		local te = Atmosphere.thetaE(a.t[i], a.td[i], a.p[i])
		if te > bestTe then
			bestTe, bestI = te, i
		end
	end
	local mu = lift(a, bestI, a.t[bestI], a.td[bestI], a.p[bestI])
	a.parcels = { sfc = sfc, ml = ml, mu = mu }

	-- Winds
	local function windAt(z: number): (number, number)
		return interp(a.hm, a.u, z), interp(a.hm, a.v, z)
	end

	local function shearTo(z: number): number?
		if top < z then
			return nil
		end
		local u0, v0 = windAt(a.hm[1])
		local u1, v1 = windAt(z)
		return math.sqrt((u1 - u0) ^ 2 + (v1 - v0) ^ 2)
	end
	a.shear1, a.shear3, a.shear6, a.shear8 = shearTo(1000), shearTo(3000), shearTo(6000), shearTo(8000)

	local function mean(z0: number, z1: number): (number, number)
		local su, sv, c = 0, 0, 0
		local z = z0
		while z <= z1 + 0.01 do
			local u, v = windAt(z)
			su, sv, c = su + u, sv + v, c + 1
			z += 100
		end
		return su / c, sv / c
	end

	-- Storm-relative helicity: how much the wind turns, as seen by a storm moving at (cx, cy)
	local function srh(z0: number, z1: number, cx: number, cy: number): number
		local sum = 0
		local pu, pv = windAt(z0)
		local z = z0 + 100
		while z <= z1 + 0.01 do
			local u, v = windAt(z)
			sum += (u - cx) * (pv - cy) - (pu - cx) * (v - cy)
			pu, pv = u, v
			z += 100
		end
		return sum
	end

	if top >= 6000 then
		-- Bunkers storm motion: the 0-6 km mean wind, pushed 7.5 m/s off to the right (or left) of the shear
		local meanU, meanV = mean(0, 6000)
		local lowU, lowV = mean(0, 500)
		local highU, highV = mean(5500, 6000)
		local sx, sy = highU - lowU, highV - lowV
		local size = math.max(math.sqrt(sx * sx + sy * sy), 0.1)
		local px, py = sy / size * 7.5, -sx / size * 7.5

		a.mean = { meanU, meanV }
		a.rm = { meanU + px, meanV + py }
		a.lm = { meanU - px, meanV - py }
		a.srh1 = srh(0, 1000, a.rm[1], a.rm[2])
		a.srh3 = srh(0, 3000, a.rm[1], a.rm[2])
	end

	-- Thermodynamics
	local pw = 0
	for i = 1, n - 1 do
		local r1 = Atmosphere.mixingRatio(a.p[i], a.td[i])
		local r2 = Atmosphere.mixingRatio(a.p[i + 1], a.td[i + 1])
		pw += 0.5 * (r1 + r2) * (a.p[i] - a.p[i + 1]) * 100 / G -- kg per square meter, which is also millimeters
	end
	a.pw = pw / 25.4 -- inches

	a.freezeH = crossing(a, a.t, 0)
	a.wbzH = crossing(a, a.wb, 0)

	local function lapse(z0: number, z1: number): number?
		if top < z1 then
			return nil
		end
		return (interp(a.hm, a.t, z0) - interp(a.hm, a.t, z1)) / ((z1 - z0) / 1000)
	end
	a.lr03, a.lr36 = lapse(0, 3000), lapse(3000, 6000)

	local function lapseP(p0: number, p1: number): number?
		local h0, h1 = atPressure(a, a.hm, p0), atPressure(a, a.hm, p1)
		local t0, t1 = atPressure(a, a.t, p0), atPressure(a, a.t, p1)
		if h0 and h1 and t0 and t1 and h1 > h0 then
			return (t0 - t1) / ((h1 - h0) / 1000)
		end
		return nil
	end
	a.lr850500, a.lr700500 = lapseP(850, 500), lapseP(700, 500)

	local function meanRH(pHigh: number, pLow: number): number?
		local s, c = 0, 0
		for i = 1, n do
			if a.p[i] <= pHigh and a.p[i] >= pLow then
				s, c = s + a.rh[i], c + 1
			end
		end
		return if c > 0 then s / c else nil
	end
	a.lowRH, a.midRH = meanRH(2000, 700), meanRH(700, 500)

	-- The dendritic growth zone (-12 to -17 C), where snow crystals grow fastest
	local base, ceiling = crossing(a, a.t, -12), crossing(a, a.t, -17)
	if base and ceiling and ceiling > base then
		local s, c = 0, 0
		for i = 1, n do
			if a.hm[i] >= base and a.hm[i] <= ceiling then
				s, c = s + a.rh[i], c + 1
			end
		end
		a.dgz = { base = base, top = ceiling, rh = if c > 0 then s / c else nil }
	end

	-- A best guess at what is falling: it needs a deep saturated layer first
	local saturated = 0
	for i = 1, n do
		if a.rh[i] >= 95 and a.hm[i] <= 6000 then
			saturated += 1
		end
	end
	a.precip = "NONE"
	if saturated >= 3 then
		local warmAloft = false
		for i = 2, n do
			if a.hm[i] <= 3000 and a.t[i] > 0.5 then
				warmAloft = true
				break
			end
		end
		if a.t[1] > 2 then
			a.precip = "RAIN"
		elseif a.t[1] > 0 then
			a.precip = "RAIN / SNOW MIX"
		elseif warmAloft then
			a.precip = "FREEZING RAIN / SLEET"
		else
			a.precip = "SNOW"
		end
	end

	-- Composite indices (the same recipes the Storm Prediction Center uses, with simple layers)
	if a.srh1 and a.srh3 and a.shear6 then
		local lcl = ml.lclH or 3000
		local lclTerm = if lcl < 1000 then 1 elseif lcl > 2000 then 0 else (2000 - lcl) / 1000
		local shearTerm = if a.shear6 < 12.5 then 0 elseif a.shear6 > 30 then 1.5 else a.shear6 / 20
		local cinTerm = if ml.cinh < 50 then 1 elseif ml.cinh > 200 then 0 else (200 - ml.cinh) / 150
		a.stp = math.max(ml.cape / 1500 * lclTerm * (a.srh1 / 150) * shearTerm * cinTerm, 0)

		local scpShear = if a.shear6 < 10 then 0 elseif a.shear6 > 20 then 1 else a.shear6 / 20
		local scpCin = if mu.cinh <= 40 then 1 else 40 / mu.cinh
		a.scp = math.max(mu.cape / 1000 * (a.srh3 / 50) * scpShear * scpCin, 0)

		a.ehi1 = ml.cape * a.srh1 / 160000
		a.ehi3 = ml.cape * a.srh3 / 160000
		a.sigsvr = ml.cape * a.shear6
	end

	a.hazard = "NONE"
	if (a.stp or 0) >= 4 then
		a.hazard = "SIGNIFICANT TORNADO"
	elseif (a.stp or 0) >= 1 then
		a.hazard = "TORNADO"
	elseif (a.scp or 0) >= 2 then
		a.hazard = "SUPERCELL"
	elseif mu.cape >= 1500 then
		a.hazard = "LARGE HAIL / WIND"
	elseif mu.cape >= 500 then
		a.hazard = "THUNDERSTORMS"
	end

	return a
end

return Analysis