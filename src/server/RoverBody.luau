local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local StormInfo = require(ReplicatedStorage.Shared.StormInfo)

local RoverBody = {}

-- How many studs each end of the rover is stretched (Rover.luau uses this for the chassis length)
RoverBody.STRETCH = 2
local STRETCH = RoverBody.STRETCH

-- Colors
local WHITE = Color3.fromRGB(232, 236, 240)
local GRAPHITE = Color3.fromRGB(52, 56, 64)
local CYAN = Color3.fromRGB(0, 190, 230)
local METAL = Color3.fromRGB(170, 176, 184)
local SOLAR = Color3.fromRGB(24, 42, 92)
local LENS = Color3.fromRGB(0, 160, 200)
local TIRE_LUG = Color3.fromRGB(24, 24, 26)
local RED = Color3.fromRGB(255, 50, 50)

local LAMP_ON = Color3.fromRGB(255, 248, 220)
local LAMP_OFF = Color3.fromRGB(150, 148, 135)
local BEACON_ON = Color3.fromRGB(255, 170, 40)
local BEACON_OFF = Color3.fromRGB(100, 64, 20)

-- Look and performance
local WHEEL_LUGS = 6 -- tread blocks per wheel (lower = fewer parts)
local DARK_BEFORE = 6.5 -- headlights come on before this hour...
local DARK_AFTER = 17.5 -- ...and after this one
local STORM_LIGHTS = 0.15 -- ...or when the storm is this strong where you are

local WHEEL_NAMES = { "FrontLeft", "MidLeft", "BackLeft", "FrontRight", "MidRight", "BackRight" }

local BLOCK = Enum.PartType.Block
local CYLINDER = Enum.PartType.Cylinder
local BALL = Enum.PartType.Ball

local SMOOTH = Enum.Material.SmoothPlastic
local METALLIC = Enum.Material.Metal
local NEON = Enum.Material.Neon

-- Dresses a rover in its body. Call after the physics parts are built, before parenting to workspace.
function RoverBody.build(model: Model)
	local chassis = model.PrimaryPart :: BasePart
	local seat = model:FindFirstChildOfClass("VehicleSeat") :: VehicleSeat

	local folder = Instance.new("Folder")
	folder.Name = "Body"
	folder.Parent = model

	-- Adds a decorative part, welded to an anchor part (the chassis, or a wheel)
	local function add(anchor: BasePart, name: string, shape: Enum.PartType, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material): Part
		local part = Instance.new("Part")
		part.Name = name
		part.Shape = shape
		part.Size = size
		part.Color = color
		part.Material = material
		part.TopSurface = Enum.SurfaceType.Smooth
		part.BottomSurface = Enum.SurfaceType.Smooth
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.Massless = true
		part.CFrame = cf
		part.Parent = folder

		local weld = Instance.new("WeldConstraint")
		weld.Part0 = anchor
		weld.Part1 = part
		weld.Parent = part
		return part
	end

	-- A block placed relative to the middle of the chassis (front is -Z, up is +Y)
	local function box(name: string, size: Vector3, offset: CFrame, color: Color3, material: Enum.Material?): Part
		return add(chassis, name, BLOCK, size, chassis.CFrame * offset, color, material or SMOOTH)
	end

	-- The physics parts get a new coat of paint
	chassis.Color = GRAPHITE
	chassis.Material = METALLIC
	seat.Color = GRAPHITE
	seat.Material = Enum.Material.Fabric
	seat.HeadsUpDisplay = false

	-- Keep the original weight and grip: a material change alone makes these parts far heavier
	chassis.CustomPhysicalProperties = PhysicalProperties.new(Enum.Material.Plastic)
	seat.CustomPhysicalProperties = PhysicalProperties.new(Enum.Material.Plastic)

	for _, child in model:GetChildren() do
		if child:IsA("BasePart") and string.sub(child.Name, -3) == "Hub" then
			child.Transparency = 1 -- the suspension hubs sit hidden inside the wheels
		end
	end

	-- Side panels with a cyan stripe
	local panelLength = 7.6 + STRETCH * 2
	for _, side in { -1, 1 } do
		box("SidePanel", Vector3.new(0.5, 1.2, panelLength), CFrame.new(side * 2.75, 1.1, 0), WHITE)
		box("Stripe", Vector3.new(0.06, 0.22, panelLength), CFrame.new(side * 3.02, 1.1, 0), CYAN)
	end

	-- Nose, sloped hood and dashboard wall (the nose and hood reach forward to the bumper)
	local noseLength = 2.2 + STRETCH
	local noseZ = -2.9 - STRETCH / 2
	box("Nose", Vector3.new(5.4, 0.8, noseLength), CFrame.new(0, 0.9, noseZ), WHITE)
	local hood = CFrame.new(0, 1.5, noseZ) * CFrame.Angles(-0.18, 0, 0)
	box("Hood", Vector3.new(5.4, 0.3, noseLength), hood, WHITE)
	box("HoodStripe", Vector3.new(0.5, 0.05, noseLength), hood * CFrame.new(0, 0.17, 0), CYAN)
	box("Dash", Vector3.new(5.4, 1.2, 0.3), CFrame.new(0, 1.1, -1.9), WHITE)

	-- Bumper and headlights
	box("Bumper", Vector3.new(5.6, 0.7, 0.5), CFrame.new(0, 0.8, -4.2 - STRETCH), GRAPHITE, METALLIC)

	local lamps = {}
	for _, side in { -1, 1 } do
		local lamp = box("Headlight", Vector3.new(0.8, 0.4, 0.15), CFrame.new(side * 2.0, 0.8, -4.52 - STRETCH), LAMP_OFF)

		local spot = Instance.new("SpotLight")
		spot.Face = Enum.NormalId.Front
		spot.Range = 60
		spot.Angle = 70
		spot.Brightness = 4
		spot.Shadows = true
		spot.Enabled = false
		spot.Parent = lamp

		table.insert(lamps, { part = lamp, light = spot })
	end

	-- Equipment bay behind the driver, with a vent and a red tail bar
	local bayLength = 2.8 + STRETCH
	local bayZ = 2.4 + STRETCH / 2
	box("Bay", Vector3.new(4.8, 1.9, bayLength), CFrame.new(0, 1.45, bayZ), WHITE)
	box("Vent", Vector3.new(3.0, 0.9, 0.1), CFrame.new(0, 1.3, 3.82 + STRETCH), GRAPHITE)
	box("TailBar", Vector3.new(3.0, 0.14, 0.1), CFrame.new(0, 2.1, 3.83 + STRETCH), RED, NEON)

	-- Solar panel on top of the bay
	box("SolarFrame", Vector3.new(4.6, 0.12, 2.6 + STRETCH), CFrame.new(0, 2.46, bayZ), GRAPHITE, METALLIC)
	box("SolarCells", Vector3.new(4.3, 0.05, 2.3 + STRETCH), CFrame.new(0, 2.545, bayZ), SOLAR)
	for _, x in { -1.43, 0, 1.43 } do
		box("SolarLine", Vector3.new(0.06, 0.06, 2.3 + STRETCH), CFrame.new(x, 2.57, bayZ), GRAPHITE)
	end

	-- Sensor mast with a camera head
	box("Mast", Vector3.new(0.22, 3.4, 0.22), CFrame.new(1.6, 4.2, 3.0 + STRETCH), METAL, METALLIC)
	box("CameraHead", Vector3.new(1.1, 0.6, 0.8), CFrame.new(1.6, 6.1, 3.0 + STRETCH), WHITE)
	for _, side in { -1, 1 } do
		add(
			chassis,
			"Lens",
			CYLINDER,
			Vector3.new(0.15, 0.38, 0.38),
			chassis.CFrame * CFrame.new(1.6 + side * 0.28, 6.1, 2.58 + STRETCH) * CFrame.Angles(0, math.pi / 2, 0),
			LENS,
			NEON
		)
	end

	-- Whip antenna with a blinking beacon
	box("Whip", Vector3.new(0.06, 2.6, 0.06), CFrame.new(-1.95, 3.8, 3.3 + STRETCH), METAL, METALLIC)
	local beacon = add(
		chassis,
		"Beacon",
		BALL,
		Vector3.new(0.4, 0.4, 0.4),
		chassis.CFrame * CFrame.new(-1.95, 5.2, 3.3 + STRETCH),
		BEACON_OFF,
		SMOOTH
	)
	local beaconLight = Instance.new("PointLight")
	beaconLight.Color = BEACON_ON
	beaconLight.Range = 14
	beaconLight.Brightness = 2
	beaconLight.Shadows = true
	beaconLight.Enabled = false
	beaconLight.Parent = beacon

	-- Dish antenna on a motorized mount: the client turns it to face storms (see DishTracker)
	local dishZ = 1.9 + STRETCH / 2
	local pivot = CFrame.new(-1.4, 3.7, dishZ) -- the top of the pole, in chassis space
	box("DishPole", Vector3.new(0.18, 1.2, 0.18), CFrame.new(-1.4, 3.1, dishZ), METAL, METALLIC)

	-- An invisible head holds the whole dish, and a Motor6D joint lets the client swing it around
	local head = add(chassis, "DishHead", BLOCK, Vector3.new(0.3, 0.3, 0.3), chassis.CFrame * pivot, METAL, METALLIC)
	head.Transparency = 1
	local headWeld = head:FindFirstChildOfClass("WeldConstraint")
	if headWeld then
		headWeld:Destroy()
	end

	local motor = Instance.new("Motor6D")
	motor.Name = "DishMotor"
	motor.Part0 = chassis
	motor.Part1 = head
	motor.C0 = pivot
	motor.C1 = CFrame.identity
	motor.Parent = head

	-- The dish faces along the head's up direction (straight up until the client aims it)
	local face = head.CFrame * CFrame.new(0, 0.25, 0) * CFrame.Angles(0, 0, math.pi / 2)
	add(head, "Dish", CYLINDER, Vector3.new(0.12, 1.9, 1.9), face, WHITE, SMOOTH)
	add(head, "DishFeed", BLOCK, Vector3.new(0.8, 0.07, 0.07), face * CFrame.new(0.45, 0, 0), METAL, METALLIC)
	add(head, "DishTip", BALL, Vector3.new(0.18, 0.18, 0.18), face * CFrame.new(0.9, 0, 0), METAL, METALLIC)

	-- Seat back and roll hoop behind the driver
	box("SeatBack", Vector3.new(1.9, 1.5, 0.25), CFrame.new(0, 2.3, 0.95), GRAPHITE, Enum.Material.Fabric)
	for _, side in { -1, 1 } do
		box("HoopPost", Vector3.new(0.22, 3.4, 0.22), CFrame.new(side * 2.0, 2.2, 0.85), GRAPHITE, METALLIC)
	end
	box("HoopBar", Vector3.new(4.22, 0.22, 0.22), CFrame.new(0, 3.9, 0.85), GRAPHITE, METALLIC)

	-- Wheels: rim, spokes (so you can see them turn), a cap and tread lugs. They follow the wheel as it spins.
	for _, name in WHEEL_NAMES do
		local wheel = model:FindFirstChild(name)
		if wheel and wheel:IsA("BasePart") then
			local cf = wheel.CFrame
			add(wheel, "Rim", CYLINDER, Vector3.new(1.06, 2.0, 2.0), cf, METAL, METALLIC)
			add(wheel, "SpokeA", BLOCK, Vector3.new(1.1, 0.2, 2.0), cf, GRAPHITE, METALLIC)
			add(wheel, "SpokeB", BLOCK, Vector3.new(1.1, 2.0, 0.2), cf, GRAPHITE, METALLIC)
			add(wheel, "HubCap", CYLINDER, Vector3.new(1.14, 0.7, 0.7), cf, CYAN, SMOOTH)

			for i = 0, WHEEL_LUGS - 1 do
				local angle = i / WHEEL_LUGS * math.pi * 2
				add(
					wheel,
					"Lug",
					BLOCK,
					Vector3.new(1.0, 0.2, 0.45),
					cf * CFrame.Angles(angle, 0, 0) * CFrame.new(0, 1.45, 0),
					TIRE_LUG,
					Enum.Material.Rubber
				)
			end
		end
	end

	-- Headlights come on after dark or in a storm, and the beacon blinks
	task.spawn(function()
		task.wait(0.5)
		local blink = false

		while model:IsDescendantOf(workspace) do
			local clock = Lighting.ClockTime
			local lampsOn = clock < DARK_BEFORE or clock > DARK_AFTER or StormInfo.intensityAt(chassis.Position) > STORM_LIGHTS

			for _, lamp in lamps do
				lamp.light.Enabled = lampsOn
				lamp.part.Color = if lampsOn then LAMP_ON else LAMP_OFF
				lamp.part.Material = if lampsOn then NEON else SMOOTH
			end

			blink = not blink
			beacon.Color = if blink then BEACON_ON else BEACON_OFF
			beacon.Material = if blink then NEON else SMOOTH
			beaconLight.Enabled = blink

			task.wait(0.5)
		end
	end)
end

-- Paints the owner's name on the rover: across the rear panel, and along both sides above the stripe
function RoverBody.setName(rover: Model, name: string)
	local chassis = rover.PrimaryPart
	local body = rover:FindFirstChild("Body")
	if not chassis or not body then
		return
	end

	-- Clear any earlier name (in case this rover is renamed)
	for _, descendant in body:GetDescendants() do
		if descendant.Name == "NamePlate" then
			descendant:Destroy()
		end
	end

	local text = string.upper(string.sub(name, 1, 18))

	local function plate(part: BasePart, face: Enum.NormalId, pixelsPerStud: number): SurfaceGui
		local gui = Instance.new("SurfaceGui")
		gui.Name = "NamePlate"
		gui.Face = face
		gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
		gui.PixelsPerStud = pixelsPerStud
		gui.LightInfluence = 0.4
		gui.Parent = part
		return gui
	end

	local function write(gui: SurfaceGui, color: Color3, position: UDim2, size: UDim2)
		local label = Instance.new("TextLabel")
		label.BackgroundTransparency = 1
		label.Position = position
		label.Size = size
		label.Font = Enum.Font.GothamBlack
		label.TextScaled = true
		label.TextColor3 = color
		label.Text = text
		label.Parent = gui
	end

	-- Rear: the dark panel on the back of the equipment bay
	local vent = body:FindFirstChild("Vent")
	if vent and vent:IsA("BasePart") then
		write(plate(vent, Enum.NormalId.Back, 100), WHITE, UDim2.fromScale(0.05, 0.1), UDim2.fromScale(0.9, 0.8))
	end

	-- Sides: on the white panels, above the cyan stripe
	for _, child in body:GetChildren() do
		if child.Name == "SidePanel" and child:IsA("BasePart") then
			local right = chassis.CFrame:PointToObjectSpace(child.Position).X > 0
			local face = if right then Enum.NormalId.Right else Enum.NormalId.Left
			write(plate(child, face, 60), GRAPHITE, UDim2.fromScale(0.05, 0.03), UDim2.fromScale(0.9, 0.36))
		end
	end
end

return RoverBody