local RunService = game:GetService("RunService")

local Rover = {}

local WHEEL_RADIUS = 1.5
local MAX_SPEED = 20 -- hard cap for any single wheel
local CRUISE_SPEED = 16 -- wheel speed at full throttle in a straight line
local MOVING_TURN_SPEED = 8 -- how hard you can steer while driving
local PIVOT_SPEED = 10 -- how fast you spin when parked

-- Traction and hill climbing
local WHEEL_GRIP = 1.2 -- lower = smoother turns, higher = better climbing
local CLIMB_START_ANGLE = math.rad(15) -- slope where the rover starts slowing down
local CLIMB_FULL_ANGLE = math.rad(40) -- slope where it reaches its slowest crawl
local CLIMB_MIN_SPEED = 0.6 -- fraction of forward speed left at the steepest slope

-- Suspension
local SUSPENSION_REST = 1.5 -- distance from body mount to wheel hub when the rover is loaded
local SUSPENSION_SAG = 0.6 -- how far the springs compress under the rover's weight
local TRAVEL_UP = 1.0 -- how far a wheel can rise from rest
local TRAVEL_DOWN = 1.0 -- how far a wheel can drop from rest
local TRAVEL_PER_LEVEL = 0.35 -- extra wheel travel per Suspension upgrade level
local DAMPING_RATIO = 0.5 -- 0 = bouncy forever, 1 = no bounce at all
local PAYLOAD_MASS = 20 -- rough weight of the driver, included in spring calculations
local SHOW_SPRINGS = false -- set to true to see the springs while debugging

local WHEELS = {
	{ name = "FrontLeft", offset = Vector3.new(-3.6, 0, -3), side = "left" },
	{ name = "BackLeft", offset = Vector3.new(-3.6, 0, 3), side = "left" },
	{ name = "FrontRight", offset = Vector3.new(3.6, 0, -3), side = "right" },
	{ name = "BackRight", offset = Vector3.new(3.6, 0, 3), side = "right" },
}

-- Rotates an attachment so its slide axis points straight down
local SLIDE_ORIENTATION = CFrame.Angles(0, 0, -math.pi / 2)

function Rover.spawn(spawnCFrame: CFrame): Model
	local model = Instance.new("Model")
	model.Name = "Rover"

	-- Body
	local chassis = Instance.new("Part")
	chassis.Name = "Chassis"
	chassis.Size = Vector3.new(6, 1, 8)
	chassis.Color = Color3.fromRGB(200, 200, 205)
	chassis.CFrame = spawnCFrame
	chassis.Parent = model
	model.PrimaryPart = chassis

	-- Driver seat
	local seat = Instance.new("VehicleSeat")
	seat.Name = "DriverSeat"
	seat.Size = Vector3.new(2, 1, 2)
	seat.CFrame = spawnCFrame * CFrame.new(0, 1, 0)
	seat.Parent = model

	local seatWeld = Instance.new("WeldConstraint")
	seatWeld.Part0 = chassis
	seatWeld.Part1 = seat
	seatWeld.Parent = chassis

	-- Wheels, hubs, suspension and motors
	local motors = { left = {}, right = {} }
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
		wheel.CustomPhysicalProperties = PhysicalProperties.new(1, WHEEL_GRIP, 0, 100, 1)
		wheel.CFrame = spawnCFrame * CFrame.new(hubPosition)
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

		-- Axle: hub <-> wheel (this is where the motor lives)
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

		table.insert(motors[info.side], motor)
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

	-- Drive control: runs every frame on the server
	local smoothThrottle = 0
	local smoothSteer = 0
	local smoothPitch = 0
	local gear = 1 -- 1 = full speed, lower = crawling on steep ground

	local connection = RunService.Heartbeat:Connect(function(dt)
		-- Ease inputs in and out so the rover feels weighty, not twitchy
		local blend = math.min(dt * 6, 1)
		smoothThrottle = smoothThrottle + (seat.ThrottleFloat - smoothThrottle) * blend
		smoothSteer = smoothSteer + (seat.SteerFloat - smoothSteer) * blend

		-- Slope along the direction of travel only (ignores sideways roll and small bumps)
		local pitch = math.abs(math.asin(math.clamp(chassis.CFrame.LookVector.Y, -1, 1)))
		smoothPitch = smoothPitch + (pitch - smoothPitch) * math.min(dt * 2, 1)

		local steepness = math.clamp((smoothPitch - CLIMB_START_ANGLE) / (CLIMB_FULL_ANGLE - CLIMB_START_ANGLE), 0, 1)
		local targetGear = 1 - steepness * (1 - CLIMB_MIN_SPEED)
		gear = gear + (targetGear - gear) * math.min(dt * 2, 1)

		-- The gear only limits forward speed, so turning always stays responsive
		local forward = smoothThrottle * CRUISE_SPEED * gear

		-- Turn rate is strong when parked, gentler when moving
		local moving = math.clamp(math.abs(smoothThrottle), 0, 1)
		local turnRate = PIVOT_SPEED + (MOVING_TURN_SPEED - PIVOT_SPEED) * moving
		local turn = smoothSteer * turnRate

		-- Outside wheels speed up while inside wheels slow down
		local leftSpeed = math.clamp(forward + turn, -MAX_SPEED, MAX_SPEED)
		local rightSpeed = math.clamp(forward - turn, -MAX_SPEED, MAX_SPEED)

		for _, motor in motors.left do
			motor.AngularVelocity = -leftSpeed
		end
		for _, motor in motors.right do
			motor.AngularVelocity = -rightSpeed
		end
	end)

	model.Destroying:Connect(function()
		connection:Disconnect()
	end)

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