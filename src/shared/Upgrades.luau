local Upgrades = {}

Upgrades.order = { "hull", "suspension", "barometer" }

-- costs[n] is the price of reaching level n
Upgrades.list = {
	hull = {
		name = "Hull Plating",
		description = "+25 max hull per level",
		costs = { 40, 90, 160, 260 },
	},
	suspension = {
		name = "Suspension",
		description = "Longer wheel travel absorbs bigger bumps",
		costs = { 50, 110, 200 },
	},
	barometer = {
		name = "Barometer Array",
		description = "Senses storms from farther away",
		costs = { 60, 130, 220 },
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

return Upgrades