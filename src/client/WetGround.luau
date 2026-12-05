local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local WetGround = {}

-- How dark each material gets when the ground is soaked (1 = no change)
local MATERIALS = {
	{ material = Enum.Material.Grass, dark = 0.62 },
	{ material = Enum.Material.LeafyGrass, dark = 0.62 },
	{ material = Enum.Material.Ground, dark = 0.6 },
	{ material = Enum.Material.Mud, dark = 0.75 },
	{ material = Enum.Material.Rock, dark = 0.74 },
	{ material = Enum.Material.Slate, dark = 0.76 },
	{ material = Enum.Material.Sand, dark = 0.56 },
	{ material = Enum.Material.Sandstone, dark = 0.7 },
	{ material = Enum.Material.Limestone, dark = 0.78 },
	{ material = Enum.Material.Salt, dark = 0.8 },
}

local CHANGE_STEP = 0.01 -- terrain colors are only updated when the dampness has moved this much

function WetGround.start()
	local terrain = workspace.Terrain

	-- Remember the dry colors so the ground can return to them
	local dry = {}
	for _, info in MATERIALS do
		dry[info.material] = terrain:GetMaterialColor(info.material)
	end

	local wetness = 0
	local applied = -1

	local function apply(amount: number)
		for _, info in MATERIALS do
			local color = dry[info.material]
			local soaked = Color3.new(color.R * info.dark, color.G * info.dark, color.B * info.dark)
			terrain:SetMaterialColor(info.material, color:Lerp(soaked, amount))
		end
	end

	RunService.Heartbeat:Connect(function(dt)
		local target = ReplicatedStorage:GetAttribute("GroundWetness") or 0
		wetness += (target - wetness) * math.min(dt * 1.5, 1)

		if math.abs(wetness - applied) >= CHANGE_STEP then
			applied = wetness
			apply(wetness)
		end
	end)
end

return WetGround