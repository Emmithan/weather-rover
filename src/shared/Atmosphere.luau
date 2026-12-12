local Atmosphere = {}

-- The sounding's atmosphere is stretched: a stud is this many meters tall, so a balloon that climbs 1,200 studs
-- reaches 12 km, the top of a real sounding.
Atmosphere.M_PER_STUD = 10

Atmosphere.G = 9.80665 -- gravity (m/s^2)
Atmosphere.RD = 287.04 -- gas constant of dry air
Atmosphere.CP = 1005.7 -- heat capacity of dry air
Atmosphere.LV = 2.5e6 -- latent heat of condensation
Atmosphere.EPS = 0.622 -- ratio of the gas constants of dry air and water vapor
Atmosphere.KAPPA = Atmosphere.RD / Atmosphere.CP

local G, RD, CP, LV, EPS, KAPPA = Atmosphere.G, Atmosphere.RD, Atmosphere.CP, Atmosphere.LV, Atmosphere.EPS, Atmosphere.KAPPA

-- Saturation vapor pressure over water, in hPa (t in degrees C)
function Atmosphere.esat(t: number): number
	return 6.112 * math.exp(17.67 * t / (t + 243.5))
end

-- Dewpoint (C) from temperature (C) and relative humidity (%)
function Atmosphere.dewpoint(t: number, rh: number): number
	local e = Atmosphere.esat(t) * math.clamp(rh, 0.5, 100) / 100
	local l = math.log(e / 6.112)
	return 243.5 * l / (17.67 - l)
end

-- Relative humidity (%) from temperature and dewpoint (C)
function Atmosphere.humidity(t: number, td: number): number
	return math.clamp(100 * Atmosphere.esat(td) / Atmosphere.esat(t), 0, 100)
end

-- Water vapor mixing ratio (kg/kg) at a pressure (hPa) and dewpoint (C)
function Atmosphere.mixingRatio(p: number, td: number): number
	local e = Atmosphere.esat(td)
	return EPS * e / math.max(p - e, 1)
end

-- The dewpoint (C) of air with a given mixing ratio (kg/kg) at a pressure (hPa)
function Atmosphere.dewpointFromMixing(r: number, p: number): number
	local e = math.max(r * p / (EPS + r), 0.0001)
	local l = math.log(e / 6.112)
	return 243.5 * l / (17.67 - l)
end

-- Virtual temperature in kelvin (moist air is a little lighter than dry air)
function Atmosphere.virtual(t: number, r: number): number
	return (t + 273.15) * (1 + 0.61 * r)
end

-- Where a parcel lifted from (t, td, p) becomes saturated: returns the LCL's pressure (hPa) and temperature (C)
function Atmosphere.lcl(t: number, td: number, p: number): (number, number)
	local tK = t + 273.15
	local tdK = math.min(td + 273.15, tK)
	local tl = 1 / (1 / (tdK - 56) + math.log(tK / tdK) / 800) + 56
	return p * (tl / tK) ^ (1 / KAPPA), tl - 273.15
end

-- Equivalent potential temperature (K): how much heat and moisture a parcel carries (higher = more unstable)
function Atmosphere.thetaE(t: number, td: number, p: number): number
	local _, tlC = Atmosphere.lcl(t, td, p)
	local r = Atmosphere.mixingRatio(p, td) * 1000 -- g/kg
	local theta = (t + 273.15) * (1000 / p) ^ KAPPA
	return theta * math.exp((3.376 / (tlC + 273.15) - 0.00254) * r * (1 + 0.00081 * r))
end

-- How much a saturated parcel at t (C) and p (hPa) cools when it rises to the lower pressure p2 (a negative number)
function Atmosphere.moistStep(t: number, p: number, p2: number): number
	local n = math.max(math.ceil(math.abs(p - p2) / 12), 1)
	local dp = (p2 - p) / n
	local tk = t + 273.15
	local pp = p

	local function slope(tt: number, pr: number): number
		local es = Atmosphere.esat(tt - 273.15)
		local rs = EPS * es / math.max(pr - es, 1)
		return (RD * tt + LV * rs) / (pr * (CP + (LV * LV * rs * EPS) / (RD * tt * tt)))
	end

	for _ = 1, n do
		local mid = tk + slope(tk, pp) * dp / 2
		tk += slope(mid, pp + dp / 2) * dp
		pp += dp
	end
	return tk - 273.15 - t
end

-- Wet-bulb temperature (C) from temperature (C) and relative humidity (%) (Stull's formula)
function Atmosphere.wetBulb(t: number, rh: number): number
	rh = math.clamp(rh, 5, 100)
	return t * math.atan(0.151977 * (rh + 8.313659) ^ 0.5)
		+ math.atan(t + rh)
		- math.atan(rh - 1.676331)
		+ 0.00391838 * rh ^ 1.5 * math.atan(0.023101 * rh)
		- 4.686035
end

return Atmosphere