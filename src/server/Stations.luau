local World = require(script.Parent.World)

local Stations = {}

local OFFSET_X = 9 -- the station stands this far east of its beacon

local PAINT = Color3.fromRGB(228, 232, 236)
local METAL = Color3.fromRGB(150, 156, 164)
local DARK = Color3.fromRGB(46, 50, 58)
local SOLAR = Color3.fromRGB(26, 44, 96)
local CYAN = Color3.fromRGB(0, 210, 255)
local GREEN = Color3.fromRGB(80, 230, 130)
local WHITE = Color3.new(1, 1, 1)

local BLOCK, CYLINDER, BALL = Enum.PartType.Block, Enum.PartType.Cylinder, Enum.PartType.Ball
local SMOOTH, METALLIC, NEON, CONCRETE = Enum.Material.SmoothPlastic, Enum.Material.Metal, Enum.Material.Neon, Enum.Material.Concrete

local stations = {}
local folder: Folder? = nil

local function getFolder(): Folder
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = "Stations"
		folder.Parent = workspace
	end
	return folder :: Folder
end

local function make(model: Model, name: string, shape: Enum.PartType, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material, anchored: boolean, solid: boolean): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Shape = shape
	part.Size = size
	part.CFrame = cf
	part.Color = color
	part.Material = material
	part.Anchored = anchored
	part.CanCollide = solid
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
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

-- Hangs a hub from a part with a motor, so each player's client can turn it (see StationFX)
local function motor(name: string, anchor: BasePart, hub: BasePart, hubCF: CFrame)
	local joint = Instance.new("Motor6D")
	joint.Name = name
	joint.Part0 = anchor
	joint.Part1 = hub
	joint.C0 = anchor.CFrame:ToObjectSpace(hubCF)
	joint.C1 = CFrame.identity
	joint.Parent = hub
end

-- Builds the weather station that goes with a survey site. site is the beacon's position on the ground.
function Stations.build(id: number, site: Vector3)
	local x, z = site.X + OFFSET_X, site.Z
	local ground = World.heightAt(x, z)
	local origin = Vector3.new(x, ground, z)

	local model = Instance.new("Model")
	model.Name = "Station_" .. id
	model:SetAttribute("SiteId", id)
	model:SetAttribute("Origin", origin)
	model:SetAttribute("Aloft", 0)

	local function at(dx: number, dy: number, dz: number): CFrame
		return CFrame.new(origin + Vector3.new(dx, dy, dz))
	end
	local upright = CFrame.Angles(0, 0, math.pi / 2) -- cylinders lie along X, so this stands them up

	-- Pad and instrument cabinet (sunk into the ground, so it never floats on a slope)
	make(model, "Pad", CYLINDER, Vector3.new(1.4, 11, 11), at(0, 0.1, 0) * upright, DARK, CONCRETE, true, false)
	local cabinet = make(model, "Cabinet", BLOCK, Vector3.new(3.2, 5.7, 2.4), at(0, 1.35, 0), PAINT, SMOOTH, true, true)
	model.PrimaryPart = cabinet

	-- The readout screen on the west face, which looks toward the beacon
	local screen = Instance.new("SurfaceGui")
	screen.Name = "Screen"
	screen.Face = Enum.NormalId.Left
	screen.SizingMode = Enum.SurfaceGuiSizingMode.FixedSize
	screen.CanvasSize = Vector2.new(240, 570)
	screen.LightInfluence = 0
	screen.Parent = cabinet

	local panel = Instance.new("Frame")
	panel.Name = "Panel"
	panel.Position = UDim2.fromOffset(10, 30)
	panel.Size = UDim2.fromOffset(220, 250)
	panel.BackgroundColor3 = Color3.fromRGB(10, 14, 20)
	panel.BorderSizePixel = 0
	panel.Parent = screen

	local function label(name: string, y: number, textSize: number, color: Color3, text: string)
		local l = Instance.new("TextLabel")
		l.Name = name
		l.BackgroundTransparency = 1
		l.Position = UDim2.fromOffset(10, y)
		l.Size = UDim2.new(1, -20, 0, textSize + 6)
		l.Font = Enum.Font.GothamBold
		l.TextSize = textSize
		l.TextColor3 = color
		l.TextXAlignment = Enum.TextXAlignment.Left
		l.Text = text
		l.Parent = panel
	end
	label("Title", 6, 24, CYAN, string.format("STATION %02d", id))
	label("Temp", 46, 20, WHITE, "TEMP --")
	label("Pres", 78, 20, WHITE, "PRES --")
	label("Wind", 110, 20, WHITE, "WIND --")
	label("Humid", 142, 20, WHITE, "HUMID --")
	label("Status", 192, 18, GREEN, "BALLOON READY")

	-- Solar panel on the roof, a rain gauge, and the helium tank
	make(model, "Solar", BLOCK, Vector3.new(3.6, 0.15, 2.2), at(0, 4.5, 0) * CFrame.Angles(0, 0, 0.3), SOLAR, SMOOTH, true, false)
	make(model, "RainGauge", CYLINDER, Vector3.new(1.5, 1, 1), at(1.2, 1.5, 2.8) * upright, Color3.fromRGB(190, 220, 235), SMOOTH, true, false)
	make(model, "Tank", CYLINDER, Vector3.new(4.2, 1.7, 1.7), at(0.5, 0.75, -3.8), METAL, METALLIC, true, false)

	-- Launch circle: balloons go up from here
	make(model, "LaunchRing", CYLINDER, Vector3.new(0.12, 3.6, 3.6), at(-4.3, 0.82, 0) * upright, CYAN, NEON, true, false).Transparency = 0.4

	-- Mast, with an anemometer and a wind vane that each player's client turns
	local mast = make(model, "Mast", CYLINDER, Vector3.new(10, 0.35, 0.35), at(2.4, 4, 0) * upright, METAL, METALLIC, true, false)

	local spinCF = at(2.4, 9.2, 0)
	local spinHub = make(model, "SpinHub", BLOCK, Vector3.new(0.5, 0.35, 0.5), spinCF, DARK, METALLIC, false, false)
	for k = 0, 2 do
		local turn = spinCF * CFrame.Angles(0, k * math.pi * 2 / 3, 0)
		local arm = make(model, "Arm", BLOCK, Vector3.new(1.9, 0.12, 0.12), turn * CFrame.new(0.95, 0, 0), METAL, METALLIC, false, false)
		local cup = make(model, "Cup", BALL, Vector3.new(0.7, 0.7, 0.7), turn * CFrame.new(1.9, -0.05, 0), PAINT, SMOOTH, false, false)
		weld(spinHub, arm)
		weld(spinHub, cup)
	end
	motor("SpinMotor", mast, spinHub, spinCF)

	local vaneCF = at(2.4, 7.6, 0)
	local vaneHub = make(model, "VaneHub", BLOCK, Vector3.new(0.4, 0.4, 0.4), vaneCF, DARK, METALLIC, false, false)
	local pointer = make(model, "VanePointer", BLOCK, Vector3.new(0.14, 0.14, 2.8), vaneCF * CFrame.new(0, 0, -1.5), METAL, METALLIC, false, false)
	local tip = make(model, "VaneTip", BLOCK, Vector3.new(0.4, 0.4, 0.5), vaneCF * CFrame.new(0, 0, -3), CYAN, SMOOTH, false, false)
	local fin = make(model, "VaneFin", BLOCK, Vector3.new(0.08, 1, 1.2), vaneCF * CFrame.new(0, 0.2, 1.3), PAINT, SMOOTH, false, false)
	weld(vaneHub, pointer)
	weld(vaneHub, tip)
	weld(vaneHub, fin)
	motor("VaneMotor", mast, vaneHub, vaneCF)

	-- Status lamp: green when a balloon is ready, blinking amber while one is aloft
	local lamp = make(model, "Lamp", BALL, Vector3.new(0.55, 0.55, 0.55), at(-1.7, 3.8, 0), GREEN, NEON, true, false)
	local glow = Instance.new("PointLight")
	glow.Name = "LampLight"
	glow.Color = GREEN
	glow.Range = 14
	glow.Brightness = 2
	glow.Shadows = false
	glow.Enabled = false
	glow.Parent = lamp

	model.Parent = getFolder()
	stations[id] = { model = model, launch = origin + Vector3.new(-4.3, 2.4, 0), ground = ground }
end

-- Where a balloon launches from and the ground height there, or nil if the site has no station
function Stations.get(id: number)
	return stations[id]
end

-- Counts balloons in the air from a station (the lamp blinks while it's above zero)
function Stations.setAloft(id: number, change: number)
	local station = stations[id]
	if station then
		station.model:SetAttribute("Aloft", math.max((station.model:GetAttribute("Aloft") or 0) + change, 0))
	end
end

return Stations