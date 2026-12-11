local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local BiomeVisuals = require(script.Parent.BiomeVisuals)
local Wetness = require(ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Wetness"))

local WetGround = {}

-- dark: how dark each material gets when soaked (1 = no change).
-- frost: how white each material gets in a hard frost (0 = not at all).
local MATERIALS = {
	{ material = Enum.Material.Grass, dark = 0.62, frost = 0.6 },
	{ material = Enum.Material.LeafyGrass, dark = 0.62, frost = 0.55 },
	{ material = Enum.Material.Ground, dark = 0.6, frost = 0.5 },
	{ material = Enum.Material.Mud, dark = 0.75, frost = 0.45 },
	{ material = Enum.Material.Rock, dark = 0.74, frost = 0.3 },
	{ material = Enum.Material.Slate, dark = 0.76, frost = 0.3 },
	{ material = Enum.Material.Sand, dark = 0.56, frost = 0.3 },
	{ material = Enum.Material.Sandstone, dark = 0.7, frost = 0.25 },
	{ material = Enum.Material.Limestone, dark = 0.78, frost = 0.2 },
	{ material = Enum.Material.Salt, dark = 0.8, frost = 0.1 },
}

local FROST_COLOR = Color3.fromRGB(226, 236, 246)
local CHANGE_STEP = 0.01 -- terrain colors are only updated when the wetness or frost has moved this much

function WetGround.start()
	local terrain = workspace.Terrain

	-- Remember the dry colors so the ground can return to them
	local dry = {}
	for _, info in MATERIALS do
		dry[info.material] = terrain:GetMaterialColor(info.material)
	end

	local wetness, frost = 0, 0
	local appliedWet, appliedFrost = -1, -1

	local function apply()
		for _, info in MATERIALS do
			local color = dry[info.material]
			local soaked = Color3.new(color.R * info.dark, color.G * info.dark, color.B * info.dark)
			terrain:SetMaterialColor(info.material, color:Lerp(soaked, wetness):Lerp(FROST_COLOR, frost * info.frost))
		end
	end

	RunService.Heartbeat:Connect(function(dt)
		wetness = Wetness.get()
		wetness = Wetness.get()
		frost += (BiomeVisuals.state.frost - frost) * math.min(dt * 0.5, 1)

		if math.abs(wetness - appliedWet) >= CHANGE_STEP or math.abs(frost - appliedFrost) >= CHANGE_STEP then
			appliedWet, appliedFrost = wetness, frost
			apply()
		end
	end)
end

return WetGround