local RoverBody = require(script.Parent.RoverBody)

local PhysicsService = game:GetService("PhysicsService")

-- Rover bodies can bump into each other, but wheels never collide with other rovers (or their own body).
-- Wheel-on-wheel and wheel-on-chassis hits are what used to tear the suspension apart.
local ROVERS_COLLIDE = true -- set to false and rovers will pass straight through each other

for _, name in { "RoverBody", "RoverWheel" } do
	pcall(function()
		PhysicsService:RegisterCollisionGroup(name)
	end)
end
PhysicsService:CollisionGroupSetCollidable("RoverWheel", "RoverWheel", false)
PhysicsService:CollisionGroupSetCollidable("RoverWheel", "RoverBody", false)
PhysicsService:CollisionGroupSetCollidable("RoverBody", "RoverBody", ROVERS_COLLIDE)

local Rover = {}

local WHEEL_RADIUS = 1.5

-- Traction
local WHEEL_GRIP = 1.2 -- lower = smoother turns, higher = better climbing

-- Suspension
local SUSPENSION_REST = 1.5 -- distance from body mount to wheel hub when the rover is loaded
local SUSPENSION_SAG = 0.6 -- how far the springs compress under the rover's weight
local TRAVEL_UP = 1.0 -- how far a wheel can rise from rest
local TRAVEL_DOWN = 1.0 -- how far a wheel can drop from rest
local TRAVEL_PER_LEVEL = 0.35 -- extra wheel travel per Suspension upgrade level
local DAMPING_RATIO = 0.5 -- 0 = bouncy forever, 1 = no bounce at all
local PAYLOAD_MASS = 20 -- rough weight of the driver, included in spring calculations
local SHOW_SPRINGS = false -- set to true to see the springs while debugging

local SPAN = 4 -- distance from the middle wheels to the front and rear wheels (was 4.5)
local MID_GRIP = 1 -- middle wheels barely scrub in a turn, so give them full grip for climbing
local CORNER_GRIP = 0.85 -- front and rear wheels do the scrubbing, so ease their grip slightly

local WHEELS = {
	{ name = "FrontLeft", offset = Vector3.new(-3.6, 0, -SPAN), grip = CORNER_GRIP },
	{ name = "MidLeft", offset = Vector3.new(-3.6, 0, 0), grip = MID_GRIP },
	{ name = "BackLeft", offset = Vector3.new(-3.6, 0, SPAN), grip = CORNER_GRIP },
	{ name = "FrontRight", offset = Vector3.new(3.6, 0, -SPAN), grip = CORNER_GRIP },
	{ name = "MidRight", offset = Vector3.new(3.6, 0, 0), grip = MID_GRIP },
	{ name = "BackRight", offset = Vector3.new(3.6, 0, SPAN), grip = CORNER_GRIP },
}

-- Rotates an attachment so its slide axis points straight down
local SLIDE_ORIENTATION = CFrame.Angles(0, 0, -math.pi / 2)

function Rover.spawn(spawnCFrame: CFrame): Model
	local model = Instance.new("Model")
	model.Name = "Rover"

	-- Body
	local chassis = Instance.new("Part")
	chassis.Name = "Chassis"
	chassis.Size = Vector3.new(6, 1, 8 + RoverBody.STRETCH * 2)
	chassis.Color = Color3.fromRGB(200, 200, 205)
	chassis.CFrame = spawnCFrame
	chassis.CollisionGroup = "RoverBody"
	chassis.Parent = model
	model.PrimaryPart = chassis

	-- Driver seat
	local seat = Instance.new("VehicleSeat")
	seat.Name = "DriverSeat"
	seat.Size = Vector3.new(2, 1, 2)
	seat.CFrame = spawnCFrame * CFrame.new(0, 1, 0)
	seat.CollisionGroup = "RoverBody"
	seat.Parent = model

	local seatWeld = Instance.new("WeldConstraint")
	seatWeld.Part0 = chassis
	seatWeld.Part1 = seat
	seatWeld.Parent = chassis

	-- Wheels, hubs, suspension and motors
	local springs = {}
	local mountHeight = chassis.Size.Y / 2

	for _, info in WHEELS do
		-- The hub starts directly below its mount point on the body
		local mountPosition = Vector3.new(info.offset.X, mountHeight, info.offset.Z)
		local hubPosition = mountPosition - Vector3.new(0, SUSPENSION_REST, 0)

		local hub = Instance.new("Part")
		hub.Name = info.name .. "Hub"
		hub.Size = Vector3.new(1.2, 1.2, 1.2)
		hub.Color = Color3.fromRGB(90, 90, 95)
		hub.CanCollide = false
		hub.CanQuery = false
		hub.CanTouch = false
		hub.CustomPhysicalProperties = PhysicalProperties.new(3, 0.3, 0, 1, 1)
		hub.CFrame = spawnCFrame * CFrame.new(hubPosition)
		hub.Parent = model

		local wheel = Instance.new("Part")
		wheel.Name = info.name
		wheel.Shape = Enum.PartType.Cylinder
		wheel.Size = Vector3.new(1, WHEEL_RADIUS * 2, WHEEL_RADIUS * 2)
		wheel.Color = Color3.fromRGB(40, 40, 40)
		wheel.CustomPhysicalProperties = PhysicalProperties.new(1, WHEEL_GRIP * info.grip, 0, 100, 1)
		wheel.CFrame = spawnCFrame * CFrame.new(hubPosition)
		wheel.CollisionGroup = "RoverWheel"
		wheel.Parent = model

		-- Slide: body mount <-> hub (moves up and down only)
		local mountAttachment = Instance.new("Attachment")
		mountAttachment.Name = info.name .. "Mount"
		mountAttachment.CFrame = CFrame.new(mountPosition) * SLIDE_ORIENTATION
		mountAttachment.Parent = chassis

		local slideAttachment = Instance.new("Attachment")
		slideAttachment.Name = "Slide"
		slideAttachment.CFrame = SLIDE_ORIENTATION
		slideAttachment.Parent = hub

		local slider = Instance.new("PrismaticConstraint")
		slider.Name = info.name .. "Slider"
		slider.Attachment0 = mountAttachment
		slider.Attachment1 = slideAttachment
		slider.LimitsEnabled = true
		slider.LowerLimit = SUSPENSION_REST - TRAVEL_UP
		slider.UpperLimit = SUSPENSION_REST + TRAVEL_DOWN
		slider.Visible = SHOW_SPRINGS
		slider.Parent = chassis

		-- Spring: pushes the hub away from the body (stiffness is set below)
		local spring = Instance.new("SpringConstraint")
		spring.Name = info.name .. "Spring"
		spring.Attachment0 = mountAttachment
		spring.Attachment1 = slideAttachment
		spring.FreeLength = SUSPENSION_REST + SUSPENSION_SAG
		spring.Visible = SHOW_SPRINGS
		spring.Parent = chassis
		table.insert(springs, spring)

		-- Axle: hub <-> wheel (the driver's client controls this motor, see Driving.luau)
		local hubAxle = Instance.new("Attachment")
		hubAxle.Name = "HubAxle"
		hubAxle.Parent = hub

		local wheelAxle = Instance.new("Attachment")
		wheelAxle.Name = "Axle"
		wheelAxle.Parent = wheel

		local motor = Instance.new("HingeConstraint")
		motor.Name = info.name .. "Motor"
		motor.Attachment0 = hubAxle
		motor.Attachment1 = wheelAxle
		motor.ActuatorType = Enum.ActuatorType.Motor
		motor.MotorMaxTorque = 20000
		motor.MotorMaxAcceleration = 200
		motor.AngularVelocity = 0
		motor.Parent = chassis
	end

	-- Work out spring strength from the rover's real weight
	local totalMass = PAYLOAD_MASS
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") then
			totalMass += part.Mass
		end
	end

	local cornerMass = totalMass / #WHEELS
	local stiffness = cornerMass * workspace.Gravity / SUSPENSION_SAG
	local damping = DAMPING_RATIO * 2 * math.sqrt(stiffness * cornerMass)

	for _, spring in springs do
		spring.Stiffness = stiffness
		spring.Damping = damping
	end

	-- The body goes on last, so it doesn't count toward the spring calculation above
	RoverBody.build(model)

	model.Parent = workspace
	return model
end

-- Sets suspension travel for an upgrade level (works on a rover that's already driving)
function Rover.setSuspension(rover: Model, level: number)
	local chassis = rover.PrimaryPart
	if not chassis then
		return
	end

	local extra = level * TRAVEL_PER_LEVEL
	for _, child in chassis:GetChildren() do
		if child:IsA("PrismaticConstraint") then
			child.LowerLimit = SUSPENSION_REST - TRAVEL_UP - extra
			child.UpperLimit = SUSPENSION_REST + TRAVEL_DOWN + extra
		end
	end
end

return Rover