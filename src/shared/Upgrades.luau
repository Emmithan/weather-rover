local Upgrades = {}

Upgrades.order = { "hull", "suspension", "barometer", "speed", "radar" }

-- costs[n] is the price of reaching level n
Upgrades.list = {
	hull = {
		name = "Hull Plating",
		description = "+25 max hull HP per level!",
		costs = { 40, 90, 160, 260 },
	},
	suspension = {
		name = "Suspension",
		description = "Better traction and shock absoprtion!",
		costs = { 50, 110, 200 },
	},
	barometer = {
		name = "Barometer Array",
		description = "Better atmospheric recognition sensors!",
		costs = { 60, 130, 220 },
	},
		speed = {
		name = "Drive Motors",
		description = "+10% top speed per level",
		costs = { 70, 150, 260 },
	},
		radar = {
		name = "Radar Array",
		description = "Finer radar grid and longer range for rotation markers",
		costs = { 80, 170, 280 },
	},
}

function Upgrades.maxLevel(key: string): number
	return #Upgrades.list[key].costs
end

function Upgrades.maxHull(level: number): number
	return 100 + 25 * level
end

-- How many storm-radiuses away the barometer notices a storm
function Upgrades.barometerRange(level: number): number
	return 3 + 1.5 * level
end

-- How much faster the rover drives at each level (1 = normal speed)
function Upgrades.speedMultiplier(level: number): number
	return 1 + 0.1 * level
end

-- Radar grid size (cells per side) and how far away the radar can pick out rotation markers
function Upgrades.radarCells(level: number): number
	return 28 + 8 * math.clamp(level, 0, 3)
end

local RADAR_RANGE = { 800, 1200, 1700, 2400 }
function Upgrades.radarRange(level: number): number
	return RADAR_RANGE[math.clamp(level, 0, 3) + 1]
end

return Upgrades