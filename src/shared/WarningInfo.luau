local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local WarningInfo = {}

local DARK = Color3.fromRGB(18, 22, 28)
local WHITE = Color3.new(1, 1, 1)

-- The kinds of alert. A Warning is a tight polygon over the danger, and a Watch is a big, long-lasting box.
-- duration is in seconds. fill is how see-through the shading is (1 = invisible). thickness is the outline in pixels.
WarningInfo.TYPES = {
	tornado = {
		name = "TORNADO WARNING",
		color = Color3.fromRGB(255, 32, 32),
		text = WHITE,
		priority = 6,
		duration = 90,
		thickness = 3,
		fill = 0.78,
		alert = true,
	},
	svr = {
		name = "SEVERE T-STORM WARNING",
		color = Color3.fromRGB(255, 170, 0),
		text = DARK,
		priority = 5,
		duration = 150,
		thickness = 2,
		fill = 0.85,
		alert = true,
	},
	ffw = {
		name = "FLASH FLOOD WARNING",
		color = Color3.fromRGB(40, 220, 80),
		text = DARK,
		priority = 4,
		duration = 180,
		thickness = 2,
		fill = 0.85,
		alert = true,
	},
	sps = {
		name = "SPECIAL WX STATEMENT",
		color = Color3.fromRGB(232, 208, 160),
		text = DARK,
		priority = 3,
		duration = 90,
		thickness = 2,
		fill = 0.9,
		alert = false,
	},
	tornadoWatch = {
		name = "TORNADO WATCH",
		color = Color3.fromRGB(255, 240, 60),
		text = DARK,
		priority = 2,
		duration = 240,
		thickness = 2,
		fill = 0.94,
		alert = false,
	},
	svrWatch = {
		name = "SEVERE T-STORM WATCH",
		color = Color3.fromRGB(219, 112, 147),
		text = WHITE,
		priority = 1,
		duration = 240,
		thickness = 2,
		fill = 0.94,
		alert = false,
	},
}

local cache = { text = nil, active = {}, ended = {} }

local function decode()
	local text = ReplicatedStorage:GetAttribute("Warnings") or ""
	if text ~= cache.text then
		cache.text = text
		cache.active, cache.ended = {}, {}
		if text ~= "" then
			local ok, decoded = pcall(function()
				return HttpService:JSONDecode(text)
			end)
			if ok and type(decoded) == "table" then
				for _, warning in decoded do
					if warning.ended then
						table.insert(cache.ended, warning)
					else
						table.insert(cache.active, warning)
					end
				end
			end
		end
	end
end

-- The alerts currently in effect
function WarningInfo.get()
	decode()
	return cache.active
end

-- Alerts that have just ended, which the map fades out (each has .ended and .how)
function WarningInfo.fading()
	decode()
	return cache.ended
end

-- Seconds left before an alert runs out
function WarningInfo.remaining(warning): number
	return warning.expires - workspace:GetServerTimeNow()
end

-- Is a spot inside an alert's polygon?
function WarningInfo.contains(warning, x: number, z: number): boolean
	local points = warning.points
	local count = #points / 2
	local inside = false
	local j = count

	for i = 1, count do
		local xi, zi = points[i * 2 - 1], points[i * 2]
		local xj, zj = points[j * 2 - 1], points[j * 2]
		if (zi > z) ~= (zj > z) and x < (xj - xi) * (z - zi) / (zj - zi) + xi then
			inside = not inside
		end
		j = i
	end
	return inside
end

-- Distance in studs from a spot to an alert's polygon (0 when the spot is inside it)
function WarningInfo.distanceTo(warning, x: number, z: number): number
	if WarningInfo.contains(warning, x, z) then
		return 0
	end

	local points = warning.points
	local count = #points / 2
	local best = math.huge

	for i = 1, count do
		local j = i % count + 1
		local ax, az = points[i * 2 - 1], points[i * 2]
		local bx, bz = points[j * 2 - 1], points[j * 2]
		local dx, dz = bx - ax, bz - az
		local lengthSquared = dx * dx + dz * dz
		local t = if lengthSquared > 0 then math.clamp(((x - ax) * dx + (z - az) * dz) / lengthSquared, 0, 1) else 0
		local px, pz = ax + dx * t, az + dz * t
		best = math.min(best, math.sqrt((x - px) ^ 2 + (z - pz) ^ 2))
	end

	return best
end

-- How a Tornado Warning is worded as radar sees stronger rotation (rotational velocity in mph)
WarningInfo.THREAT_AT = { 115, 150, 190 } -- the rotation that gets each wording level

WarningInfo.THREAT = {
	[0] = { head = "TORNADO WARNING", line = "", text = "A tornado is possible." },
	[1] = {
		head = "TORNADO WARNING",
		line = "LARGE AND DANGEROUS TORNADO",
		text = "A large, dangerous tornado is on the ground.",
	},
	[2] = {
		head = "TORNADO WARNING",
		line = "EXTREMELY DANGEROUS TORNADO - CONSIDERABLE DAMAGE THREAT",
		text = "An extremely dangerous tornado is on the ground. Considerable damage is likely.",
		color = Color3.fromRGB(190, 10, 40),
	},
	[3] = {
		head = "TORNADO EMERGENCY",
		line = "CATASTROPHIC DAMAGE THREAT - TAKE COVER NOW",
		text = "A violent tornado is on the ground. Catastrophic damage is expected.",
		color = Color3.fromRGB(180, 0, 220),
	},
}

-- Which wording level a rotation reading earns (0 to 3)
function WarningInfo.threatFor(vrot: number): number
	local level = 0
	for index, limit in WarningInfo.THREAT_AT do
		if vrot >= limit then
			level = index
		end
	end
	return level
end

-- The headline and the line under it for a tornado warning
function WarningInfo.describe(warning): (string, string)
	local level = warning.threat or 0
	local entry = WarningInfo.THREAT[level] or WarningInfo.THREAT[0]
	if level == 0 then
		return entry.head,
			if warning.tag == "confirmed" then "TORNADO CONFIRMED ON THE GROUND" else "RADAR INDICATED ROTATION - A TORNADO IS POSSIBLE"
	end
	return entry.head, entry.line
end

return WarningInfo