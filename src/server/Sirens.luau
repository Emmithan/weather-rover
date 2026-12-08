local ReplicatedStorage = game:GetService("ReplicatedStorage")

local WorldGen = require(ReplicatedStorage.Shared.WorldGen)

local Sirens = {}

local SEED = 77 -- change for a different layout
local SPACING = 420 -- studs between towers (smaller = more towers)
local JITTER = 0.4 -- how far a tower may stray from the middle of its cell, as a fraction of the spacing
local MAP_LIMIT = 1800 -- keep towers inside the map edge
local MAX_SLOPE = 0.28 -- towers only go on fairly level ground
local POLE_HEIGHT = 34

local PAINT = Color3.fromRGB(226, 228, 232)
local METAL = Color3.fromRGB(150, 156, 164)
local DARK = Color3.fromRGB(64, 68, 76)
local AMBER = Color3.fromRGB(255, 170, 40)

local CYLINDER = Enum.PartType.Cylinder
local BLOCK = Enum.PartType.Block
local BALL = Enum.PartType.Ball

-- Builds one tower. The pole is fixed in place, and the head hangs from a motor so each client can spin it.
local function build(folder: Folder, x: number, groundY: number, z: number)
	local model = Instance.new("Model")
	model.Name = "Siren"

	local baseY = groundY - 2 -- sunk a little, so a tower never floats over a small dip
	local topY = baseY + POLE_HEIGHT
    model:SetAttribute("SirenX", x)
	model:SetAttribute("SirenY", topY + 1.2)
	model:SetAttribute("SirenZ", z)

	local function make(name: string, shape: Enum.PartType, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material, anchored: boolean, solid: boolean): Part
		local part = Instance.new("Part")
		part.Name = name
		part.Shape = shape
		part.Size = size
		part.CFrame = cf
		part.Color = color
		part.Material = material
		part.Anchored = anchored
		part.CanCollide = solid
		part.CanTouch = false
		part.TopSurface = Enum.SurfaceType.Smooth
		part.BottomSurface = Enum.SurfaceType.Smooth
		part.Parent = model
		return part
	end

	local function weld(a: BasePart, b: BasePart)
		local joint = Instance.new("WeldConstraint")
		joint.Part0 = a
		joint.Part1 = b
		joint.Parent = b
	end

	local upright = CFrame.Angles(0, 0, math.pi / 2) -- cylinders lie along X, so this stands them up

	-- Footing and pole
	make("Footing", CYLINDER, Vector3.new(2, 3.6, 3.6), CFrame.new(x, baseY + 1, z) * upright, DARK, Enum.Material.Concrete, true, true)
	local pole = make(
		"Pole",
		CYLINDER,
		Vector3.new(POLE_HEIGHT, 1.4, 1.4),
		CFrame.new(x, baseY + POLE_HEIGHT / 2, z) * upright,
		METAL,
		Enum.Material.Metal,
		true,
		true
	)
	model.PrimaryPart = pole

	make("Platform", BLOCK, Vector3.new(3.4, 0.4, 3.4), CFrame.new(x, topY + 0.2, z), DARK, Enum.Material.Metal, true, false)

	-- The head: four horns pointing outward, with an amber strobe on top
	local headCF = CFrame.new(x, topY + 1.2, z)
	local head = make("Head", BLOCK, Vector3.new(1.6, 1.2, 1.6), headCF, DARK, Enum.Material.Metal, false, false)

	for k = 0, 3 do
		local turn = CFrame.Angles(0, k * math.pi / 2, 0)
		local tube = make("Horn", CYLINDER, Vector3.new(2.4, 0.9, 0.9), headCF * turn * CFrame.new(2, 0.1, 0), PAINT, Enum.Material.SmoothPlastic, false, false)
		local bell = make("HornBell", CYLINDER, Vector3.new(0.5, 2, 2), headCF * turn * CFrame.new(3.3, 0.1, 0), PAINT, Enum.Material.SmoothPlastic, false, false)
		weld(head, tube)
		weld(head, bell)
	end

	local strobe = make("Strobe", BALL, Vector3.new(0.9, 0.9, 0.9), headCF * CFrame.new(0, 1, 0), Color3.fromRGB(110, 76, 24), Enum.Material.SmoothPlastic, false, false)
	weld(head, strobe)
	local light = Instance.new("PointLight")
	light.Color = AMBER
	light.Range = 26
	light.Brightness = 3
	light.Shadows = false
	light.Enabled = false
	light.Parent = strobe

	-- The motor holds the head to the pole (clients change its C0 to turn it)
	local motor = Instance.new("Motor6D")
	motor.Name = "SirenMotor"
	motor.Part0 = pole
	motor.Part1 = head
	motor.C0 = pole.CFrame:ToObjectSpace(headCF)
	motor.C1 = CFrame.identity
	motor.Parent = head

	model.Parent = folder
end

-- Scatters siren towers across level ground. Run once, after the terrain exists.
function Sirens.create()
	if workspace:FindFirstChild("Sirens") then
		return
	end

	local folder = Instance.new("Folder")
	folder.Name = "Sirens"

	local rng = Random.new(SEED)
	local steps = math.floor(MAP_LIMIT / SPACING)
	local count = 0

	for i = -steps, steps do
		for j = -steps, steps do
			-- Try a few spots inside each cell until one is level enough
			for _ = 1, 10 do
				local x = (i + rng:NextNumber(-JITTER, JITTER)) * SPACING
				local z = (j + rng:NextNumber(-JITTER, JITTER)) * SPACING
				local height, biome = WorldGen.sample(x, z)

				if
					biome ~= WorldGen.MOUNTAINS
					and biome ~= WorldGen.MARSH
					and math.abs(x) < MAP_LIMIT
					and math.abs(z) < MAP_LIMIT
					and WorldGen.slopeAt(x, z) < MAX_SLOPE
				then
					build(folder, x, height, z)
					count += 1
					break
				end
			end
		end
	end

	folder.Parent = workspace
	print(string.format("[Sirens] %d siren towers placed", count))
end

return Sirens