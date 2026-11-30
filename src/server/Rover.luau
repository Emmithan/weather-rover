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

local WHEELS = {
	{ name = "FrontLeft", offset = Vector3.new(-3.6, 0, -3), side = "left" },
	{ name = "BackLeft", offset = Vector3.new(-3.6, 0, 3), side = "left" },
	{ name = "FrontRight", offset = Vector3.new(3.6, 0, -3), side = "right" },
	{ name = "BackRight", offset = Vector3.new(3.6, 0, 3), side = "right" },
}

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

	-- Wheels and motors
	local motors = { left = {}, right = {} }

	for _, info in WHEELS do
		local wheel = Instance.new("Part")
		wheel.Name = info.name
		wheel.Shape = Enum.PartType.Cylinder
		wheel.Size = Vector3.new(1, WHEEL_RADIUS * 2, WHEEL_RADIUS * 2)
		wheel.Color = Color3.fromRGB(40, 40, 40)
		wheel.CustomPhysicalProperties = PhysicalProperties.new(1, WHEEL_GRIP, 0, 100, 1)
		wheel.CFrame = spawnCFrame * CFrame.new(info.offset)
		wheel.Parent = model

		local chassisAttachment = Instance.new("Attachment")
		chassisAttachment.Name = info.name .. "Mount"
		chassisAttachment.Position = info.offset
		chassisAttachment.Parent = chassis

		local wheelAttachment = Instance.new("Attachment")
		wheelAttachment.Name = "Axle"
		wheelAttachment.Parent = wheel

		local motor = Instance.new("HingeConstraint")
		motor.Name = info.name .. "Motor"
		motor.Attachment0 = chassisAttachment
		motor.Attachment1 = wheelAttachment
		motor.ActuatorType = Enum.ActuatorType.Motor
		motor.MotorMaxTorque = 20000
		motor.MotorMaxAcceleration = 200
		motor.AngularVelocity = 0
		motor.Parent = chassis

		table.insert(motors[info.side], motor)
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

return Rover