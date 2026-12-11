local Crafting = {}

Crafting.MAX_CARRIED = 6 -- most kits of each kind a player can carry

-- The order recipes appear in
Crafting.order = { "kit", "armored" }

Crafting.RECIPES = {
	kit = {
		name = "Field Balloon Kit",
		short = "STANDARD",
		parts = 3,
		credits = 30,
		field = "kits", -- the profile field that stores how many you carry
		attribute = "FieldKits", -- the player attribute the HUD reads
		key = "G",
		description = "A balloon you can launch from anywhere. Hail and lightning can pop it.",
	},
	armored = {
		name = "Armored Sonde Kit",
		short = "ARMORED",
		parts = 5,
		credits = 60,
		field = "armored",
		attribute = "ArmoredKits",
		key = "B",
		description = "A hardened balloon that rides out hail and lightning. A tornado will still destroy it.",
	},
}

return Crafting