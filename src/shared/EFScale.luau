local EFScale = {}

-- The Enhanced Fujita scale, one entry per rating.
--   lo, hi    wind speed range in mph that defines the rating
--   radius    funnel radius at the ground, in studs (EF0 is slim, EF5 is huge)
--   top       funnel radius where it meets the cloud
--   pull      how far out it starts dragging a rover in
--   capture   how close a rover has to be before it's picked up
--   climb     how fast a caught rover is carried upward (studs per second)
--   ceiling   how high above the ground a caught rover is carried
--   hullDps   hull damage per second to a caught rover
--   riderDps  damage per second to a player riding in a caught rover
--   foot      how close a player on foot has to be to be swept up
--   footDps   damage per second to a player on foot who's been swept up
--   power     overall violence: scales the pull, the spin and how hard players are flung
EFScale.RATINGS = {
	[0] = { name = "EF0", lo = 65, hi = 85, radius = 4, top = 14, pull = 60, capture = 24, climb = 12, ceiling = 35, hullDps = 5, riderDps = 3, foot = 28, footDps = 8, power = 0.6, color = Color3.fromRGB(90, 190, 255) },
	[1] = { name = "EF1", lo = 86, hi = 110, radius = 6, top = 20, pull = 80, capture = 34, climb = 18, ceiling = 60, hullDps = 9, riderDps = 5, foot = 40, footDps = 14, power = 0.8, color = Color3.fromRGB(80, 220, 120) },
	[2] = { name = "EF2", lo = 111, hi = 135, radius = 9, top = 30, pull = 105, capture = 46, climb = 24, ceiling = 90, hullDps = 15, riderDps = 8, foot = 55, footDps = 22, power = 1.0, color = Color3.fromRGB(250, 220, 70) },
	[3] = { name = "EF3", lo = 136, hi = 165, radius = 13, top = 42, pull = 135, capture = 62, climb = 30, ceiling = 125, hullDps = 24, riderDps = 12, foot = 72, footDps = 32, power = 1.2, color = Color3.fromRGB(255, 150, 50) },
	[4] = { name = "EF4", lo = 166, hi = 200, radius = 18, top = 58, pull = 175, capture = 82, climb = 36, ceiling = 165, hullDps = 38, riderDps = 18, foot = 95, footDps = 45, power = 1.45, color = Color3.fromRGB(255, 70, 60) },
	[5] = { name = "EF5", lo = 201, hi = 260, radius = 24, top = 76, pull = 225, capture = 105, climb = 44, ceiling = 210, hullDps = 58, riderDps = 26, foot = 120, footDps = 65, power = 1.7, color = Color3.fromRGB(240, 60, 240) },
}

-- How likely each rating is, by kind of storm (relative weights). Supercells make the strong ones.
EFScale.WEIGHTS = {
	default = { [0] = 36, [1] = 30, [2] = 19, [3] = 10, [4] = 4, [5] = 1 },
	squall = { [0] = 62, [1] = 28, [2] = 8, [3] = 2, [4] = 0, [5] = 0 },
	multicell = { [0] = 62, [1] = 28, [2] = 8, [3] = 2, [4] = 0, [5] = 0 },
}

-- The wind field: it peaks at CORE_FACTOR times the funnel radius, falls to nothing in the very middle,
-- and fades with distance outside the core. Lower DECAY makes the strong wind reach further.
local CORE_FACTOR = 1.3
local DECAY = 0.7

-- Payout for data recorded near a tornado
EFScale.PAY_BASE = 10
EFScale.PAY_RATE = 4 -- credits per (peak mph / 20)^2
EFScale.CONFIRM_SHARE = 0.85 -- record this share of the tornado's own peak wind to confirm its rating...
EFScale.CONFIRM_BONUS = 1.25 -- ...for this bonus

-- The entry for a rating (anything missing counts as EF0)
function EFScale.get(rating: number?)
	return EFScale.RATINGS[math.clamp(math.floor(rating or 0), 0, 5)]
end

-- The rating a wind speed belongs to (nil under 65 mph, which isn't a tornado-strength wind)
function EFScale.ratingFromMph(mph: number): number?
	if mph < 65 then
		return nil
	end
	for rating = 5, 0, -1 do
		if mph >= EFScale.RATINGS[rating].lo then
			return rating
		end
	end
	return nil
end

-- Picks a rating from a table of weights
function EFScale.pick(weights, rng: Random): number
	local total = 0
	for rating = 0, 5 do
		total += weights[rating] or 0
	end

	local roll = rng:NextNumber() * total
	for rating = 0, 5 do
		roll -= weights[rating] or 0
		if roll <= 0 then
			return rating
		end
	end
	return 0
end

-- A random peak wind speed inside a rating's band
function EFScale.randomPeak(rating: number, rng: Random): number
	local info = EFScale.get(rating)
	return info.lo + (info.hi - info.lo) * rng:NextNumber()
end

-- Wind speed in mph at a distance from the middle of a tornado. strength is how fully formed it is (0 to 1),
-- and gust (0 to 1) makes the wind come in surges.
function EFScale.windAt(rating: number, peakMph: number, distance: number, strength: number, gust: number): number
	local core = EFScale.get(rating).radius * CORE_FACTOR
	local d = math.max(distance, 0)
	local profile = if d <= core then d / core else (core / d) ^ DECAY
	return peakMph * profile * math.max(strength, 0) ^ 0.8 * (0.88 + 0.12 * gust)
end

-- Credits for a peak wind reading, and whether it confirms the tornado's rating
function EFScale.payout(peak: number, ratingPeak: number): (number, boolean)
	local credits = EFScale.PAY_BASE + EFScale.PAY_RATE * (peak / 20) ^ 2
	local confirmed = peak >= EFScale.CONFIRM_SHARE * ratingPeak
	if confirmed then
		credits *= EFScale.CONFIRM_BONUS
	end
	return math.floor(credits + 0.5), confirmed
end

return EFScale