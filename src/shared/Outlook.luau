local Outlook = {}

Outlook.GRID = 11 -- cells per side
Outlook.EXTENT = 1820 -- the grid's centers run from -1820 to 1820 studs

Outlook.LEVELS = {
	[0] = { name = "NONE", short = "NONE", color = Color3.fromRGB(150, 160, 175) },
	[1] = { name = "MARGINAL", short = "MRGL", color = Color3.fromRGB(110, 205, 110) },
	[2] = { name = "SLIGHT", short = "SLGT", color = Color3.fromRGB(245, 230, 80) },
	[3] = { name = "ENHANCED", short = "ENH", color = Color3.fromRGB(245, 150, 50) },
	[4] = { name = "MODERATE", short = "MDT", color = Color3.fromRGB(235, 60, 60) },
	[5] = { name = "HIGH", short = "HIGH", color = Color3.fromRGB(235, 60, 235) },
}

-- Where each category begins on the 0 to 5 risk index
local CUTS = { 0.3, 1.2, 2.2, 3.2, 4.2 }

function Outlook.levelOf(index: number): number
	local level = 0
	for i, cut in CUTS do
		if index >= cut then
			level = i
		end
	end
	return level
end

-- A 0 to 5 index of how dangerous the air is. env is the analyzed air: mucape, cinh, shearKt, srh3 and stp.
function Outlook.index(env): number
	local cape = math.clamp(env.mucape / 3500, 0, 1)
	local shear = math.clamp((env.shearKt - 15) / 40, 0, 1)
	local helicity = math.clamp(env.srh3 / 350, 0, 1)
	local lid = math.clamp(1 - env.cinh / 250, 0, 1)

	local severe = cape ^ 0.8 * (0.25 + 0.75 * shear) * (0.4 + 0.6 * lid)
	local tornado = math.clamp(env.stp / 3, 0, 1)
	local spin = 0.5 * helicity * cape * lid
	return 5 * math.clamp(0.65 * severe + 0.35 * math.max(tornado, spin), 0, 1)
end

-- The tornado probability (percent) that goes with a significant tornado parameter (0 means under 2%)
function Outlook.tornadoPercent(stp: number): number
	if stp < 0.3 then
		return 0
	elseif stp < 1 then
		return 2
	elseif stp < 2 then
		return 5
	elseif stp < 3 then
		return 10
	elseif stp < 4 then
		return 15
	elseif stp < 6 then
		return 30
	end
	return 45
end

-- The chance (percent) of damaging hail or wind
function Outlook.hailWindPercent(env): number
	if env.mucape >= 2500 and env.shearKt >= 35 then
		return 30
	elseif env.mucape >= 1500 and env.shearKt >= 25 then
		return 15
	elseif env.mucape >= 500 and env.shearKt >= 20 then
		return 5
	end
	return 0
end

function Outlook.percentText(p: number): string
	return if p <= 0 then "<2%" else p .. "%"
end

return Outlook