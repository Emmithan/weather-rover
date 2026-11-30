local RunService = game:GetService("RunService")

local Rover = {}

local WHEEL_RADIUS = 1.5
local MAX_SPEED = 15 -- wheel rotation speed in radians per second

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
		wheel.CustomPhysicalProperties = PhysicalProperties.new(1, 2, 0, 100, 1)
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
	local connection = RunService.Heartbeat:Connect(function()
		local throttle = seat.ThrottleFloat
		local steer = seat.SteerFloat

		local leftPower = math.clamp(throttle + steer, -1, 1)
		local rightPower = math.clamp(throttle - steer, -1, 1)

		for _, motor in motors.left do
			motor.AngularVelocity = -leftPower * MAX_SPEED
		end
		for _, motor in motors.right do
			motor.AngularVelocity = -rightPower * MAX_SPEED
		end
	end)

	model.Destroying:Connect(function()
		connection:Disconnect()
	end)

	model.Parent = workspace
	return model
end

return Rover